# NativeKit simulation core

`NativeKit::sim_core` is the deliberately small, headless simulation boundary.
It is enabled with `NK_BUILD_SIM_CORE=ON` and depends only on
`NativeKit::scene`, which in turn depends on `NativeKit::nativekit`.

The world borrows its `nkscene_scene`; it never destroys or owns that scene.
The world owns bodies, joints, shapes, the deterministic simulation clock, and
the selected physics backend. Mutable world operations are single-owner-thread
operations. Callers on other threads should enqueue application commands and
apply them from the simulation owner.

`nativekit_sim_host.h` provides the optional `nksim_host` owner-thread loop.
Creating a host does not start a thread or change the world. `nksim_host_start`
transfers world ownership to the host thread; `nksim_host_stop` joins it and
transfers ownership back to the caller. While a host is running, callers must
not invoke mutable `nksim_world_*`, body, joint, or shape operations directly.
Submit force and joint-target batches through the host instead.

The host supports three scheduling modes:

* `NKSIM_HOST_MODE_EXTERNAL` waits for `nksim_host_step`, which returns the
  step's owned scene change set.
* `NKSIM_HOST_MODE_REALTIME` schedules fixed ticks against monotonic wall time.
* `NKSIM_HOST_MODE_UNBOUNDED` runs fixed ticks as quickly as the owner thread
  can complete them.

Every host publishes an immutable latest `nksim_snapshot`. Snapshot reads do
not touch the mutable world and are safe after the host has handed them to a
consumer. `pause` stops automatic scheduling but does not prevent an explicit
host step.

Each `nksim_world_step()` performs one fixed tick. The built-in backend is an
internal gravity-only, no-collision backend used to test the headless boundary.
It integrates dynamic bodies, accepts kinematic scene poses, and leaves static
bodies at their scene-initialized pose. A kinematic body moves with the twist
implied by its scene node's motion over each tick (finite difference of the
previous and new node pose, angular velocity from the relative rotation); the
first tick after `nksim_body_set_state`, `nksim_host_submit_body_states`,
`nksim_body_reset`, or `nksim_world_reset` is a teleport that carries the
written twist instead. Scene poses are single precision, so the inferred
velocity carries roughly one float ulp of position per tick of noise (about
6e-5 m 1000 m from the origin). A writer that knows its motion exactly calls
`nksim_body_drive` (or `nksim_host_submit_body_drives`) instead: the next tick
moves the body continuously to the given double-precision pose and reports
exactly the given twist. Without a drive the body follows its node again; a
node left where the drive put it holds the body there at rest, and node
motion is differenced against the previous node pose. Bodies articulated beneath
a kinematic root report its twist added to their motion relative to it. After backend state is read, dynamic
body poses are committed to the scene in one transaction and the owned
`nkscene_change_set` is returned in the step result.

Physics backends are an internal C++ contract. They are deliberately not part
of the public C ABI yet; `NativeKit::sim_mujoco` is the first engine adapter
planned for this boundary. MuJoCo types and model/data pointers must not cross
the Sim API.

## Shared sessions

`nativekit_sim_session.h` is the owner of one shared simulated space. A
session borrows a world and its scene and owns everything participants share:
the fixed-step clock, explicit stepping (`nksim_session_step`), the realtime
owner loop (`nksim_session_start`/`stop`), reset, and consistent captures
(`nksim_frame`). Robots, people, and props attach to a session; none of them
owns physics.

* **Objects** are single static, kinematic, or dynamic environment bodies
  (box, sphere, capsule). Kinematic objects can be driven while running.
* **Actors** are groups of kinematic bodies that follow a timed trajectory.
  Writers push keyframes in simulation time; each tick moves every part to its
  pose interpolated at the tick's end, with the velocity of that motion, so an
  actor pushes dynamic bodies and is never pushed. A writer stepping the
  session itself pushes one keyframe per tick; a writer feeding a realtime
  session keeps a lead of a few ticks. Pushing at or before an existing
  keyframe replaces the rest of the trajectory.
* **Participants** are native systems with per-tick callbacks: every
  participant prepares its commands (one failure discards everyone's and skips
  the tick), then submits physics inputs, physics advances, and every
  participant publishes from the new snapshot. Callbacks run under the
  recursive session lock and may call any session function. The participant
  interface is native only; Haxe code takes part through objects and actors.

The session hosts the world from its first tick or start until stop or reset:
while hosted, the world belongs to the physics owner thread, topology is
fixed, and session calls may come from any thread. While not hosted, calls
that touch the world must come from the world's owner thread.

Haxeon consumers can use `bindings/nativekit-sim.hxi`, the typed wrappers in
`bindings/haxe/nativekit/sim/`, and `bindings/nativekit-sim.hxmap`.

## Fidelity and model layers (SF1)

`SimWorldOptions.fidelity` selects `SimulationFidelity.Physical`, `.Ideal`, or
`.Kinematic` at world construction; `.Test` selects diagnostic test dynamics.
The native world resolves the backend default once and owns the immutable layer selection; every borrowing `SimSession` exposes
that same `fidelity` and `modelLayers`. RobotKit's `SimulationSpace.create` passes
this option through with its integration options. Neither participants nor solver
reconfiguration can relabel an existing world.

Physical keeps the existing dynamics, contact and authored drive effects together.
It does not add motor holds, change gains, compensate sag, or change planning and
model compilation. MuJoCo's existing execution is the Physical implementation;
explicit Physical and the unchanged default follow exactly the same code path.
The parity regression compares the bits of every body pose and velocity component
for 100 ticks including falling and contact, rather than only a final tolerance.

Ideal selects rigid position-source constraints and rigid transmissions in the
MuJoCo topology; authored servo gains, belt/reducer compliance and helical spring
stiffness do not enter those constraints. Effort/flow sources retain capacity
limits and contacts. Position sources are prescribed coordinates, not a claim of
motor torque capacity or tracking accuracy. Their residual is the numerical
constraint solver's, with its timestep floor; they are not exact plan replay.
Virtual step-counter devices are rejected in Ideal instead of retaining hidden
quantization. Physical retains their existing execution. See
[Ideal and declared checks](../plans/FIDELITY_CHECKS.md).

Kinematic replay uses `KinematicSession<State>` over
an authoritative timed-state source, without constructing a native physics world.
Requesting Kinematic on a Test or MuJoCo world still fails with
`NKSIM_ERROR_UNSUPPORTED`: those numerical backends are not plan replay.
See the [replay contract](../plans/FIDELITY_REPLAY.md). The deterministic test backend is neither replay nor an
engineering Ideal implementation. It has the concrete `Test` level and a separate
`testDynamics` layer (simplified body dynamics, projected joint targets and collision
proxies). It remains useful for device, protocol, runtime and orchestration checks.
Every session has non-null fidelity and layers; default selection resolves to a
concrete supported level. Zero is a construction request only, never a session result.
`Test` is a diagnostic category, not a fourth engineering accuracy tier: it cannot
qualify a Kinematic, Ideal or Physical engineering check. Enum numbers are not an
accuracy ordering. Observation capabilities remain a separate backend contract.

The C descriptors use former reserved storage without changing struct size or
existing field offsets. Zero-initialized world descriptions retain their
backend's existing behaviour. Unsupported explicit levels fail before allocating
a world; changing integration, resetting and starting a session retain its profile.

## Typed joint frames

`SimWorld.createJoint` and `MujocoSimWorld.createJoint` require two local rest
frames (`SimPose`), one in each body's coordinates. Both must locate the same
world pivot and orientation. The hinge/slide axis is body A's local +Z. This
exposes the native contract instead of guessing zero anchors for separated bodies.
For bodies at world X=0 and X=1, local pivots X=1 and X=0 meet. The binding smoke
checks that zero/zero is rejected, matching frames preserve the initial pose,
and the driven joint then moves. Native frame consistency checks stay unchanged.
