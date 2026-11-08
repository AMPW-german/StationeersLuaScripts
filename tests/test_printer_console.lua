-- tests/test_printer_console.lua : PrinterControlConsole RPC-isolation test.
--
-- Proves the console chip NEVER touches a storage controller; every stateful
-- action goes through Printer.Controller RPC only. Splices out the main loop,
-- drives the console's functions with a mocked ic.net/ss.ui/ic.persist/util,
-- and records every net request.

-- ================== File reading ==================

local function read_source(name)
    local f = io.open(("%s"):format(name), 'r')
    if not f then
        f = io.open(("../%s"):format(name), 'r')
    end
    f = assert(f, "cannot open " .. name .. " (run from repo root or tests/)")
    local s = f:read('*a')
    f:close()
    return s
end

-- ================== Mocks ==================

local net_requests = {}    -- every ic.net.request call: {target, method, payload}
local persist_store = {}

local function fresh_state()
    net_requests = {}
    persist_store = {}
end

-- Module chips the console require()s over the network. The sandbox's require
-- stub serves ONLY these (PrinterCatalog replaces the retired printers.get_config
-- RPC as the recipe source); anything else errors, so ReagentItemMap degrades
-- to the empty table exactly like a missing library chip in-engine.
local MOCK_MODULES = {
    PrinterCatalog = {
        api_version = 1,
        families = {
            TestFam = { IronBar = { reagents = { Iron = 500 }, valid = true } },
            ["Pipe Bender"] = { ElbowJoint = { reagents = { Copper = 200 }, valid = true } },
            BadFam = { BadItem = { reagents = { BadReagent = 10 }, valid = true } },
        },
    },
}

local function make_sandbox()
    local s = setmetatable({ _G = {} }, { __index = _G })
    s.yield = function() end
    s.print = function() end
    s.os = setmetatable({ clock = function() return 1.0 end }, { __index = _G.os })
    s.math = math
    s.pcall = pcall
    -- Network require(): serves MOCK_MODULES only; a missing module raises so
    -- the console's pcall-guarded require path degrades instead of crashing.
    s.require = function(name, _force)
        local m = MOCK_MODULES[name]
        if m == nil then
            error("module not found: " .. tostring(name), 0)
        end
        return m
    end
    s.setfenv = _G._setfenv or setfenv
    s.setmetatable = setmetatable
    s.type = type
    s.tostring = tostring
    s.tonumber = tonumber
    s.assert = assert
    s.error = error
    s.ipairs = ipairs
    s.pairs = pairs
    s.string = string
    s.table = table
    s.rawget = rawget
    s.rawset = rawset
    s.select = select

    s.ic = {
        net = {
            request = function(target, method, payload, cb, timeout)
                net_requests[#net_requests + 1] = { target = target, method = method, payload = payload }
                local resp
                if method == "printers.get_state" then
                    resp = { api_version = 2, ok = true, phase = "ready", task_count = 0, tasks = {},
                             revision = 1, time_multiplier = 1.0, recent_errors = {},
                             printers = {
                                 { family_id = 1, family_name = "autolathe",
                                   prefab_hash = 213489205, ref_id = "ref-1",
                                   status = "idle", active_task_id = nil },
                             } }
                elseif method == "printers.get_inventory" then
                    resp = { api_version = 2, ok = true, revision = "inv-1",
                             inventory = { [7] = { quantity = 10, available = 10 } } }
                elseif method == "printers.request" then
                    resp = { api_version = 2, ok = true, task_id = "task-1", queue_position = 1,
                             cost_vector = { Iron = 5 } }
                elseif method == "printers.cancel" then
                    resp = { api_version = 2, ok = true, task_id = "task-1" }
                elseif method == "printers.reorder" then
                    resp = { api_version = 2, ok = true, task_id = payload.task_id,
                             direction = payload.direction }
                else
                    resp = { api_version = 2, ok = false, err_code = "unknown_method" }
                end
                cb(true, resp, nil)
                return true
            end,
        },
        persist = {
            get = function(k) return persist_store[k] end,
            set = function(k, v) persist_store[k] = v end,
        },
    }
    s.util = {
        json = {
            encode = function(tbl) return "encoded" end,
            decode = function(str) return str end,
        },
    }
    s.ss = {
        ui = {
            surface = function(id)
                local surface = {}
                function surface:size() return { w = 1024, h = 768 } end
                function surface:clear() end
                function surface:element(spec) end
                function surface:commit() end
                return surface
            end,
            activate = function(id) end,
        },
    }
    s.pcall = pcall
    -- Engine Animator.StringToHash / IC10 HASH() mock: a deterministic
    -- string->number hash with a prefab_name inverse, so a display_name(hash)
    -- round-trips in the harness and the console's runtime name->hash path is
    -- exercised (names are resolved to the controller/storage-facing prefab_hash).
    local _hash_fwd = {}
    local _hash_rev = {}
    s.hash = function(name)
        if type(name) ~= "string" then
            return 0
        end
        -- Sentinel: a reagent the engine cannot hash surfaces as a pcall failure,
        -- locking the console's "refuse, do not crash, do not emit a half-resolved
        -- vector" branch (Test 3c).
        if name == "BadReagent" then
            error("sentinel: cannot hash reagent", 0)
        end
        local cached = _hash_fwd[name]
        if cached then
            return cached
        end
        local h = 0
        for i = 1, #name do
            h = (h * 31 + string.byte(name, i)) % 2147483647
        end
        _hash_fwd[name] = h
        _hash_rev[h] = name
        return h
    end
    s.prefab_name = function(h)
        return _hash_rev[h]
    end
    s._G = s
    setfenv(1, s)
    return s, net_requests, persist_store
end

-- ================== Splice the main loop out ==================

local function new_module()
    local source = read_source('PrinterControlConsole.lua')
    local marker, marker_end = source:find("-- ================== Main loop ==================", 1, true)
    if not marker then
        error("could not find main-loop marker in PrinterControlConsole.lua")
    end
    local body = string.sub(source, 1, marker - 1)
    body = body .. "\nreturn { state=state, submit_request=submit_request, cancel_task=cancel_task, reorder_task=reorder_task, fetch_controller_state=fetch_controller_state, reagent_rows=reagent_rows, render_recipe_list=render_recipe_list, render_printer_page=render_printer_page, render_tasks_page=render_tasks_page }\n"
    local chunk, err = loadstring(body)
    if not chunk then
        error("printer console body failed to load: " .. tostring(err))
    end
    local sandbox, _net, _persist = make_sandbox()
    chunk_run = chunk
    setfenv(chunk_run, sandbox)
    local okrun, module, run_err = pcall(chunk_run)
    if not okrun then
        error("printer console run failed: " .. tostring(module))
    end
    if type(module) ~= "table" then
        error("printer console did not return a module table; got " .. type(module))
    end
    return module, sandbox._G
end

-- ================== Test helpers ==================

local passed = 0
local failed = 0
local function ok(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format("  [FAIL] %s", tostring(msg)))
    end
end
local function check(msg, cond) ok(cond, msg) end

-- ================== Load ==================

print("\n=== test_printer_console: RPC isolation ===")
local mod, chunk_run = new_module()

check("console module returned", mod ~= nil)
check("exposes submit_request", mod.submit_request ~= nil)
check("exposes cancel_task", mod.cancel_task ~= nil)
check("exposes fetch_controller_state", mod.fetch_controller_state ~= nil)
check("exposes state", mod.state ~= nil)

-- ================== Test 1: config + load did not touch storage ==================

print("\n--- Test 1: init/config never touches storage ---")
local function any_storage_contact()
    for _, req in ipairs(net_requests) do
        if type(req.target) == "string" and req.target:find("Storage", 1, true) then
            return true
        end
        if type(req.method) == "string" and string.find(req.method, "^storage%.", 1, true) then
            return true
        end
    end
    return false
end
check("no storage controller contact", not any_storage_contact())
check("all requests target Printer.Controller", (function()
    for _, req in ipairs(net_requests) do
        if req.target ~= "LuaC.Printer.Controller" then return false end
    end
    return true
end)())
check("all methods are printers.*", (function()
    for _, req in ipairs(net_requests) do
        if type(req.method) == "string" then
            if not string.find(req.method, "^printers%.") then return false end
        end
    end
    return true
end)())
check("no printers.get_config RPC was issued (recipes come from the catalog chip)", (function()
    for _, req in ipairs(net_requests) do
        if req.method == "printers.get_config" then return false end
    end
    return true
end)())
check("the PrinterCatalog module populated state.catalog.families",
    type(mod.state.catalog) == "table" and type(mod.state.catalog.families) == "table" and
    mod.state.catalog.families.TestFam ~= nil)

-- ================== Test 1b: missing inventory entries are zero ==================

print("\n--- Test 1b: reagents absent from a known inventory are zero and short ---")
mod.state.inventory = { map = {}, revision = "empty" }
local reagent_entry = mod.state.catalog.families.TestFam.IronBar
local reagent_status = mod.reagent_rows(reagent_entry, 1)
check("missing reagent inventory entry reports zero stored",
    #reagent_status == 1 and reagent_status[1].avail == 0)
check("missing reagent inventory entry is marked short",
    #reagent_status == 1 and reagent_status[1].status == "short")
mod.state.inventory = nil

-- ================== Test 1c: open overlay blocks recipe-card selection ==================

print("\n--- Test 1c: recipe cards cannot change selection behind the overlay ---")
mod.state.catalog.families.autolathe = {
    OverlayItem = { reagents = { Iron = 1 }, valid = true },
}
mod.state.create_family = "TestFam"
mod.state.create_recipe = "IronBar"
mod.state.create_open = true
local rendered = {}
local surface = {
    element = function(_, spec) rendered[#rendered + 1] = spec end,
}
mod.render_recipe_list(surface, 0, 0, 1024, 600, nil)
local card
local search, source
for _, spec in ipairs(rendered) do
    if spec.id == "rr_1_bg" then
        card = spec
    elseif spec.id == "f_search" then
        search = spec
    elseif spec.id == "f_source" then
        source = spec
    end
end
check("recipe card rendered for click-through regression test", card ~= nil)
check("search occupies its own full-width first row",
    search ~= nil and search.rect.y == 0 and search.rect.w == 998)
check("source filter moved to the second row",
    source ~= nil and source.rect.y == 28)
if card then card.on_click() end
check("clicking a recipe card behind overlay leaves selection unchanged",
    mod.state.create_recipe == "IronBar" and mod.state.create_family == "TestFam")
mod.state.create_open = false
mod.state.catalog.families.autolathe = nil

-- ================== Test 2: not-ready refuses submit ==================

print("\n--- Test 2: submit refused when controller not ready ---")
-- controller_state is nil after load (init only fetched config + rendered).
local rid = mod.submit_request()
check("submit_request returns nil when not ready", rid == nil)
check("no printers.request issued while not ready", (function()
    for _, req in ipairs(net_requests) do
        if req.method == "printers.request" then return false end
    end
    return true
end)())

-- ================== Test 3: ready submit issues printers.request ==================

print("\n--- Test 3: ready submit issues printers.request with the right payload ---")
-- Make the controller report ready.
mod.fetch_controller_state()
check("controller_state is ready after poll",
    mod.state.controller_state ~= nil and mod.state.controller_state.phase == "ready")

-- ================== Test 2b: printer info and tasks use separate rows ==================

print("\n--- Test 2b: printer identity is above a full-width task row ---")
mod.state.controller_state.tasks = {
    { task_id = "layout-task", family_id = 1, item = "ItemIronIngot",
      count = 1, done_count = 0, state = "queued" },
}
rendered = {}
mod.render_printer_page(surface, 1024, 768, 1)
local ph_icon, ph_name, ph_status, task_panel
for _, spec in ipairs(rendered) do
    if spec.id == "ph_icon" then ph_icon = spec end
    if spec.id == "ph_name" then ph_name = spec end
    if spec.id == "ph_status" then ph_status = spec end
    if spec.id == "pt_1_bg" then task_panel = spec end
end
check("printer icon/name/status occupy the top row",
    ph_icon and ph_name and ph_status and ph_icon.rect.y == 36 and
    ph_name.rect.y == 40 and ph_status.rect.y == 58)
check("task panel row starts below the printer identity and spans the screen",
    task_panel ~= nil and task_panel.rect.x == 12 and task_panel.rect.y == 100 and
    task_panel.rect.w == 1000)
mod.state.controller_state.tasks = {}

print("\n--- Test 2c: task list filters, groups, searches, scrolls, and reorders ---")
mod.state.controller_state.tasks = {}
for i = 1, 25 do
    mod.state.controller_state.tasks[i] = {
        task_id = "queue-" .. i, family_id = 1, family_name = "autolathe",
        item = i == 25 and "ItemCopperIngot" or "ItemIronBar",
        count = 10, done_count = 3, state = "queued",
    }
end
mod.state.controller_state.tasks[#mod.state.controller_state.tasks + 1] = {
    task_id = "active-pipe", family_id = 2, family_name = "pipe_bender",
    item = "ItemPipe", count = 1, done_count = 0, state = "active",
}
mod.state.controller_state.tasks[#mod.state.controller_state.tasks + 1] = {
    task_id = "queued-pipe", family_id = 2, family_name = "pipe_bender",
    item = "ItemPipe", count = 1, done_count = 0, state = "queued",
}
mod.state.task_filter_family = nil
mod.state.task_search = ""
mod.state.task_collapsed = {}
rendered = {}
local scroll_surface = {
    element = function(_, spec)
        rendered[#rendered + 1] = spec
        if spec.type == "scrollview" then
            return {
                element = function(_, child) rendered[#rendered + 1] = child end,
            }
        end
    end,
}
mod.render_tasks_page(scroll_surface, 1024, 768)
local family_filter, item_search, scroll_view, first_count, first_down, active_down
local headers, task_rows = {}, 0
for _, spec in ipairs(rendered) do
    if spec.id == "tq_family" then family_filter = spec end
    if spec.id == "tq_search" then item_search = spec end
    if spec.id == "tq_scroll" then scroll_view = spec end
    if spec.id == "tq_1_header" then headers[1] = spec end
    if spec.id == "tq_2_header" then headers[2] = spec end
    if spec.id == "tq_1_task_1_count" then first_count = spec end
    if spec.id == "tq_1_task_1_down" then first_down = spec end
    if spec.id == "tq_2_task_1_down" then active_down = spec end
    if spec.id and string.find(spec.id, "^tq_1_task_%d+_name$") then
        task_rows = task_rows + 1
    end
end
check("task screen has printer filter and item search", family_filter and item_search)
check("task list uses a scrollview sized for all rows",
    scroll_view and tonumber(scroll_view.props.content_height) > scroll_view.rect.h)
check("printer types render as collapsible groups", headers[1] and headers[2] and headers[1].on_click)
check("all matching tasks render in the printer group", task_rows == 25)
check("task done/total field is wider than the previous 44px field",
    first_count and first_count.rect.w > 44)
check("queued tasks expose reorder controls", first_down and first_down.on_click)
check("active tasks expose reorder controls", active_down and active_down.on_click)
if headers[1] then headers[1].on_click() end
rendered = {}
mod.render_tasks_page(scroll_surface, 1024, 768)
local collapsed_rows = 0
for _, spec in ipairs(rendered) do
    if spec.id and string.find(spec.id, "^tq_1_task_%d+_name$") then
        collapsed_rows = collapsed_rows + 1
    end
end
check("collapsing a printer group hides its task rows",
    mod.state.task_collapsed[1] and collapsed_rows == 0)
mod.state.task_collapsed[1] = false
if family_filter then family_filter.on_change(1) end
check("printer filter selects a family", mod.state.task_filter_family == 1)
if item_search then item_search.on_change("ironbar") end
check("item search updates case-insensitively", mod.state.task_search == "ironbar")
rendered = {}
mod.render_tasks_page(scroll_surface, 1024, 768)
local filtered_rows, other_family = 0, false
for _, spec in ipairs(rendered) do
    if spec.id and string.find(spec.id, "^tq_1_task_%d+_name$") then
        filtered_rows = filtered_rows + 1
    elseif spec.id == "tq_2_header" then
        other_family = true
    end
end
check("printer and item filters narrow the task list", filtered_rows == 24 and not other_family)
if first_down then first_down.on_click() end
local last_reorder
for i = #net_requests, 1, -1 do
    if net_requests[i].method == "printers.reorder" then
        last_reorder = net_requests[i]
        break
    end
end
check("reordering routes through printers.reorder",
    last_reorder and last_reorder.payload.task_id == "queue-1" and
    last_reorder.payload.direction == "down")
mod.state.controller_state.tasks = {}
mod.state.task_filter_family = nil
mod.state.task_search = ""
mod.state.task_collapsed = {}

mod.state.create_family = "TestFam"
mod.state.create_recipe = "IronBar"
mod.state.preferences.selected_quantity = 4

rid = mod.submit_request()
check("submit_request returned a client request id", type(rid) == "string" and #rid > 0)
local last_request
for i = #net_requests, 1, -1 do
    if net_requests[i].method == "printers.request" then
        last_request = net_requests[i]
        break
    end
end
check("a printers.request was issued", last_request ~= nil)
check("printer.request targeted LuaC.Printer.Controller", last_request and last_request.target == "LuaC.Printer.Controller")
check("printer.request carried family_name", last_request and last_request.payload.family_name == "TestFam")
check("printer.request carried the single item name",
    last_request and last_request.payload.item == "IronBar")
check("printer.request carried the count (items to print)",
    last_request and last_request.payload.count == 4)
-- API v2 trimmed payload: the legacy aliases and tier are gone.
check("printer.request no longer carries the legacy 'recipe' alias",
    last_request and last_request.payload.recipe == nil)
check("printer.request no longer carries the legacy 'quantity' alias",
    last_request and last_request.payload.quantity == nil)
check("printer.request no longer carries printer_ref",
    last_request and last_request.payload.printer_ref == nil)
check("printer.request carries no tier",
    last_request and last_request.payload.tier == nil)
check("printer.request uses api_version 2",
    last_request and last_request.payload.api_version == 2)
check("printer.request carried a client_request_id", last_request and type(last_request.payload.client_request_id) == "string")
check("printer.request used the console destination", last_request and last_request.payload.destination_id == "Printer.Console")
-- The console packed the per-ONE-item grams as a HASH-KEYED cost_vector
-- (prefab_hash -> grams) plus a UI-only reagent_labels table; the catalog-free
-- controller aggregates x count itself on the source chip.
check("printer.request carried a cost_vector",
    last_request and type(last_request.payload.cost_vector) == "table")
do
    local cv = last_request and last_request.payload.cost_vector
    local labels = last_request and last_request.payload.reagent_labels
    local all_numeric_key, found_500, single_hash, keys = true, false, nil, 0
    for k, v in pairs(cv or {}) do
        keys = keys + 1
        if type(k) ~= "number" then
            all_numeric_key = false
        end
        if v == 500 then
            found_500 = true
        end
        single_hash = k
    end
    check("cost_vector is HASH-keyed: every key is a prefab_hash number",
        keys > 0 and all_numeric_key)
    check("cost_vector carries the per-item Iron gram amount (500)", found_500)
    -- The reagent NAME must NOT leak into the controller/storage key space.
    check("cost_vector is not name-keyed (no 'Iron' string key)",
        not (cv and type(cv["Iron"]) == "number"))
    -- The display name lives only in the parallel UI/log label table.
    check("reagent_labels maps the hashed reagent to its display name",
        type(labels) == "table" and labels[single_hash] == "Iron")
end

-- ================== Test 3b: unresolvable recipe is refused, not a crash ==================

print("\n--- Test 3b: an unresolvable recipe is refused (no printers.request) ---")
local reqs_before = (#net_requests)
mod.state.create_family = "TestFam"
mod.state.create_recipe = "GhostRecipe"  -- not in the config
local rid_refuse = mod.submit_request()
check("submit_request refused with nil when the recipe cannot be resolved", rid_refuse == nil)
check("no new printers.request was issued for an unresolvable recipe",
    (function()
        for i = reqs_before + 1, #net_requests do
            if net_requests[i].method == "printers.request" then return false end
        end
        return true
    end)())

-- ================== Test 3c: a reagent the engine cannot hash is refused, not a crash ==================

print("\n--- Test 3c: an un-hashable reagent refuses the submit (no crash, no request) ---")
local reqs_before3c = #net_requests
mod.state.create_family = "BadFam"
mod.state.create_recipe = "BadItem"  -- its only reagent cannot be hashed
local rid_hash = mod.submit_request()
check("submit_request refused with nil when a reagent cannot be hashed to a prefab_hash",
    rid_hash == nil)
check("no printers.request was issued for an un-hashable reagent",
    (function()
        for i = reqs_before3c + 1, #net_requests do
            if net_requests[i].method == "printers.request" then return false end
        end
        return true
    end)())

-- ================== Test 3d: a VERIFIED name->item bridge changes the hashed key ==================

print("\n--- Test 3d: a verified ReagentItemMap entry makes the console hash the ITEM name, not the raw catalog key ---")
-- The single cost_vector key a submit most recently issued (IronBar has one
-- reagent, so its per-item vector is single-keyed).
local function last_cost_vector_key()
    for i = #net_requests, 1, -1 do
        if net_requests[i].method == "printers.request" then
            local cv = net_requests[i].payload.cost_vector
            for k in pairs(cv or {}) do
                return k
            end
        end
    end
    return nil
end
-- Baseline: with an empty map the console falls back to hashing the RAW catalog
-- key ('Iron') -- the pre-bridge behaviour every other test relies on.
mod.state.reagent_item_map = {}
mod.state.create_family = "TestFam"
mod.state.create_recipe = "IronBar"
mod.state.preferences.selected_quantity = 1
mod.submit_request()
local key_raw = last_cost_vector_key()
check("baseline (no map): a raw-key hash was produced for the 'Iron' reagent",
    type(key_raw) == "number")
-- Inject a VERIFIED bridge entry: 'Iron' -> prefab 'ItemIronIngot'.
mod.state.reagent_item_map = { Iron = { item = "ItemIronIngot", verified = true } }
mod.submit_request()
local key_map = last_cost_vector_key()
check("bridge+verified: a DIFFERENT prefab hash was produced (ItemIronIngot, not 'Iron')",
    type(key_map) == "number" and key_map ~= key_raw)
do
    local last
    for i = #net_requests, 1, -1 do
        if net_requests[i].method == "printers.request" then
            last = net_requests[i]
            break
        end
    end
    local cv = last and last.payload.cost_vector
    local labels = last and last.payload.reagent_labels
    -- The per-item gram amount still passes through, now keyed on the item hash.
    check("bridge+verified: the 500 grams sit on the item hash",
        cv and cv[key_map] == 500)
    -- The human display name stays the reagent's OWN name, never the prefab.
    check("bridge+verified: reagent_labels keeps the display name ('Iron')",
        type(labels) == "table" and labels[key_map] == "Iron")
end

-- ================== Test 3e: an UNVERIFIED map entry falls back to the raw key ==================

print("\n--- Test 3e: an unverified map entry falls back to the raw catalog key (no silent guess) ---")
mod.state.reagent_item_map = { Iron = { item = "ItemIronIngot", verified = false } }
mod.submit_request()
local key_unverified = last_cost_vector_key()
check("unverified map entry falls back to the raw-key hash (same as the baseline)",
    key_unverified == key_raw)
-- Reset to a clean slate so later tests see an empty map.
mod.state.reagent_item_map = {}

-- ================== Test 4: cancel goes through printers.cancel ==================

print("\n--- Test 4: cancel routes through printers.cancel ---")
mod.cancel_task("task-1", "console_cancel")
local last_cancel
for i = #net_requests, 1, -1 do
    if net_requests[i].method == "printers.cancel" then
        last_cancel = net_requests[i]
        break
    end
end
check("a printers.cancel was issued", last_cancel ~= nil)
check("cancel targeted LuaC.Printer.Controller", last_cancel and last_cancel.target == "LuaC.Printer.Controller")
check("cancel carried task_id", last_cancel and last_cancel.payload.task_id == "task-1")
check("cancel carried requester_id", last_cancel and type(last_cancel.payload.requester_id) == "string")

print("\n--- Test 4b: reorder routes task id and direction through printers.reorder ---")
mod.reorder_task("task-2", "up")
local last_reorder
for i = #net_requests, 1, -1 do
    if net_requests[i].method == "printers.reorder" then
        last_reorder = net_requests[i]
        break
    end
end
check("reorder carries task_id and direction",
    last_reorder and last_reorder.payload.task_id == "task-2" and
    last_reorder.payload.direction == "up")
check("reorder carries requester_id",
    last_reorder and type(last_reorder.payload.requester_id) == "string")

-- ================== Test 5: no storage contact even after many ops ==================

print("\n--- Test 5: full op sequence never contacts storage ---")
mod.fetch_controller_state()
mod.submit_request()
mod.cancel_task("task-1")
check("still no storage contact after the full sequence", not any_storage_contact())

-- ================== Test 6: uuid + prefs persisted via ic.persist ==================

print("\n--- Test 6: uuid + prefs persisted ---")
check("console uuid is a 36-char string", type(mod.state.console_uuid) == "string" and #mod.state.console_uuid == 36)
check("uuid stored under the console key", persist_store["printerc_console_uuid"] == mod.state.console_uuid)

-- ================== Summary ==================

print(string.format("\n=== %d passed, %d failed ===", passed, failed))
if failed > 0 then os.exit(1) end
print("All PrinterControlConsole RPC-isolation tests passed.")
