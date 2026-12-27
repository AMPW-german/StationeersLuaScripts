# Stationeers Deep-Cooling Mod Plan

## Objective

Create a Stationeers part mod for powered, controlled cooling below 100 K, focused especially on industrial hydrogen liquefaction. The mod will add custom Unity assets and devices that can cool either gas or liquid pipe networks through network taps, reject waste heat into separate gas or liquid hot-side networks, and expose power/data behavior consistent with vanilla Stationeers devices.

The mod should make deep cooling physically expensive and encourage cascaded refrigeration rather than acting as magic heat deletion.

## Accepted design decisions

- The devices use **network taps**, not flow-through input/output pairs.
- Each device has both cold-side connection types:
  - one gas pipe tap;
  - one liquid pipe tap.
- Only one cold-side medium can be active at a time.
- Each device has separate hot-side connection types:
  - one gas pipe tap;
  - one liquid pipe tap.
- The hot-side fluid connection is optional on smaller units but effectively or strictly required for high-power units.
- Each device has power and data connectivity, preferably through one combined power/data connection where consistent with vanilla behavior.
- The main gameplay region is **below 100 K**.
- A standalone Peltier cooler is out of scope because it is not useful below 100 K and is redundant above 100 K.
- The anti-Stokes optical cooler is postponed as optional exotic content because its realistic heat lift is too small for industrial use.
- Compression is not explicitly simulated as a player-visible gas process. Compressors inside closed-cycle refrigeration machines are abstracted as electrical power consumption.
- Helium remains a closed-cycle working fluid. The mod does not add liquid helium or change vanilla gas species.
- Helium charge is filled or replenished through a gas canister inventory slot.
- Cold-side and hot-side mode selection are available through both physical controls and logic writes.
- The thermoacoustic standing-wave cooler is deferred beyond the first release.
- The industrial cold box is one placeable asset with a shared base plate; visually it can be a multi-part machinery skid resembling real industrial equipment.
- A precooled hot side must improve efficiency. A hot side around -100 to -120 °C is an intended high-efficiency operating mode, not an invalid edge case.

## Planned device lineup

### 1. Two-stage helium pulse-tube cryocooler

Core general-purpose deep-cooling machine.

Target concept:

- useful cold-side range: approximately 35-120 K;
- no-load floor: approximately 20-30 K;
- moderate cooling capacity;
- helium working charge around 2-3 MPa;
- hot-side operating envelope approximately 120-330 K;
- strongly benefits from a precooled hot-side loop;
- liquid hot-side cooling preferred at high load.

First-pass gameplay rating:

- approximately 3 kJ/tick heat lift at 80 K;
- approximately 1.5 kJ/tick heat lift at 50 K;
- approximately 0.4-0.7 kJ/tick heat lift at 25 K;
- approximately 10-25 kW electrical input depending on load and hot-side temperature.

These are initial balance targets, not final constants.

### 2. Industrial hydrogen liquefaction cold box

Large endgame machine optimized for hydrogen liquefaction rather than minimum achievable temperature.

Target concept:

- useful cold-side range: approximately 15-60 K;
- no-load floor: approximately 10-12 K;
- high heat lift in the hydrogen liquefaction region;
- helium working charge around 2-3 MPa;
- mandatory liquid hot-side loop for useful operation;
- hot-side operating envelope approximately 80-330 K;
- explicitly designed for cascaded operation with a hot-side loop around 150-175 K;
- one single placeable large asset rather than a player-assembled multi-structure system;
- visually a multi-part industrial machine mounted on a common base plate, approximately 2x2 or 3x2 depending on final art and grid constraints.

First-pass gameplay rating:

- approximately 4-8 kJ/tick heat lift at 25-30 K;
- approximately 8-16 kW average cooling at the normal 0.5 s atmospheric tick;
- approximately 50-150 kW electrical input depending on cooling load and hot-side temperature.

### 3. Helium thermoacoustic standing-wave cooler

Deferred from the first release. This is a possible later lower-tier cryogenic machine, but it is lower priority because vanilla phase-change cooling already covers much of the 80-120 K region.

Target concept:

- useful cold-side range: approximately 90-180 K;
- no-load floor: approximately 78-80 K;
- helium working charge around 3-4 MPa;
- hot-side operating envelope approximately 150-330 K;
- compact and simpler than the industrial machines;
- limited usefulness near its floor.

First-pass gameplay rating:

- approximately 2 kJ/tick heat lift at 120 K;
- approximately 0.5-0.8 kJ/tick heat lift near 85 K;
- approximately 5-10 kW electrical input.

## Thermal model

Use a Carnot-inspired but game-tuned power model. Do not copy real cryocooler efficiencies exactly, because that would make the devices practically unusable in Stationeers.

Conceptual equations:

```text
COPcarnot = Tcold / (Thot - Tcold)
COPactual = min(machineRelativeEfficiency * COPcarnot, machineCopLimit)
inputPower = parasiticPower + heatLiftPower / COPactual
electricalHeatPerTick = inputPower * atmosphericTickSeconds
hotSideHeatPerTick = heatLiftPerTick + electricalHeatPerTick
```

Required behavior:

- cooling capacity decreases near the machine's no-load floor;
- input power rises steeply as the cold-hot temperature difference increases;
- precooling the hot side reduces power draw substantially;
- efficiency gains are capped so very small temperature differences do not create absurd behavior;
- the machine has parasitic power and heat-leak losses even when the temperature difference is favorable;
- no heat is ever deleted;
- all heat removed from the cold side plus all electrical energy consumed by the machine is deposited into the active hot-side sink;
- standby, parasitic, and control power are included in that hot-side energy balance, not just the power used for active heat pumping;
- if no hot-side fluid network is connected, the surrounding atmosphere is the fallback hot-side sink where physically appropriate;
- in vacuum or an overheated ambient environment, ambient fallback throttles or fails;
- if the hot-side sink cannot accept the required heat, the machine must throttle before removing heat from the cold side, or error, rather than deleting heat;
- the cooler never cools below its hard floor;
- the cooler does not operate if the hot side is not sufficiently warmer than the cold side.

Minimum temperature approach:

```text
Thot > Tcold + minimumApproach
```

The exact minimum approach should be tunable per machine, initially around 5-20 K.

## Port and mode behavior

### Physical connections

Each machine should expose these connection points in the Unity prefab:

1. cold gas pipe tap using `NetworkType.Pipe`;
2. cold liquid pipe tap using `NetworkType.PipeLiquid`;
3. hot gas pipe tap using `NetworkType.Pipe`;
4. hot liquid pipe tap using `NetworkType.PipeLiquid`;
5. power/data connection.

The connection points should be visually distinct in the custom model and connection helpers.

### Cold-side mode

Only one cold-side medium may be active. Mode selection must be available both through physical dial/button interaction and through logic writes:

- gas;
- liquid;
- possibly automatic only if exactly one valid cold-side network is connected.

If both cold-side networks are connected and the mode does not unambiguously select one, the device enters a configuration error instead of silently choosing one.

### Hot-side mode

Only one hot-side sink is active at a time. Mode selection must be available both through physical dial/button interaction and through logic writes. Supported selections are:

1. hot liquid loop;
2. hot gas loop;
3. ambient fallback where supported.

Do not split heat simultaneously between hot gas and hot liquid in the first version.

## Helium charge behavior

Helium charging is required for the main cryocoolers. The accepted refill mechanism is a **gas canister inventory slot**.

Required behavior:

- each machine has an internal sealed helium working volume;
- the machine has a gas canister slot used to fill or replenish that internal charge;
- normal operation does not consume helium;
- low pressure or low helium purity causes an error or severe efficiency penalty;
- contamination by non-helium gases is detectable and meaningful;
- maintenance or damage may cause partial charge loss if practical to implement;
- charge pressure, helium fraction, and charge state are visible to the player and synchronized for multiplayer.

Temporary pipeline prototypes may stub the internal charge as a fixed construction-time value, but a feature-complete machine must implement the gas canister slot. A dedicated helium service pipe port is not desired because the process-port layout is already dense.

## Implementation architecture

### Runtime assembly

Use one shared runtime implementation for all deep-cooling devices, with tuning values serialized per prefab.

Expected main runtime concepts:

- `DeepCooler` device component;
- serialized machine tuning:
  - minimum cold temperature;
  - maximum useful cold temperature;
  - hard floor;
  - heat-lift curve;
  - parasitic power;
  - machine COP limit;
  - hot-side minimum and maximum temperature;
  - ambient heat rejection capacity;
  - hot gas rejection capacity;
  - hot liquid rejection capacity;
  - helium pressure requirement;
  - helium purity requirement;
- cold and hot connection references;
- cold-side operating mode;
- hot-side operating mode;
- heat moved and power draw telemetry;
- error/configuration state.

Prefer a base class close to `Device` or `DeviceAtmospherics` rather than `DeviceInputOutput`, because the design uses network taps rather than vanilla input/output flow-through semantics.

The device should resolve each network through its own connection object instead of relying only on the aggregate `ConnectedPipeNetworks` list.

The implementation must explicitly control incidental heat release. In particular, any inherited vanilla behavior that automatically converts part of device power use into room heat must be disabled, overridden, or included in the explicit hot-side balance so electrical energy is neither deleted nor double-counted. If ambient fallback is active, the surrounding atmosphere is the selected hot-side sink and receives the full balance.

### Unity prefabs

Each device prefab needs:

- custom mesh and materials;
- root device component;
- small-grid or multi-grid bounds as appropriate;
- collision geometry;
- pipe connection transforms and colliders;
- power/data connection transform;
- construction states;
- deconstruction behavior;
- interactables;
- status lights or display surfaces;
- damaged/blueprint materials;
- connection helper visuals;
- optional animation/emissive behavior appropriate to the machine.

The visual design should clearly identify cold gas, cold liquid, hot gas, hot liquid, and power/data connections.

The industrial hydrogen liquefaction cold box is one logical and construction asset, not several separately placed devices. Visually it should resemble real machinery mounted on a shared industrial base plate or skid. The base plate can carry multiple modeled subassemblies, such as compressor hardware, cold head, vacuum-jacketed cold box, heat exchangers, valves, piping manifolds, control cabinet, and instrumentation. These subassemblies are part of the same prefab and share one set of process connections and one runtime device component.

### Asset authoring

Use Blender for the meshes and export Unity-compatible assets, preferably FBX for meshes.

Use simple custom greybox meshes first to validate the complete Unity-to-Stationeers asset pipeline. Do not prototype by cloning vanilla device visuals, because the final requirement is custom assets and the clone path would exercise a different workflow.

### Mod registration and packaging

Use the current Stationeers Unity modding template and exporter workflow.

Expected components:

- Unity project using Unity `2022.3.62f3`;
- BepInEx + StationeersLaunchPad compatibility;
- LaunchPadBooster registration;
- `About/About.xml`;
- preview and thumbnail images;
- `GameData/Language/english.xml`;
- construction/recipe XML;
- platform asset bundle output;
- runtime mod assembly.

The exact project folder layout should follow the current Unity template after it is initialized. A preliminary structure is expected to resemble:

```text
Assets/
  About/
  Scripts/
  Models/
  Materials/
  Textures/
  Prefabs/
  GameData/
```

## Implementation steps

- [ ] Create a dedicated mod workspace/repository for the deep-cooling mod rather than mixing implementation files into `D:\StationeersLua`.
- [ ] Initialize the Stationeers Unity modding template with Unity `2022.3.62f3`.
- [ ] Point the setup wizard at `D:\SteamLibrary\steamapps\common\Stationeers` and verify that required game assemblies are copied.
- [ ] Verify the exporter can produce a minimal mod package that StationeersLaunchPad loads without errors.
- [ ] Create a minimal greybox custom prefab and confirm that it appears in-game.
- [ ] Implement the basic `DeepCooler` device registration through LaunchPadBooster.
- [ ] Add power and data connectivity to the prototype.
- [ ] Add cold gas, cold liquid, hot gas, and hot liquid connection metadata to the prefab.
- [ ] Implement per-connection pipe network resolution.
- [ ] Implement cold-side mode validation.
- [ ] Implement hot-side mode validation.
- [ ] Implement cold-network energy removal with hard floor enforcement.
- [ ] Implement dynamic electrical power use.
- [ ] Implement hot-side energy deposition with strict heat conservation, including standby and parasitic electrical energy.
- [ ] Disable, override, or explicitly account for inherited incidental power-to-room heat behavior.
- [ ] Implement limited ambient rejection fallback for supported machines, treating the surrounding atmosphere as the selected hot-side sink.
- [ ] Implement hot-side temperature benefit using the Carnot-inspired model.
- [ ] Implement invalid temperature differential handling when the hot side is too close to or colder than the cold side.
- [ ] Implement the internal helium charge model.
- [ ] Implement the gas canister inventory slot and helium transfer/refill interaction.
- [ ] Implement charge pressure/purity validation and telemetry.
- [ ] Implement save/load serialization for mode, charge, telemetry, and error state.
- [ ] Implement multiplayer join synchronization for the same state.
- [ ] Add standard logic-readable values using existing vanilla logic types where possible.
- [ ] Implement physical dial/button controls for cold-side and hot-side mode selection.
- [ ] Implement logic writes for cold-side and hot-side mode selection.
- [ ] Create construction recipes and build states for the pulse-tube cryocooler.
- [ ] Create the first-pass custom greybox model for the pulse-tube cryocooler.
- [ ] Verify the pulse-tube cryocooler in-game.
- [ ] Create construction recipes and build states for the hydrogen liquefaction cold box.
- [ ] Create the first-pass custom greybox model for the hydrogen liquefaction cold box as a single base-plate asset with visually separate machinery subassemblies.
- [ ] Verify hydrogen liquefaction behavior and throughput in-game.
- [ ] Tune heat lift, input power, hot-side rejection, and machine prices based on measured in-game performance.
- [ ] Replace greybox models with final custom art.
- [ ] Add final localization, descriptions, Stationpedia-facing documentation text, and balancing values.
- [ ] Perform final single-player and multiplayer verification.

## Verification plan

### Build and load verification

- [ ] Unity project compiles without errors.
- [ ] Mod export completes without errors.
- [ ] Stationeers starts with the mod enabled.
- [ ] BepInEx/StationeersLaunchPad logs show no missing-type, missing-prefab, or bundle-load errors.

### Construction and connection verification

- [ ] Each machine can be constructed from its intended kit/recipe.
- [ ] Each machine can be deconstructed without losing unexpected resources.
- [ ] Power connection works.
- [ ] Data connection works.
- [ ] The gas canister slot accepts appropriate canisters and correctly fills or replenishes the internal helium charge.
- [ ] Physical controls can select cold-side and hot-side modes.
- [ ] Logic writes can select cold-side and hot-side modes.
- [ ] Cold gas tap connects only to gas pipes.
- [ ] Cold liquid tap connects only to liquid pipes.
- [ ] Hot gas tap connects only to gas pipes.
- [ ] Hot liquid tap connects only to liquid pipes.
- [ ] Pipe connection helpers align with the custom model.

### Thermal verification

- [ ] The machine removes heat from an active gas cold network.
- [ ] The machine removes heat from an active liquid cold network.
- [ ] It cannot operate on both cold networks at once.
- [ ] It respects the configured hard temperature floor.
- [ ] Heat removed from the cold network appears in the hot network together with all electrical input heat, including active pumping, standby, parasitic, and control power.
- [ ] Measured hot-side energy gain matches cold-side heat removal plus electrical energy input within a small numerical tolerance over repeated ticks.
- [ ] No inherited or incidental power-to-room heat path causes double counting or unaccounted heat release.
- [ ] A colder hot side measurably reduces electrical power draw.
- [ ] A hot side that is too close to the cold side causes throttling or an error.
- [ ] A hot side colder than the cold side does not generate power or create negative energy behavior.
- [ ] In the absence of a hot fluid loop, only the intended limited ambient fallback operates.
- [ ] Ambient fallback fails or throttles in vacuum.

### Hydrogen liquefaction verification

- [ ] A hydrogen-containing gas network can be cooled into the condensation region.
- [ ] Liquid hydrogen formation is visible through the vanilla atmospherics simulation.
- [ ] The system can sustain liquefaction rather than only cooling a small static charge once.
- [ ] Throughput is meaningfully improved by precooling the input gas or hot-side loop.
- [ ] Large-scale operation has substantial electrical and hot-side infrastructure requirements.
- [ ] The machine does not directly spawn liquid hydrogen or bypass vanilla phase-change behavior.

### Persistence and multiplayer verification

- [ ] Operating mode survives save/load.
- [ ] Helium charge state survives save/load.
- [ ] Error state survives save/load.
- [ ] Telemetry is correct after loading.
- [ ] A multiplayer client sees the same mode, charge, power, and error state as the server.
- [ ] Construction and deconstruction behave correctly in multiplayer.

## Major risks

- Unity prefab wiring is likely the largest implementation bottleneck, especially connection transforms, colliders, construction states, and interactables.
- Custom multi-network port resolution must be explicit; the vanilla input/output device classes do not directly model this topology.
- Save/network synchronization is easy to overlook and must be tested rather than assumed.
- Existing vanilla logic types may not expose every desired custom telemetry value; either use suitable existing values or accept custom UI-only telemetry unless a safe extension mechanism is confirmed.
- Physically faithful cryocooler efficiency can make hydrogen liquefaction feel too expensive, while overly generous tuning can make it magic heat deletion. Balancing will require in-game measurement.
- Large amounts of liquid hydrogen in pipe networks may interact with vanilla condensation, liquid flow, and pipe-content rules in ways that need empirical testing.
- Exact Unity/asset-bundle compatibility depends on using the correct editor version and exporter workflow.

## Open decisions to resolve during implementation

- Final machine sizes, construction costs, and tech progression.
- Detailed visual arrangement of the compressor, cold box, heat exchangers, piping manifolds, controls, and instrumentation on the industrial base plate.
- Whether a true 4 K prestige machine is worth adding later even though vanilla helium cannot liquefy.

## Success criteria

The mod is successful when:

- at least the pulse-tube cryocooler and hydrogen liquefaction cold box are buildable with custom assets;
- the hydrogen liquefaction cold box is a single base-plate asset whose visible machinery resembles a real industrial multi-part cooling skid;
- both machines operate below 100 K;
- cold gas and cold liquid taps exist but are never active simultaneously;
- separate hot gas and hot liquid taps exist;
- helium charge is filled or replenished through a gas canister slot;
- mode selection works through both physical controls and logic writes;
- power/data behavior is consistent with vanilla devices;
- hot-side precooling materially improves efficiency;
- no heat is deleted: the active hot-side sink receives both the heat removed from the cold side and all electrical energy consumed by the machine, including standby/parasitic power;
- large-scale hydrogen liquefaction is possible but requires substantial power, cooling infrastructure, and cascading;
- state persists correctly through save/load and multiplayer join.
