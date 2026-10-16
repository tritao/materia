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

Snapshots and session frames retain each contact's geometry and optional solver
wrench in the same capture. `nksim_snapshot_get_contact_wrench` and
`nksim_frame_get_contact_wrench` use the corresponding contact index, without
changing the original `nksim_contact` layout. Force is in newtons and intrinsic
torque in newton-metres, expressed in world axes at the contact point. The
reported wrench acts on `body_b`; `body_a` receives its negative.

`SimFrame.contactWrenchOn(body, origin)` sums all active contact loads on a body
about a specified world point in metres; the default origin is that body's
frame origin. It applies the moment arm `(contact.position - origin) × force`.
The result includes contact loads only, not gravity, commanded forces or joint
reactions. A rigid body shared by several mounted parts receives their combined
contact loads. `SimObject.nativeBody()` identifies its actual contact participant.

The `NKSIM_WORLD_FEATURE_CONTACT_WRENCHES` capability is captured with each
snapshot/frame. On a supporting backend, an unconstrained body has measured
zero contact load. Unsupported feedback returns `null` from the typed aggregate;
an unavailable active contact also prevents a partial sum being reported as a
complete measurement. Proximity-only records have no solver wrench. Captured
values remain unchanged after later ticks, resets and owner destruction, until
the snapshot/frame itself is disposed.

MuJoCo worlds can opt into friction-only NoSlip post-processing with
`SimWorldOptions.noSlipIterations` and `noSlipTolerance`, or
`configureNoSlip(iterations, tolerance)` (C: `nksim_world_configure_noslip`).
Configuration requires the owner thread and world clock zero. The nonnegative
iteration cap fits a signed 32-bit integer; zero disables the pass. Tolerance
must be finite and positive, defaults to `1e-6` in the typed constructor, and
requires an explicit iteration cap. Unsupported backends refuse the setting.
Unset options retain the original solver. Existing C descriptors keep their
layouts, and settings persist through topology recompiles and world reset.

The tolerance is an early-termination criterion, not a bound on remaining slip.
Public-API tests distinguish increasing the work cap from tightening convergence
and verify disabling, reset/rebuild persistence, invalid inputs and owner-thread
checks. NoSlip changes the contact solve through a friction post-processing
correction; complex multi-contact stability needs separate evaluation, and
contact inverse dynamics is no longer well-defined. It does not calibrate
friction coefficients or guarantee zero slip. Applied contact windows record
the corrected forces actually used by each native substep.

MuJoCo forward/step calls run inside a thread-local error scope. Fatal engine
errors become `NKSIM_ERROR_BACKEND`; capacity warnings that drop contacts or
constraints, invalid state/control warnings and singular-inertia warnings also
invalidate the world. A failed world refuses further engine operations and
new snapshots and must be recreated. Reset does not certify its partially
advanced state. Its last successful clock and previously captured snapshots
remain available. The error dispatcher chains to a pre-existing MuJoCo error
handler for calls outside the backend's scopes; concurrent worlds have separate
error scopes. This contains solver failures rather than turning incomplete
constraint solves into valid-looking contact evidence.

`SimWorldOptions.solverMemoryBytes` (`haxe.Int64`) sets an explicit solver
arena/stack budget; unset retains backend sizing. The C equivalent is
`nksim_world_configure_solver_memory(world, bytes)`. Configuration requires the
owner thread and clock zero, a positive byte count fitting the platform address
space and signed 64-bit engine sizes, and a supporting backend. This allocation
is separate from model geometry and other simulation memory.

MuJoCo probes a separate data allocation with the current integration state
before committing it. A rejected budget preserves the live data, model budget
and state. A successful resize retains position, velocity and integration inputs,
recomputes derived state, and invalidates earlier live contact intervals. Captured
snapshots remain immutable. The explicit budget persists through topology
rebuilds and reset. The native 576-contact-point fixture verifies default-budget
refusal, successful execution with 64 MiB, rejected-candidate isolation, resizing
an existing moving state, and replay after reset. A larger budget fixes capacity;
it does not establish solver convergence or physical process acceptance.

For loads applied during a completed tick, enable `SimWorldOptions.contactWindows`
before stepping (C: `nksim_world_enable_contact_windows`). This opt-in measurement
currently supports MuJoCo Euler and implicit-fast integration; unsupported
backends and RK4 refuse enabling it. Existing instantaneous wrench queries retain
their behavior. Recording does not change solver parameters or physical state.

`SimFrame.contactWindowOn(body, counterpart)` and the corresponding snapshot query
retain the last tick's contact impulse in N s, angular impulse about the fixed
world origin in N m s, duration, native substep count, and peak pair load. Impulses
are accumulated from each substep's applied solver forces before the final-state
forward solve. Peak pair load is the maximum, across substeps, of the sum of
individual contact-force magnitudes for that pair; opposing loads cannot cancel
it. An impact can therefore have a nonzero impulse and peak even when the bodies
have separated and the final instantaneous contact force is zero.

`SimContactWindow.meanWrenchOn(body, aboutWorldPoint)` divides these impulses by
the interval duration and translates moment to a fixed world point; its default
reference is the world origin. This mean is distinct from an instantaneous load
and does not establish that a force remained inside a band throughout the tick.
Available zero records measured absence of applied contact. Disabled recording,
unsupported feedback, and history invalidated by an edit or reset return `null`.
Queued host edits preserve the previous completed snapshot until executed; direct
state and inertial edits invalidate history immediately. Captured intervals and
their timestamps remain immutable after later edits or owner destruction.


### Constraint Jacobian storage

`nksim_world_configure_jacobian(world, mode)` selects `NKSIM_JACOBIAN_AUTO`,
`NKSIM_JACOBIAN_DENSE` or `NKSIM_JACOBIAN_SPARSE` before the first step.
MuJoCo implements all three; unsupported backends return `NKSIM_ERROR_UNSUPPORTED`.
The choice persists across topology rebuilds and reset. It changes numerical
storage without changing contacts, friction coefficients or solver tolerances.
Haxe callers may use `SimWorldOptions.jacobian` or `configureJacobian()`.
Omitting the option preserves the backend's existing automatic selection.
