-- Transmitting values to the suits:
    -- 12 digits can be transmitted via the temperature and pressure settings
    -- "Setting" is a full float
    -- "Error" adds an unsigned integer

-- Encodes the seconds remaining in the suit's Setting value.
-- The integer portion stores the floored absolute event time, leaving the
-- fractional portion available for other telemetry values.

local WEATHER_STATION_PREFAB_HASH = 1997212478
local LOGIC_TRANSMITTER_PREFAB_HASH = -693235651
local SUIT_TRANSMITTER_NAME_PARTS = { "hardsuit", "harm", "aegis" }
local BATTERY_MIRROR_NAME = "BatteryMirror"
local STATION_BATTERY_PREFAB_HASH = -400115994
local LARGE_STATION_BATTERY_PREFAB_HASH = -1388288459
local LT = ic.enums.LogicType
local SOUND_ALERT = LT.SoundAlert

local function is_suit_transmitter(device)
	if device.prefab_hash ~= LOGIC_TRANSMITTER_PREFAB_HASH or type(device.display_name) ~= "string" then
		return false
	end

	local display_name = device.display_name:lower()
	for _, suit_name in ipairs(SUIT_TRANSMITTER_NAME_PARTS) do
		if display_name:find(suit_name, 1, true) then
			return true
		end
	end
	return false
end

local function find_devices()
	local weather_station_ref
	local suit_transmitter_refs = {}
	local battery_mirror_ref
	local battery_refs = {}

	for _, device in ipairs(ic.device.list()) do
		if device.prefab_hash == WEATHER_STATION_PREFAB_HASH then
			weather_station_ref = device.ref_id
		elseif device.display_name == BATTERY_MIRROR_NAME then
			battery_mirror_ref = device.ref_id
		end

		if is_suit_transmitter(device) then
			table.insert(suit_transmitter_refs, device.ref_id)
		end

		if device.prefab_hash == STATION_BATTERY_PREFAB_HASH
			or device.prefab_hash == LARGE_STATION_BATTERY_PREFAB_HASH then
			table.insert(battery_refs, device.ref_id)
		end
	end

	return weather_station_ref, suit_transmitter_refs, battery_mirror_ref, battery_refs
end

local function try_run(phase, callback)
	local succeeded, error_message = pcall(callback)
	if not succeeded then
		print("VisorBaseStation " .. phase .. " error: " .. tostring(error_message))
	end
end

local battery_mirror_initialized = false
local sound_alert_sent = false

while true do
	try_run("write", function()
		local weather_station_ref, suit_transmitter_refs, battery_mirror_ref, battery_refs = find_devices()

		if not battery_mirror_initialized and battery_mirror_ref ~= nil then
			ic.write_id(battery_mirror_ref, LT.Mode, 2)
			ic.write_id(battery_mirror_ref, LT.Setting, hash("Batter"))
			battery_mirror_initialized = true
		end

		if #suit_transmitter_refs > 0 then
			local seconds_remaining = ic.read_id(weather_station_ref, LT.NextWeatherEventTime)
			local has_storm_time = seconds_remaining ~= nil and seconds_remaining ~= 0

			if not has_storm_time then
				sound_alert_sent = false
			elseif SOUND_ALERT ~= nil and not sound_alert_sent then
				local alerted_refs = {}
				for _, suit_transmitter_ref in ipairs(suit_transmitter_refs) do
					ic.write_id(suit_transmitter_ref, SOUND_ALERT, 1)
					table.insert(alerted_refs, suit_transmitter_ref)
				end
				sound_alert_sent = true
				ic.timer.in_seconds(10, function()
					for _, suit_transmitter_ref in ipairs(alerted_refs) do
						pcall(ic.write_id, suit_transmitter_ref, SOUND_ALERT, 0)
					end
				end)
			end

            yield()

			if seconds_remaining ~= nil then
				seconds_remaining = math.abs(seconds_remaining)
				local encoded_setting = math.floor(seconds_remaining)
				for _, suit_transmitter_ref in ipairs(suit_transmitter_refs) do
					ic.write_id(suit_transmitter_ref, LT.Setting, encoded_setting)
				end
			end

			local total_battery_ratio = 0
			local battery_count = 0
			for _, battery_ref in ipairs(battery_refs) do
				local battery_ratio = ic.read_id(battery_ref, LT.Ratio)
				if battery_ratio ~= nil then
					total_battery_ratio = total_battery_ratio + battery_ratio
					battery_count = battery_count + 1
				end
			end

			if battery_count > 0 then
				local average_battery_ratio = total_battery_ratio / battery_count
				local battery_fraction = math.min(999, math.floor(average_battery_ratio * 1000 + 0.5)) / 1000
				for _, suit_transmitter_ref in ipairs(suit_transmitter_refs) do
					local suit_pressure = ic.read_id(suit_transmitter_ref, LT.PressureSetting)
					if suit_pressure ~= nil then
						ic.write_id(suit_transmitter_ref, LT.PressureSetting, math.floor(suit_pressure) + battery_fraction)
					end
				end
			end
		end
	end)

	yield()
end
