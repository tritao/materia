# 1D physical plant networks (DAE / co-simulation)

> **Status:** Backlog / design note (unscheduled).

Materia simulates 3D rigid bodies, joints, contacts, and compliant mechanical transmissions in
SimKit/MuJoCo, while non-mechanical machine subsystems are currently implemented as separate
hand-written causal models (`VirtualHeaters`, `BatterySimulator`, `SimulatedFluidSupplies`, and
offline Python studies such as `spindle-drive-study/simulate_hob.py`).

As machines move toward higher physical fidelity (the `Physical` tier in `FIDELITY.md`), four
recurring 1D physical domains keep reappearing across the machines already in this repository. This
note captures what makes sense to build inside Materia, what to keep out of scope, and which
permissive open-source solvers fit Materia's architecture (Apache-2.0, deterministic, desktop +
Emscripten/WASM).

## Why not embed OpenModelica

- **Overlaps Materia's strongest layer:** 3D geometry, assemblies, joints, contacts, and
  transmissions already live in CadKit, MachineKit, and SimKit/MuJoCo.
- **Fights single-source-of-truth:** Machine assemblies already declare typed `connection` graphs
  (`fluid.hydraulic`, `electrical.power`, `electrical.charge`, `electrical.cabinet`) and part-derived
  parameters in `.assembly.hxon` and MachineKit. Adding a parallel `.mo` diagram model invites
  drift.
- **Licensing and browser parity:** Materia is Apache-2.0 and avoids GPL dependencies
  (`docs/product/licensing.md`), and compiles SimKit to WebAssembly (`docs/concepts/platform/web-and-native.md`).
  OpenModelica (`OMC`/`OMSimulator`) is GPL-based (`OSMC-PL`) and invokes a host C compiler at
  runtime.

## Concrete drivers in existing machines

| Domain | Machines already in Materia | Current state | What a 1D network adds |
|---|---|---|---|
| **Pneumatic / vacuum** | `sheet-router` (zoned vacuum table, ATC), `press-brake` (4-cup vacuum EOAT), `picking-station`, `gantry-picker`, `machine-tending`, `cabinet-assembly` | `SimulatedFluidSupplies` scales cylinder force by upstream supply pressure; vacuum seals act as simple latches | Spoilboard leakage & plenum vacuum drop as cutouts free parts; blower P–Q curves; cup seal-up/bleed-down time; air-receiver sag during ATC blasts |
| **Hydraulic** | `press-brake` (40 t twin-cylinder ram, proportional closed-centre valve block, A/B hoses) | Phase-speed approximation + pressure-ratio scaling | Orifice pressure-flow laws, oil compressibility (bulk modulus), hose compliance, decompression shock, dual-cylinder pressure balance |
| **Thermal** | `printer` (hotend, bed, planned pellet-printer barrel zones), `foam-cutter` (1144 mm NiCr hot wire), `bench-mill` / `flexspline-hobber` (spindle/motor thermal limits) | Single-node `VirtualHeaters` plant; wire kerf calibrated empirically | Composable multi-node conduction/convection/power network (coupled PWM/resistive heating, air/melt heat sinks, thermistor front end, cabinet/motor derating) |
| **Power bus & drive electro-mechanics** | `sheet-router` (4 AC servos + 2.2 kW VFD + brake resistor), `press-brake` (48 V bus + 1.5 kW regen shunt), `mobile-base` (48 V LiFePO4 pack + dock charger), `flexspline-hobber` (4 kHz electronic-gearbox sync) | Standalone `BatterySimulator`; offline Python `simulate_hob.py`; static peak-demand checks | Coupled DC-bus voltage sag, regenerative braking / brake-chopper energy, CC/CV charging, high-rate servo control loop & encoder latency/jitter tied directly to MachineKit catalogs |

## Out of scope (keep where they are)

- **3D contact, grasping, kinematics, and compliant transmissions:** stay in SimKit/MuJoCo and
  MotionKit.
- **Structural compliance and modal analysis** (`bench-mill`, `flexspline-hobber` frames): stay in
  3D continuum FEM (Gmsh + CalculiX).
- **Nanosecond switching & analog PCB qualification** (`manufacturing/pcbkit`): stay offline in
  `ngspice`; only feed reduced-order specs (bus capacitance, clamp voltage, current/thermal limits)
  into machine-level simulation.

## Proposed architecture

1. **One small lumped-network solver kit** (e.g. `sim/networkkit` or a `simkit` module) implementing
   effort/flow (Modified Nodal Analysis / bond-graph) networks over four compact element libraries:
   pneumatic/vacuum, hydraulic, thermal, and DC/AC power bus.
2. **Compiled from assembly connections:** Derive network topology and component parameters directly
   from MachineKit components and `.assembly.hxon` `connection` edges—no separate modeling language.
3. **`SimSession` participant (`nksim_participant_desc`):** Runs inside the existing deterministic
   fixed-tick loop (`prepare` / `submit` / `publish` / `reset`) alongside MuJoCo. Each tick it reads
   joint velocities, loads, and valve/drive commands, sub-steps the stiff 1D DAE/ODE network, and
   writes back actuator forces, sensor readings (pressure, temperature, bus voltage/current), and
   fault trips.
4. **Fidelity gating:** Active at `Physical` (and selectively `Ideal` where required by acceptance
   checks), bypassed at `Kinematic`, following `FIDELITY.md`.

## Candidate permissive open-source building blocks

### Core in-tree solver (native + Emscripten/WASM)

- **SUNDIALS (`IDA` for DAEs, `CVODE` for stiff ODEs, `KINSOL` for nonlinear algebraic loops)** —
  BSD-3-Clause, portable ANSI C, CMake build, compiles cleanly to Emscripten/WASM. Same solver
  family OpenModelica uses internally.
- **Eigen `SparseLU`** — MPL-2.0, already vendored in Materia, sufficient for small-to-medium
  machine networks (tens to hundreds of states) without adding LGPL SuiteSparse/KLU.
- **`diffsol`** (Rust, MIT) — alternative pure-Rust stiff ODE/DAE solver with WASM support if a
  network solver ever lives alongside the Rust device core.

### Optional external co-simulation (desktop interop)

If we later want to consume plants authored externally in OpenModelica, Simulink, or supplied by
vendors (e.g. hydraulic valve blocks or AEC/BIM HVAC models) without maintaining large external
domain libraries:

- **FMI 2.0 / 3.0 standard C headers** (BSD-2-Clause) wrapped via **`FMILibrary`** (BSD-3-Clause) or
  **`FMI4cpp` / `fmi4c`** (MIT) as an optional desktop `SimSession` participant. (OpenModelica stays
  strictly an offline external tool exporting `.fmu` archives; no GPL code enters the repository.)
- **Watch item:** **`Rumoca`** (Apache-2.0, Rust Modelica compiler) if native `.mo` ingestion is
  ever desired without GPL licensing.

## Incremental rollout (when triggered)

- **PN0. Solver spike.** Vendor or prototype SUNDIALS (`CVODE`/`IDA`) in CMake and verify
  deterministic replay plus Emscripten/WASM build size and runtime.
- **PN1. Effort/flow network core and `SimSession` participant.** Minimal C API + Haxe bindings for
  graph construction, parameter provenance, fixed-tick sub-stepping, snapshots, and reset.
- **PN2. First vertical slice on one active machine.** Pick whichever machine hits a concrete blocker
  first:
  - `sheet-router`: zoned vacuum hold-down pressure drop + shared servo/VFD DC-bus & regen check; or
  - `press-brake`: twin-cylinder hydraulic ram circuit + 4-cup vacuum EOAT seal/bleed network.
- **PN3. Retire one-off simulators.** Migrate `VirtualHeaters`, `BatterySimulator`,
  `SimulatedFluidSupplies`, and `spindle-drive-study/simulate_hob.py` onto the shared network kit
  with regression checks against existing baselines.
- **PN4. Assembly compiler integration.** Lower `.assembly.hxon` `connection` edges and MachineKit
  fluid/thermal/power component specs directly into the compiled network.
- **PN5. Optional FMI 2.0/3.0 participant.** Desktop-only FMU co-simulation loader for external
  OpenModelica/vendor plant models.
