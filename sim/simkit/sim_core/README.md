# NativeKit simulation core

`NativeKit::sim_core` is the deliberately small, headless simulation boundary.
It is enabled with `NK_BUILD_SIM_CORE=ON` and depends only on
`NativeKit::scene`, which in turn depends on `NativeKit::nativekit`.

The world borrows its `nkscene_scene`; it never destroys or owns that scene.
The world owns bodies, joints, shapes, the deterministic simulation clock, and
the selected physics backend. Mutable world operations are single-owner-thread
operations. Callers on other threads should enqueue application commands and
apply them from the simulation owner.

`nativekit_sim_host.h` provides the optional `nksim_host` owner loop.
Creating a host does not start a thread or change the world. `nksim_host_start`
transfers world ownership to the host; `nksim_host_stop` waits for a step in
progress and transfers ownership back to the caller. While a host is running, callers must
not invoke mutable `nksim_world_*`, body, joint, or shape operations directly.
Submit force and joint-target batches through the host instead.

The host supports three scheduling modes:

* `NKSIM_HOST_MODE_EXTERNAL` has no thread of its own. `nksim_host_step` runs
  the tick on the calling thread, one caller at a time, and returns the step's
  owned scene change set. Direct world calls are refused between steps too.
* `NKSIM_HOST_MODE_REALTIME` schedules fixed ticks against monotonic wall time.
* `NKSIM_HOST_MODE_UNBOUNDED` runs fixed ticks as quickly as the host thread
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
of the public C ABI; `NativeKit::sim_mujoco` supplies the physical engine adapter.
MuJoCo types and model/data pointers must not cross the Sim API.

## Reconfiguring material bodies

`nksim_body_reconfigure` replaces a body's complete geometry, motion and
inertial/contact description while retaining its body/node identity, rest frame,
current pose/twist, joints, exclusions and clock. Its descriptor must name the
existing node. Apply it on the world owner, outside an open topology batch:
reconfiguration is atomic, with failed descriptions rolled back before the world
publishes them. Geometry-only updates also retain queued kinematic drives.

`nksim_session_reconfigure_object` owns the shape construction and cleanup for a
session object and keeps its object handle as well. Stop the session first; held
objects refuse. The descriptor's pose is ignored: updating material cannot
teleport its body or rewrite the reset pose. Primitive shapes need no arrays,
convex shapes supply vertices, and compounds supply vertices and piece counts.

Haxe callers use `SimObject.reconfigure`. Its `motion` and `shape` change only
after native success. `initialConfiguration` captures the creation properties,
including copied contact arrays; call `initialConfiguration.restore(object)` to
restore authored geometry/inertia/contact policy explicitly. Reconfigured
properties otherwise persist across `session.reset()`, just as mass changes do;
the session still restores the original creation/reset pose. This lets cutting
replace a raw solid with measured material while native joints, sensors and
captured frames retain valid identities.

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
while hosted, the world belongs to the physics host, topology is
fixed, and session calls may come from any thread. While not hosted, calls
that touch the world must come from the world's owner thread.

Haxeon consumers can use `bindings/nativekit-sim.hxi`, the typed wrappers in
`bindings/haxe/nativekit/sim/`, and `bindings/nativekit-sim.hxmap`.
