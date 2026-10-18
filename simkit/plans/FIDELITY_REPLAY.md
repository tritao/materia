# Kinematic replay (SF2)

**Design.** `KinematicSession<State>` owns a Kinematic clock and immutable empty
dynamics layers. Its source evaluates integer nanosecond times; a failed evaluation
leaves the clock unchanged. It constructs no physics world, runtime session,
device, contact solver or integration substeps. Physics `SimSession` and
`SimulationSpace` retain their existing construction paths. A native Test or
MuJoCo world cannot be relabelled Kinematic.

**Motion.** `motionkit.robot.KinematicProgramReplay` is the supported MotionKit
adapter. It owns a normal `ProgramPlanner` (or `ProgramPlanner.fromCompiled`),
uses the same compiler/certification/window publication, and calls
`ExecutionPlan.evaluateNanoseconds`. Durations come from the native plan as
`durationNs`; clocks never accumulate rounded floating-point durations. Every
sample carries position, velocity, acceleration and jerk from that one evaluation.
Samples also identify intrinsic plan endpoints, events and process boundaries,
so a stateful material consumer can distinguish them from an arbitrary display
scrub stop without choosing different plan clocks. No step counters, motor laws, secondary interpolation or alternate planner enter
this path. Start admission uses each plan's existing position/velocity/acceleration
tolerances. Returned sample arrays are independent of the retained cursor state.

**Boundaries and ownership.** `next(stepNs)` emits the initial state, timed-event
instants and window endpoints, taking a shorter step when needed. It reports
source op/path-distance metadata through the same `ProgramBlock.distanceAt` used
by device execution. Consumed plans and their aligned metadata are retired before
another window starts; events are cached only for the active plan. Persistent
replay state is bounded by the model, one cursor sample and the planner's existing
lookahead, rather than a history of native timed windows. The authored program,
active compiler geometry and stock still have their own memory costs. `dispose`
cancels the owned planner and releases delivered plans; normal application-level
planner shutdown still joins workers at teardown.

**Process barriers.** A dwell advances the clock at a certified stopped endpoint.
`WaitInput` stops replay and exposes the barrier. `provideInput` requires an
explicit matching value and elapsed simulation time, enforces the authored
timeout, and returns the held sample for material updates. Heater readiness,
spindle-at-speed, grasp/contact and operator inputs are not inferred. Planning
wall time is excluded from simulation time. Until a required input is supplied,
the program is incomplete; there is no predicted contact-dependent cycle time.

**Geometry.** `robotkit.runtime.KinematicGeometry` compiles the unchanged
`RobotModel` through the canonical RobotKinematics/RobotCollision adapters,
retains its authored root pose/couplings and reuses FK/query storage. Floating-base
motion without a supplied root trajectory is unsupported. Collision queries cover
the adapter's represented shapes at the sample time; the description preserves
its geometry-coverage notes. They do not replace continuous planner clearance
certificates or yield physical contact forces.

`app.KinematicDeposition` feeds the existing `PrintingStock` using the compiler's
own Cartesian solver and planned filament joint. The deposition model and its
authored material parameters stay the same. `MachiningStock` consumes a
`StockPoseSource`: observed `SimulationAssemblyPart` and commanded
`KinematicStockPose` implement the same frame interface. Cutting, rapid/holder
checks, stock lattices, tolerances and mesh production are shared. Callers choose
sample spacing appropriate to the geometry, as they do for the observed stock
path; exact joint samples alone are not a continuous swept-volume proof.

```haxe
var replay = new KinematicProgramReplay(planner, initialRestPositions);
var sample = replay.next(Trajectory.nanoseconds(0.004));
if (sample != null) {
    geometry.update(sample.state.positions);
    // Apply the same stock consumers using sample.opIndex/distance provenance.
}
// A null sample means planning is pending, an explicit input barrier is waiting,
// or completed is true. Inspect those states; do not fabricate sensor values.
```

**Verification.** Focused tests compare all four joint-state arrays bit-for-bit
with the native sampler across windows/events; exercise admission failure, cursor
ownership, dwell/input timing and native-window retirement; and drive actual bead
stock, an analytically bounded milled slot and a collision query. On Linux the
focused geometry process also audits `/proc/self/maps`: no SimKit physics,
MuJoCo or RobotRuntime library is loaded. The default MotionKit and editor suites
include these regressions. Physical control, model data and tolerances are unchanged.

**Matched scaling workload.** `app.KinematicReplayGeometryTests` lowers a synthetic
printer square contour through the real printer G-code/ToolpathMotion/TR3 path.
1x/4x/8x repeat the contour; this is not the full reference cube or gear. Whole-drain
and streamed runs use identical compiler settings and must match native plan
clocks and counts exactly. Raw process CPU/RSS, plan-ready latency, sample latency
and delivered-unretired window counts are recorded in
[fidelity-replay-benchmark.json](fidelity-replay-benchmark.json).

**Remaining.** A long merged contour still has growing pre-publication planner
work: plan-ready time grows with contour length, while replay's first evaluation
adds only microseconds. These measurements do not establish constant startup for
arbitrary path sizes. This is visible before the Kinematic sampler receives any
plan; no timing/certification shortcut was introduced to hide it. Full printer/
pellet geometry acceptance is SF6. [Ideal and check declarations](FIDELITY_CHECKS.md)
keep contact evidence separate from Physical tracking/force accuracy. Editor mode selection and scrub integration are SF5. RF13 and online
motion remain separate work.
