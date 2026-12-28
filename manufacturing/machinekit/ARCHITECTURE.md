# MachineKit architecture

`manufacturing/machinekit/` is 45 packages in four horizontal tiers. A package's tier says what it costs to
depend on: nothing native, the CAD kernel, one machine or process, or the simulation runtime and UI.

The tiers are a reading guide. What is enforced is the finer L0-L11 order in `[layering]` of
[`materia.workspace.toml`](../../materia.workspace.toml), checked by:

```sh
./haxeon/scripts/haxeon lint --only layering,split-packages,no-compat,manifest-policy --workspace materia.workspace.toml
```

[ARCHITECTURE_ROADMAP.md](ARCHITECTURE_ROADMAP.md) records how the original monolith was split and what comes next.

| Tier | Contents | May depend on | Must not depend on | Layers |
|---|---|---|---|---|
| 4. Bridges and UI | `cadbridge*`, `motion`, `process`, `ui`, `recipe-ui` | everything below | concrete machines (`machines/`) | L8-L10 |
| 3. Machine and process verticals | `milling`, `pressbrake`, `robotics`, ... | tiers 1 and 2 | SimKit, RobotKit, MotionKit, ProcessKit, UI | L5, L7 |
| 2. CAD-backed hardware libraries | `component`, `drive`, `machinekit`, ... | tier 1, CadKit | the same runtimes, UI | L4-L7 |
| 1. Portable leaves | `core`, `actuator`, `operator`, `panels` | pure `core/*` kits | CadKit/OCCT, any native library | L4 |

Paths below are relative to this directory. A package is named `machinekit-<directory>` unless the table says otherwise.

## Tier 1: pure, OCCT-free portable leaves

Plain Haxe data and arithmetic. Their whole dependency closure is free of CadKit, OCCT and native code, so they can be
compiled for WebAssembly and their data shared with tools that have no CAD kernel.

| Package | Holds | Depends on |
|---|---|---|
| `core` | ADR-006 blueprints, mechanisms and facets; `machines/web` compiles it to WebAssembly | `componentkit` |
| `actuator/core` (`machinekit-actuator`) | Actuator data and arithmetic | nothing |
| `operator` | Operator profiles, jog rules, pendant wire codec | `projectkit` |
| `panels` | Panel layout data | `materialkit` |

These stay separate however small they are. Folding one into a tier 2 package would put OCCT in the closure of its users.

The pendant firmware is Rust and does not link these packages. `operator` shares its wire format with the firmware
through `operator_link/schema/operator.wire.idl`, from which both sides are generated or checked. `pendant_virtual`
(`machinekit-pendant-native`, L5) runs the Rust pendant core on a desktop host: it is free of OCCT, but it is a native
library and so not a portable leaf.

## Tier 2: CAD-backed reusable hardware libraries

Parts and assemblies that any machine can use. They need CadKit; from `machinekit` upwards they also need the native
collision library. None reaches a simulator, robot runtime or UI.

| Group | Packages |
|---|---|
| Substrate | `catalog`, `component` |
| Hardware families | `standard`, `transmission`, `drive`, `power`, `control`, `fluid`, `pneumatic`, `hydraulic`, `vision` |
| Design rules | `design` |
| Assembly core | `machinekit` (this directory's `src/`, Haxe package `machinekit.assembly`), `structural` |
| Built on the assembly core | `cover`, `enclosure`, `extrusion`, `hmi`, `pendant`, `tooling` |
| Documents and authoring | `document`, `authoring` (`machinekit.authoring`) |

Three placements are not obvious from the directory names:

- `drive` owns the Haxe package `machinekit.motion`: motors, screws, rails, and the axis calculations on them
  (`LinearDriveSizing`, `RackDriveSizing`, `CrashProtection`). The package named `machinekit-motion` is the tier 4 bridge.
- `power` holds `CableHarness` beside `PowerCable`.
- `document` holds `BoardEnvelope`, the record pcbkit reads, beside the `CanonicalJson` writer it uses.

`document` depends on `robotics` in tier 3, because it serializes end effectors. It is the one upward edge between the
tiers. Both packages are in L7, so the lint accepts it; do not add others.

## Tier 3: independent machine and process verticals

| Kind | Packages |
|---|---|
| Machines and processes | `milling`, `hobbing`, `pressbrake`, `welding`, `printing`, `foam`, `routing` (CNC router equipment), `screwdriving` |
| Robots and handling | `robotics` (arms, flanges, grippers, tool changers), `gantry`, `robot` |

Many of these have the same shape, and it is tempting to merge them. They are separate on purpose:

- **Incremental builds.** An edit to `pressbrake` retypes `pressbrake` and its few users, not every machine. In one
  package, each edit would invalidate all of them and every test above them.
- **Machine isolation.** Milling, hobbing, press-brake, welding, printing, foam and routing packages do not depend on each
  other. One machine's rules and assumptions cannot leak into another, and a product takes only the verticals it uses.
- **Local registration.** Verticals with recipes register them through their own `*Components`, with no central list that
  imports every domain.

Code that two verticals need moves down to tier 2; one vertical does not import the other for it. Robot tooling is the
exception: `gantry` and `screwdriving` use `robotics` for flanges and end effectors, and `robot` joins `robotics`,
`screwdriving` and `welding`.

## Tier 4: runtime and simulation bridges, and UI

This is where CAD-backed machines meet the runtimes. Keeping these edges here is what keeps tiers 2 and 3 free of simulation.

| Package | Joins | Layer |
|---|---|---|
| `cadbridge` | MachineKit assemblies to RobotKit models, collision and simulation | L8 |
| `cadbridge/process` (`cadbridge-process`) | CAD faces to ProcessKit work surfaces | L8 |
| `motion` (`machinekit.motionbridge`) | MachineKit axes and gantries to MotionKit blueprints | L8 |
| `cadbridge/bim` (`cadbridge-bim`) | BIM walls and frames to work surfaces and robot frames | L9 |
| `process` | Running processes: cells, programs, guards, simulated equipment | L9 |
| `ui`, `recipe-ui` | Desktop panels; recipe and assembly editing | L10 |

## Small packages and why they stay

Size alone is not a reason to fold a package. These are small because they hold exactly one dependency edge.

| Package | Files | Why it is separate |
|---|---:|---|
| `motion` | 1 | Needs `cadbridge` and MotionKit. In `cadbridge` it would give every CAD/simulation user MotionKit. In `process` it would give MotionKit's and ToolpathKit's tests, and `tools/humanoid`, the whole process stack. |
| `cadbridge/process` | 1 | Needs CadKit and ProcessKit, not MachineKit. In `cadbridge` it would add ProcessKit to that package, and MachineKit and native collision to anyone who only wants a work surface from a face. In `cadbridge/bim` it would require BimKit. |
| `cadbridge/bim` | 2 | The only package here that needs BimKit. In `cadbridge` or `cadbridge/process` it would make manufacturing code depend on the AEC stack. |
| `robot` | 6 | Describes a robot's tools across verticals, so it needs `screwdriving` and `welding`. `screwdriving` already depends on `robotics`, so folding `robot` into `robotics` would create a cycle. It would also add SensorKit's laser package to every arm and gripper. |

Three packages had no such reason and were folded:

| Former package | Now in | Why it was safe |
|---|---|---|
| `machinekit-sizing` | `drive` (`machinekit.motion`) | It used only `drive` and `transmission`, and `drive` already depends on `transmission`. |
| `machinekit-electrical` | `CableHarness` in `power`, `BoardEnvelope` in `document` | The two classes shared no code. Each new home already had every dependency its class needs. `BoardEnvelope` cannot go in `power`: it reads a `MachineAssembly`, and `machinekit` depends on `power`. |
| `machinekit-guarding` | `cover` (`machinekit.cover`) | Pure bellows/telescopic cover arithmetic (`BellowsCover`, `TelescopicCover`, 2 files / 88 L) with zero production, web, or OCCT-free consumers; its only consumers (`tests/bench-mill`) already depend on `machinekit-cover` and OCCT. |

Outside `machinekit/`, `manufacturing/stockkit/cad` (`stockkit-cad`, 1 file / 14 L) also stays separate on purpose: it
bridges `stockkit` to `cadkit.Mesh`, keeping `stockkit` itself free of CadKit/OCCT (verified by `stockkit-core-tests`).

## Adding or folding a package

Add a package when the code needs a dependency its neighbours must not have, or is a new machine or process. Otherwise put
it in the package that already has the dependencies.

Fold a package only if its new home gains no dependency, no cycle appears, and it is not a tier 1 leaf. When folding:

1. Move the sources and give them the host's Haxe package; `split-packages` allows a package only one owner.
2. Remove the old `haxeon.toml` and its entries in `materia.workspace.toml` (`[dependencies]` and `[layering]`).
3. Update the manifests and imports of its users, including secondary manifests such as `haxeon.checks.toml`.
4. Run the lint above and `python3 -B tools/check-manifest-coverage.py`.
