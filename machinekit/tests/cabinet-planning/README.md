# Cabinet planning geometry and reach

This fixture uses the cabinet's authored collision solids through
`AssemblySimulationBridge.collisionPieces` and `CadKinematicCell`. Gauge checks
use those solids directly; the full robot path fixture prepares CAD geometry
once and runs without a physics engine. A gauge must pass the actual
controller/support/backplate bores; an offset gauge must hit material. Moving
the controller preserves the prepared supports and the planning clock.

`CabinetPlanningRobot` uses the actual Reach850 arm, its source joint limits
and the fitted screwdriver's mount-to-TCP transform. Both controller socket
frames pass full-frame IK and independent FK checks. Unreachable and invalid
targets must preserve the last accepted arm coordinates.

`ToolSetPlanningTests` also checks the actual nested mounts and typed services of
`CabinetToolSet`'s changer-mounted gripper and driver. Both reach their controller
targets with independent CAD FK. The shared changer runtime/lock transaction
selects the actual driver configuration. These checks use a definition-only
scene for IK; runtime tool mass evaluation uses the CAD components. They do not
qualify dock trajectories or body ownership transfers.

The normal fixture also checks actual full-robot reference clearance, pickup
approaches and carried-screw air paths for both controller screws through the
existing conservative `CollisionPlannerSpace` joint-edge certifier. Screw
geometry changes from a fixture to a carried payload and back to observed
stationary geometry between the two operations. New obstacles invalidate
clearance even after pickup; nonfinite/out-of-limit coordinates are refused.
Shared `JointScrewdrivingMotion` plays each certified joint curve in the actual
full CAD state. Held screws follow carrier FK; the first seated screw stays
fixed during second-screw travel. Each endpoint passes independent full-cell
socket FK. New scene observations invalidate outstanding playback before the
next sample, preserving accepted coordinates and clock. The reference air
clock uses 1 rad/s joint speeds and no acceleration model; it excludes the
physical/process/tool-change durations.
These checks run in about 30 seconds, including CAD generation, with no physics
engine or per-attempt artifacts.

The post-pickup poses and completed first-screw pose are declared planning
boundaries in this fixture. They do not count as vacuum, physical pickup,
thread-engagement or tightening evidence. This geometry fixture omits contact
pickup/retract and process execution; the separate controller fixture below
connects those owners. The continuous gates below cover tool exchange; the existing contact-placement
campaign remains the seating physics gate. The certificate applies to joint interpolation, not to
a different Cartesian trajectory played between the same endpoints.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-planning --no-test-cache`.

The separate `cabinet-controller-sequence` gate runs the shared screwdriver
runner continuously for both screws. It retains actual CAD driver mass,
inertia, joints and collision solids, plus both screws, presenters and work
surfaces in one local native scene. The full arm remains kinematic, with
certified air joint paths and smooth timing bounded at 1 rad/s and 0.5 rad/s².
Contact approaches use actual arm IK and the local tool/screw physics; they
are outside the air-edge certificate. Thread start is the existing qualified
geometric lead-in, without modeled thread teeth. Tightening and withdrawal
freeze native physics and use the planning/process clock. Returning to contact
maps only the local feed/spindle back to rest, rather than simulating their
release/braking. All screw identities and member attachments persist.

The normal gate now uses the changer-mounted driver, with flange/TCP and local
driver root taken from the source declarations. The nominal fixture checks both CAD seats against the actual retained native
bodies. A physically absent second screw must fail the shared runner's presence
gate while preserving the first completed attachment. This still starts with
a seated controller and fitted driver; placement and tool exchange are not
covered by this combined fixture.
Nominal plus fault runs take about 40 seconds including CAD generation. The
separate shared process/stop fixtures cover additional torque/angle/lead-in
faults and motion failures in under one second.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-controller-sequence --no-test-cache`.

The separate `cabinet-tool-exchange` gate runs the actual CAD gripper, changer
and driver through both open-front reference docks on certified full-arm joint
curves, with 1 rad/s and 0.5 rad/s² limits. Pose-preserving transfers use actual
mating connectors and the shared changer transaction. One attachment owner and
clock track the arm, outgoing parked gripper and picked driver. The driver
adapter must leave through the collar opening before lifting; it cannot pass
through the bore. The seated controller stays fixed. Mis-seating beyond 0.5 mm
or 0.02 rad and a newly observed fixture refuse motion before time advances.
The fixture takes about 64 seconds including CAD preparation; the nominal
modeled motion takes 19.48 seconds. It starts from a declared seated boundary,
with the jaws held open. It does not repeat placement physics, qualify dock
retention or execute the two-screw continuation; the combined gates below
cover that continuation.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-tool-exchange --no-test-cache`.

`cabinet-continuous` reuses that exchange's actual planner, accepted arm state,
attachment graph and clock through presenter approach and both screws. Native
contact activates at the picked driver's measured root pose; its captured
flange/TCP calibration also drives subsequent IK. Both canonical and native
attachments must agree at the CAD seats. The parked gripper and seated module
must remain in place. Preflight-selected joint endpoints are played directly,
preventing a second IK solve from selecting a different, obstructed branch.
Successful collision proofs can be reused for exact endpoints and the same
scene revision; the existing new-obstacle case verifies invalidation. Nominal
execution takes about 72 s including CAD preparation (67.33 planning seconds),
so runtime reduction remains open. The separate `cabinet-continuous-fault` gate
omits the actual second screw and checks that failure preserves the first
accepted attachment in both owners. Both start from a declared seated boundary;
they retain the separate placement contact campaign and use process-model
tightening, without helical/clamp/braking qualification.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-continuous --no-test-cache`
and the corresponding `--only cabinet-continuous-fault` gate.

The `cabinet-backplate-layout` gate extends source-CAD checks to all six modules,
twelve actual threaded connections and twelve reachable presenter frames.
Grasp aperture comes from the authored housing solids above the mounting flange,
with jaw travel inside the actual gripped-switch window. The three drive modules
use the other closing direction; the 16 mm terminal housing requires the smaller
20 mm nominal gripper configuration. The shared changer transaction and typed
air service select that actual configuration. Unknown/duplicate modules, repeated
screw indices and the unsupported large-gripper/terminal pairing refuse.

`cabinet-backplate-scene` constructs the corresponding full prepared CAD scene.
Five modules remain independent roots on actual tray seat datums; only the
controller starts seated. All twelve screws have distinct actual jobs, presenters,
threaded supports and clamped-module references. The scene encodes with explicit
process-model engagement. Supports start fitted as reference-cell inputs. These
gates do not yet execute the five placements, extra tool transfer or twelve screw
operations, and do not certify their swept paths.

Run the corresponding workspace gates with `--only cabinet-backplate-layout`
and `--only cabinet-backplate-scene`.

`cabinet-harness-plans` checks all eight authored CAD route envelopes and socket
access, both incrementally and with the entire harness set installed. It also
checks unique physical sockets, cavity/cover bounds and missing/wrong/displaced/
obstructed input refusals (1.79 s). The 1 mm clearance and 6 mm operator plug
access are declared reference assumptions, not qualified plug/tool dimensions.

`cabinet-harness-execution` is an isolated stage-seven fixture (24.65 s): modules
are declared seated and the existing clocked tightening model prepares the
preceding twelve screw attachments. It does not qualify pickup/entry or module
assembly. The harness stage consumes explicit kit identities, retains each
installed route on the backplate and advances the existing clock. A missing or
wrong third kit leaves the first two connections intact and blocks inspection.
Disconnect/reconnect invalidates dependent acceptance, and additional process
geometry invalidates robot-path certificates. The route-envelope installation
is an operator process transition, not a rigid robot carrying path or flexible
cable simulation. The development `--backplate-run` now calls this same stage
after actual module fastening; the extended continuous run remains unqualified.

`cabinet-closure-design` discovers every one of the twenty product fasteners
from the actual CAD, with exactly one intended support and 9 mm engagement
(1.60 s). It checks the 118 mm cover bosses keep a full through bore but declare
only their top 10 mm threaded. These remain reference joint assumptions.

`cabinet-closure-scene` checks the prepared whole-cabinet source: 57 product
occurrences, twenty separate presented screw packets, independent cover/module/
harness kits, retained plate support/controller subtree, initial arm CAD
clearance, scene serialization and all eight closure approaches with separate
source FK (22.48 s). This source is not a completed or continuously executed
cabinet. Phase selection and the closure execution adapters remain open.

`cabinet-lifter` checks the fourth actual changer tool, its four cup datums,
typed vacuum/control path and derived pressure feedback, certified dock transfer
and actual full-arm approach with all eight installed harness envelopes (55.33 s). The spreader uses a central standoff to
clear the forearm. Effective seal areas, moment/payload ratings and retention
physics are not qualified; populated-plate capture/transfer remains open.
