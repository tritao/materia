# MotionKit

MotionKit is the transport-neutral motion layer between mechanical design and
RobotKit execution. The bootstrap package currently provides:

- reusable Cartesian path points, line and planar-arc primitives, and ordered
  geometric paths;
- immutable timed joint trajectory samples;
- a native polynomial trajectory evaluator with degree 0–5 segments,
  analytic derivatives and a Haxe wrapper;
- deterministic synchronized velocity/acceleration planning with jerk in the
  public limits API, plus tangent-aware line/arc lookahead with exact-stop and
  blend modes;
- a semantic `MotionSystem`/`MotionAxis` view over any RobotKit `Robot`;
- software homing to an authored coordinate plus bounded timed jogging through the same logical-axis API;
- a MachineKit `LinearAxis` compiler that produces a two-link prismatic
  RobotModel and a runtime-ready MotionSystem blueprint.
- buffered trajectory execution with native execution plans and a trajectory
  queue, including bounded streaming for trajectories longer than one chunk.

The pure `motionkit` package contains paths, planners, trajectories and logical
axes. `motionkit-robot` provides `materia.motion.robot.MotionSystem` and
`materia.motion.robot.MotionSystemBlueprint` for RobotKit integration. Compiling a
MachineKit assembly into a blueprint is `materia.machine.motionbridge.MachineKitRobotCompiler`
in the `machinekit-motion` unit (`machinekit/motion`), above both kits.

## Native C API

The public C interface is [`native/include/motionkit.h`](native/include/motionkit.h).
It includes [`trajectory_core.h`](../trajectory/native/include/trajectory_core.h)
for result codes, trajectory handles, annotations, and `MK_MAX_JOINTS`.
Functions return `MK_OK` or an `MK_ERROR_*` code unless they return `void`.
Set the `struct_size` field of each structure that has one to `sizeof` that
structure before passing it to a function.
Array parameters marked `MK_IN_ARRAY` and `MK_OUT_ARRAY` use the named count or
capacity parameter; allocate the full requested length before calling.

### Planning flow

1. Create an EAIK solver with `mk_eaik_create`, or supply a Cartesian model.
   `mk_eaik_forward`/`mk_eaik_inverse` and their Cartesian counterparts expose
   the underlying analytic solutions.
2. Define the target pose, orientation lattice, external-axis lattice, serial
   cell model, and finite joint limits. Use the lattice `*_count` calls to size
   lattice output; create a candidate batch to obtain the candidate count, then
   read its compact arrays.
   Candidate generation preserves all legal cells, branches, and periodic lifts.
3. Select a continuous sequence with `mk_search_ladder_compact_filtered`.
   Pass an empty blocked-edge list when no transitions are excluded.
   `mk_path_differential` and `mk_refine_redundancy` support
   derivative solving and redundant-coordinate smoothing.
4. Create a joint path with `mk_path_create`. Use `mk_time_path` for a timed law
   and lowered trajectory, or create a time law directly and call
   `mk_path_lower`. The returned trajectory uses the trajectory-core API.
5. Apply the needed trajectory transforms: coupling projection, segment
   merging, input shaping, and joint advance. These return new owned
   trajectories; certify the final transformed result for its intended task
   and device before execution.

The independent `mk_generate_state_to_state` call creates an offline Ruckig
trajectory from joint start and target states. Its synchronization and control
modes are declared beside its request type in the header.

### Timing choices

| API | Use |
| --- | --- |
| `mk_time_path` | Time one complete path for fixed start and end speeds. |
| `mk_path_timing_session_*` | Reuse one path and limit snapshot for several endpoint-speed queries. Returned laws and trajectories have independent ownership. |
| `mk_path_timing_stream_*` | Advance windowed timing and inspect guarded previews. Commit retires raw timing into transform context; it does not publish an executable result. |
| `mk_time_path_reference` | Compare adaptive timing against the dense reference grid in tests and tools. |

Path distance `s` and its derivatives use the caller's consistent path and
joint units. Timing endpoint speeds are path-distance units per second, not
squared speeds. Time-law queries use seconds from the law's epoch; time-stage
and trajectory timestamps use nanoseconds. Pose quaternions are `(x, y, z, w)`.

### Ownership and output sizing

Every handle returned through an `MK_OWNED` output belongs to the caller.
Release it with the matching `*_destroy` function; trajectory handles use
`mk_trajectory_destroy` from trajectory core. Destroying a timing session or
stream does not release laws or trajectories already returned to the caller.
Destroy preview tokens even after committing them. Functions that produce a
copy of a trajectory leave the input handle owned by the caller.

For variable-length lattice output, call the corresponding `*_count` function
first, allocate that many records, and pass the allocation as the capacity.
Candidate batch creation returns a count; `mk_read_candidate_batch` requires
exact joint, wrap, and coordinate array lengths. Their row layout is specified
beside the functions
in the header. Check each result code and the returned count or report before
using output data. The declaration comments in `motionkit.h` give the specific
contract for every exported function.

MachineKit dimensions are authored in millimetres. The compiler converts them
to RobotKit metres, places the logical zero at the axis's lower travel limit,
and retains the motor and lead-screw identity on the compiled actuator. The
actuator ratio follows the thread hand: positive rotation about +Z moves a
right-hand nut toward -Z.

The first end-to-end path is intentionally small:

```haxe
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.robot.MotionSystem;

var blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x");
var runtime = simulation.addRobot(blueprint.runtime);
var robot = new SimulatedRobot("gantry-x", runtime, blueprint.model.name,
  [for (link in blueprint.model.links) link.name],
  [for (joint in blueprint.model.joints) joint.name]);
var machine = MotionSystem.fromBlueprint(robot, blueprint);

machine.home();
machine.moveAxes([new AxisTarget("x", 0.04)], new MotionOptions(0.08, 0.4));
while (machine.isMoving()) {
  machine.update();
  simulation.step(nextTimestamp);
}

machine.jog("x", 0.02, 1.0);
while (machine.isMoving()) {
  machine.update();
  simulation.step(nextTimestamp);
}
```

`home()` moves to the authored home coordinate using a planned trajectory. It
does not reference a physical limit switch or establish a hardware zero.

For a direct XYZ machine, the same system can plan and buffer a Cartesian
polyline:

```haxe
machine.movePath(GeometricPath.lines([
  new PathPoint(0.0, 0.0, 0.0),
  new PathPoint(0.1, 0.0, 0.0),
  new PathPoint(0.1, 0.1, 0.0)
]), PathPlanningOptions.blend(0.001));
```

Exactly affine solvers declare both joint displacement per metre and their
actual forward differential through `AffineJointMap`. The default affine
timing backend uses these to allocate per-joint interpolation budgets whose
combined Euclidean tool-position error is at most 1 µm relative to the admitted
joint path. This includes independent rounding of follower rows and the map's
conditioning; a generic inverse of the joint map is insufficient. Unmapped
process coordinates and appended motor constraint rows retain their separate
joint-space accuracy cap. All streams snapshot explicit per-joint budgets
before preparation and use the same adaptive polynomial lowerer. Joint and
motor velocity, acceleration and jerk still pass continuous certification.

The runtime executes native trajectory plans on its owner clock and publishes
queue depth and tagged progress through `RobotSnapshot`. MotionKit refills
long paths in bounded plan chunks. Native HOLD and RESUME slow and restart the
path clock within joint acceleration limits. Non-final chunks declare that
more motion follows, so a late refill triggers controlled underflow braking.
The runtime rejects plans that violate joint limits and bounds queue depth.

## What “validated” means

`ValidationReport.guarantees()` summarizes each check as `Proven`,
`Sampled(resolutionNs)`, `Unchecked`, or `Failed`. Joint position, velocity,
and acceleration bounds are checked against polynomial extrema over the full
trajectory when those limits are claimed. Jerk and continuity are reported
separately; either can be `Unchecked` if its limit was not supplied. An
unchecked check is not a safety guarantee.

Derivative reports always measure polynomial extrema; jerk also checks segment joins.
A position, velocity or acceleration jump beyond arithmetic and integer-clock
uncertainty reports infinite jerk at that join, with the discontinuous
derivative's order. A jerk claim fails there even if a separate continuity
allowance would admit the jump. Without a jerk limit the measurement remains
`Unchecked`; a finite measured value alone does not certify a drive limit.

Cartesian task-space deviation is checked at samples no more than 1 ms apart
for timed paths and manipulator programs. `Sampled` describes coverage at
those points, not a continuous bound between them. The report retains the
actual sampling resolution and any unresolved assumptions. Each execution
plan exposes the summary through `plan.guarantees()`; active manipulator
programs include it in `ManipulatorProgress.guarantees`.

`materia.motion.trajectory.Trajectory.fromPositionSamples` builds degree-1 native
segments. Native velocity is each segment's chord slope; acceleration and
jerk are zero within that segment. Robots used with MotionKit must support
execution plans and the trajectory queue.

Every change of speed obeys the joint limits. A moving Ruckig axis move, jog,
or home can retarget from the runtime's committed state. Degree-1 path moves
still stop first, so `moveLinear` may return null while motion is in progress.
`movePath` needs the machine at rest, since a path must start where the machine
is. CNC semantics and G-code remain outside MotionKit.

A `jog` issued while the same axis is already jogging changes speed or
direction without stopping. The runtime replaces the Ruckig plan beyond
the committed horizon; a late replacement is retried once before falling
back to stop-first.

Axis moves are planned in logical axis units and mapped onto joints, so the
motors of a geared or dual-motor axis stay in proportion throughout a move.

Queued trajectories currently run back to back with a 1–2 control-cycle pause
between them: the next one is only sent once the runtime has drained the
previous one. Planned moves start and end at rest, so this costs throughput
rather than smoothness. Sending the next trajectory ahead of time is the next
buffered-execution increment.

Run the focused native-backed test with:

```sh
./haxeon/scripts/haxeon run --project motion/tests/haxeon.toml
```

The standalone native CMake suite uses Boost.Multiprecision headers
(`libboost-dev` on Debian/Ubuntu) for its independent high precision composition fixtures.

### Sensor homing

Physical home switches carry `homeAfter` prerequisite joint IDs. MachineKit authors these with
`assembly.homeAfter("x", ["z"])` after registering all switches. Assembly flattening scopes the
references with the owning machine; saved assemblies and RobotModel artifacts retain them.
Missing prerequisites, dependency cycles and disagreeing switches on one coordinate are rejected.
The shared robot queue executes the validated order serially; axis names do not imply clearance.

Homing searches for a switch, stops through the runtime owner, and plans a finite backoff to
release it. The approach starts only after the endpoint is at rest, all contacts are open and
release clearance is confirmed. It never substitutes a captured search edge for the final approach.
Captured-edge sources identify their capability even before the first crossing. Such sources
must supply a fresh crossing position and counter; digital-only sources use a speed derived from
switch repeatability and observation period. Capability changes and missing captures fault.

`HomingDynamics` includes command/observation latency, acceleration and the planner's jerk limit
when bounding switch approach speed. Runtime command admission and the owner period establish the
default latency; `MotionSystemBlueprint.homingLatencySeconds` can state a longer measured response
budget. Jerk defaults to acceleration divided by the owner period as a planning policy, rather
than a claimed hardware specification. Finite plans use the same acceleration and jerk limits.
Captured approaches reserve physical end-stop room, and independent motor holds additionally
require an authored racking tolerance. Stop, hold and calibration acknowledgements remain barriers.

Homing retains the runtime's finite coordinate search window. A cold start whose unknown counter
origin places the switch outside that window faults at the boundary; it does not expand travel
blindly. Full-stroke homing from arbitrary unknown origins requires a matching runtime/device
search-window contract. Displaced authored poses with known coordinates remain supported.

Long TOPP-RA paths use bounded solver windows. A backward sweep propagates the
complete interval of squared speeds that can still reach the final condition;
a forward sweep chooses the fastest reachable speed inside the next interval.
The first window's backward pass is performed by its forward call. Later windows
retain their compact controllable intervals and upper controls, release the solver
constraint tables, then reconstruct one solver workspace at a time for the forward
pass. The backward LPs are not repeated. Retained state grows with the path grid;
large constraint tables remain bounded by one window. Both interval
ends travel between windows, and squared speeds stay squared at interfaces to
avoid a square-root round trip. The old boundary shares and retry ladder are
removed. `mk_timing_report.boundary_lowerings` remains in the ABI and is zero.

The TOPP-RA fork exposes `computeControllableSetsFromSquaredSpeed` for the
backward-only pass and `computePathParametrizationFromSquaredSpeed` for a fixed
start and a terminal interval. Both APIs use squared-speed units throughout;
the legacy C++ entry point retains its historical mixed endpoint convention.
`releaseSolverWorkspace` and `computeForwardFromControllableSets` reuse a successful
backward pass on its owning algorithm. Grid, stage count, initial bounds and solver
setters invalidate reuse; a failed backward pass cannot leave a usable cache. Paths
and constraint objects must remain immutable for the algorithm's lifetime. No cache
can be transferred between problems. This currently reuses an unchanged terminal
condition; incremental backward updates for changed endpoints remain a follow-up.
Free terminal intervals are intersected with the physical final-point limits.
A fixed start is checked by its stage LP, avoiding rejection from an inward
rounded projected interval endpoint. Exactly fixed Seidel coordinates reduce to
a scalar LP. A cached backward control is used early only when it also reaches
the next upper bound, which certifies the forward optimum; velocity plateaus
with multiple controls still solve the forward problem.

This window composition is exact for the selected discrete constraints, subject
to solver arithmetic. The adaptive grid, curvature reserve, nanosecond lowering,
and continuous validation retain their separate roles. An interpolation trial
without the reserve exceeded the 12.5 m/s² limit on the 50 µm corner (12.5107 m/s²),
so collocation and the existing curvature reserve remain in use. Interpolation
adoption needs another continuous-error argument or refinement before it can
replace that policy.
