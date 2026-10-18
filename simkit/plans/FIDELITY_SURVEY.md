# Fidelity survey and baseline (SF0)

Baseline: published Materia main `255d1fb261c64be318824da6a14f1b4f23f7fdbe`.
The survey and measurements run in the isolated `simulation-fidelity` worktree branch;
the shared main checkout's uncommitted work is excluded. No simulation law changes here.

This is a frozen workload snapshot. During collection, main advanced to
`63c5c08d5f11dc58136580e4bb8b8624813bf9ba`, adding CAD refinement and gripper
geometry/reference checks, including another MachineKit group. Those changes are
outside the original measurements; do not label those as measurements of newer main.
The [gripper supplement](fidelity-gripper-baseline.json) refreshes main's new
`GripperIntegrityTests.run` group on `63c5c08d5`: **8.95 s**, **206,212 KiB** peak,
six supported tool configurations through jaw travel, all passing. Its model/CAD
sources match that main; it does not construct a physics session. The original
192 observations remain unchanged.

## Current effects and ownership

| Effect | Construction and execution boundary | Current behaviour |
|---|---|---|
| Backend | `robotkit/sim/haxe/robotkit/runtime/SimulationSpace.hx`, `create` | Selects deterministic or MuJoCo once; owns a `SimSession`, clock and integration options. Backend is not a fidelity level. |
| Deterministic dynamics | `simkit/sim_core/src/physics_backend.cpp`, `TestPhysicsBackend` | Position/servo targets apply exactly; coupling followers are projected. Simplified body/contact behaviour and unsupported force observations prevent treating it as either the proposed Kinematic or Ideal level. It still runs the runtime/device path. |
| MuJoCo dynamics | `simkit/sim_mujoco/src/mujoco_backend.cpp` | Bodies, gravity, contacts, joint/tendon equalities, springs, dampers, servo feedforward and feedback. Zero-stiffness transmissions retain main's finite solver impedance. Maximum-impedance transmission changes are on the RF13 follow-up. |
| Servo gains | `robotkit/core/haxe/robotkit/runtime/RobotRuntimeCompiler.hx` | Existing authored servo gains and coupled-servo defaults are reflected through transmission ratio squared. This is published-main behaviour, independent of RF13. Preserve it in the initial Physical level. |
| Device holding | `robotkit/runtime/src/simulation.cpp`, device construction and `apply` | Native descriptors already accept optional hold stiffness/damping; positive values select a servo target. Otherwise device positions use the generic position target (MuJoCo's 10 Hz, critically damped acceleration law). RF13's general motor-model-derived hold policy is **not** on this main. Do not silently enable it as part of fidelity selection. |
| Transmission compliance | Runtime compiler; `simulation.cpp`, `spring_coupling` and coupling classification; MuJoCo coupling responses | Positive stiffness creates a physical spring with authored damping and optional position-dependent stiffness law. Zero stiffness uses an equality; genuinely kinematic fan-outs bypass backend spring simulation. The deterministic backend's exact projection hides this deflection. |
| Device steps | `robotkit/device_virtual/src/lib.rs`, `robotkit/runtime/src/virtual_device_endpoint.cpp` | Device execution and board counters sit between timed commands and simulated targets. Queueing, clock conversion, integer step bases and rounded counter observations are distinct from the planner's continuous polynomial. Kinematic replay must bypass device stepping, without changing the plan. |
| Process peripherals | `robotkit/device_virtual/src/heaters.rs`, `nutrunner.rs`, `welder.rs` | Thermal and tool-process state advance with device/peripheral ticks and process inputs. Geometry replay must not fabricate qualified temperature, torque or weld-process observations when their models are omitted. |
| Physical observation | `app/src/PhysicalJoints.hx`; `app/src/PrintProgramPlayer.hx` | Link-derived physical coordinates differ from counter-reported coordinates. Current physical observations reference after settling; RF13's absolute references/counter changes remain separate. Deposition reads the physical nozzle on physical runs. |
| Pneumatics | `robotkit/runtime/src/simulation_robot.cpp`, `apply_cylinder_valves`; `RobotRuntimeBlueprint.pneumaticStabilityInterval` | Pressure/flow drives and end stops are physical process state, not trajectory axes. Force, moving mass, cushion distance and rated speed set the stable interval. Valve latches update only after validation. |
| Substeps | `SimulationSpace.requireDrives`, `requireInterval`, `requireContact`; backend stepping | Pneumatic/servo intervals and authored contact time constants raise substep count for either backend; stiff intervals select implicit integration. The session's outer tick remains separate. Lower fidelity must derive integration needs from its selected layers. |
| Brakes and failures | `robotkit/runtime/src/simulation_robot.cpp`, `simulation.cpp`; `simkit/sim_core/src/BrakeState.hpp` | Coil/release/application state, effort limits, faults and de-energized response share the execution session. Kinematic geometry cannot certify holding torque or stopping under load. |
| Geometry and material | `app/src/PrintingStock.hx`, `app/src/MachiningStock.hx`, program players | Stock/deposition observations consume tool poses. SF2 needs a plan-sampling pose source while keeping compilation, certification, streaming and event ordering unchanged. Contacts must not be inferred from geometric overlap alone. |

The opening paragraph of [FIDELITY.md](FIDELITY.md) describes the intended complete
physical stack. RF13 was subsequently split out before publication: this baseline
contains the existing servo/device mechanisms above, not RF13's completed hold model.
SF1's bit-identical Physical contract refers to this pinned baseline. Future RF13
integration needs its own acceptance; it cannot be smuggled into that contract.

## Check dependencies

These are survey classifications, not executable declarations. SF3 must classify
individual assertions and split mixed cases before moving them to a lower level.
A name containing "physical" does not by itself establish a dynamics requirement:
`RobotArmPhysicalTests` primarily checks physical part/BOM/inertia compilation.
Conversely, an analytic-planning case may also perform an execution smoke check.

| Cases/assertions | Effects actually required | Lowest candidate level |
|---|---|---|
| Printer frame placement, CAD/clashes, compiler metadata, tool layout, naming/BOM/part/catalogue dimensions | Geometry, assembly transforms and model data; some need no simulation | Kinematic, or ordinary model unit check |
| Reach, IK, path limits, clearance sweeps, stock/deposition geometry, plan clocks | Certified timed joints, FK, geometry queries and ordered process events | Kinematic, after isolating device/contact assertions |
| `printer-cube`, `printer-cube-short` | Current selectors exercise execution and physical-observation bounds as well as geometry | Keep Physical as written; add a separate geometric check for SF2 |
| `printer-project`, `printer-mirror`, router homing, virtual screwdriver | Counters, transport, sensors, device admission, event ordering | Keep current execution checks; bypassing the device would invalidate their purpose |
| `printer-stiffness`, `printer-sag`, `printer-physical`, `printer-cube-short-physical`, `printer-shaping` | Elastic deflection, link-observed nozzle, settling, resonance and shaping residual | Physical |
| Track/overhead/gantry welding, mill tracking/reset, cobot tracking | Tracking errors, controller dynamics, transmission compliance and observation reference | Physical |
| Force search, physical thread, screw loss/recovery and housing fastening | Contact forces, effort limits, friction, compliance and tool/process feedback | Physical |
| Grasp/handoff, tending exchange/vise, gantry pick/place, feeder/blow-feed | Contact-supported parts, valves, process state, end stops, sometimes force/settling bounds | Ideal for isolated contact/cycle checks; Physical for force/settling assertions |
| Brake, sag/hold, supply cutoff and force-dependent pneumatic checks | Load, effort limits, brake timing and compliant/pressure response | Physical |
| Mobile mission/registration/energy and mixed `core` | Geometry/localization/energy plus contact and process assertions | Retain current mixed execution; audit assertions before lowering |
| MachineKit smoke groups | Mostly model/CAD/compilation assertions, including servo/brake/pneumatic *data* | No dynamics unless the group actually creates and advances a simulation; retain model checks at all levels |

All project-source selector and MachineKit group measurements are recorded in the
[baseline CSV](fidelity-baseline.csv), with [provenance](fidelity-baseline.json).
The selected project-source matrix includes focused variants;
it is not the registry's default suite executed in one process. Its ten inherited
failures stay failures in the baseline: tending's 75% target and nine mobile-welder
checks. A lower level must never turn them into claimed physical passes.

The existing unsharded MachineKit command took **1,683.07 s**, peaking at
**416,468 KiB**. Its group timers sum to 1,678.5 s: `PressBrakeChecks.run`
accounts for 1,068.3 s (64%) and `CobotArmPreview.CobotArmChecks.run` for
251.4 s (15%). These construct/check geometry, poses and model data, including
press-brake bend-sequence planning over 150–250 grip candidates, rather than
step a physics session. Fidelity levels therefore cannot remove that 79% of
the measured MachineKit cost. The suite command includes the workspace wrapper
and its cached build/configure actions; the group shards measure HashLink directly.
Keep CAD/model construction and physical stepping
separate when assessing SF6; no suite-wide speedup is assumed.

A one-second, 49 Hz native sample during the long deterministic staged-screw
run (`build/sf0/staged-sample.txt`) is dominated by `TestPhysicsBackend::step`
collision support mapping and rotations. This is a qualitative sample, not a
whole-case stage breakdown. The deterministic backend still resolves geometry
while stepping the session. SF2's exact plan replay bypasses these dynamics
steps and device execution.
`SimulationSpace.requireDrives` currently derives servo and pneumatic stability
requirements without a backend guard. Thus the exact-target deterministic backend
also inherits physical integration requirements. SF1 must inventory active layers
when deriving intervals; the initial Physical configuration preserves today's
intervals, while omitted layers must not impose their integration cost.

## Measurement contract

- Record process wall time, user/system CPU time, exit code and peak RSS. Run the
  measurement **inside** heavy-run: queued time is not execution time. The old
  orchestration `seconds` field included queue wait and is unsuitable for SF6.
- Keep first-command/admission latency separate from first observed joint motion.
  Changing a simulation layer's response does not measure a planner improvement.
- Linux `/usr/bin/time -v` reports KiB for maximum RSS. For a command spawning
  subprocesses this is the process-tree high-water statistic reported by time,
  not summed simultaneous cgroup memory. Keep the same runner and definition in
  comparisons; do not mix it with an aggregate memory budget.
- New Linux measurements also record `enclosingCgroupMemory`: the v2 scope's
  peak bytes, limit and OOM kills. This includes detached compiler servers and
  simultaneous descendants omitted by GNU time's RSS statistic. Use it to size
  heavy-run guards, not as a replacement for the frozen RSS column. A scope
  containing multiple commands has a cumulative peak; its scope name identifies
  that context. Missing cgroup data is `null`. A killed measurement with no result
  JSON is incomplete, never a passing or comparable observation.
- App measurements reuse the publication checkpoint on this exact production
  source, with its documented source-equivalent rebase and final docs-only changes.
  Rows retain their original source head and log digest. Queue times are discarded.
  Missing measurements are rerun on the pinned main; failures retain nonzero codes.
  These process measurements include project loading, CAD generation, planning and
  execution; they are not isolated physics-solver timings. Project entrypoint/cache
  state must also match before attributing an improvement to fidelity selection.
- MachineKit's existing unsharded baseline records suite wall/peak memory and 86
  group wall times. Fresh one-group-per-process shards add independent peak RSS;
  those include process startup and cannot be summed to predict unsharded time.
- Raw logs live under `build/` and are not versioned. The CSV preserves numbers,
  evidence paths and SHA-256 digests. Keep raw artifacts with benchmark reports.
- Recompare on the same machine/load, compiled binaries, cache state, input,
  solver settings, timestep and runner. Baseline wall times are observations, not
  deadlines; a cache miss or concurrent heavy job is a measurement confounder.

For future cases, put the shared memory/slot guard around:

```sh
python3 simkit/tools/measure_fidelity.py --suite app --case CASE \
  --output build/fidelity/CASE.json -- COMMAND ARGUMENTS
```

This records the command, HEAD, tracked-dirty flag, UTC timestamp and measurements,
and returns the case's actual exit code. Build first; do not include compilation
in a simulation-only comparison. Raw stdout/stderr remain available to the caller.

## SF1 boundary

Own the future level on `SimulationSpace`/session construction. Backend choice stays
orthogonal. Select model layers before topology compilation and reject unsupported
observations through the session capability contract (the existing contact-wrench
check is a starting point). Do not change the execution plan, devices, tolerances,
generic servo policy, coupling impedance or Physical results to implement the enum.
Backend and level are separate choices, but unsupported combinations must be
rejected. The frozen SF0 deterministic observations have no recorded level; do not
retroactively relabel those measurements. New sessions use the explicit diagnostic
`Test` level, which cannot qualify an engineering Kinematic, Ideal or Physical check.
Select materialized layers from the same immutable model data; model compilation
must not silently produce a different machine for a different level.
Kinematic replay is SF2; migrating assertions and selecting faster cases is SF3.
SF4's deviation prediction must include the current drive's tracking lag,
quantization, observation reference and numerical constraint error as well as
elastic stretch. Labelling this baseline Physical does not resolve RF13's open
control/holding issues or make the current generic law an ideal drive.
