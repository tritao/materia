# RobotKit

RobotKit is the complete robotics layer for Materia. It owns robot models,
commands, control, runtime ownership, endpoint adapters, world orchestration,
and the protocol shared by `robotd` and editor clients.

RobotKit is split at dependency boundaries. Select `robotkit-core` for model
and runtime use; the convenience `robotkit` package includes the standard
adapters and autonomy but excludes optional ONNX implementations.

| Package | Owns | Additional dependencies |
| --- | --- | --- |
| `robotkit-core` | Model, profile, compiler, control/execution contracts, clocks, safety, streams and world composition | NativeKit, TrajectoryKit |
| `robotkit-sim` | Simulation, drive plants, presentation, simulated adapters/tools | SimKit, autonomy |
| `robotkit-remote` | Client, transport and wire protocol | Core |
| `robotkit-serial` | Device layout/binding and serial endpoint | Core |
| `robotkit-recording` | Recording and replay | Core, remote protocol |
| `robotkit-autonomy` | Navigation, localization, manipulation, perception and deployment interpretation | Core/adapters, VisionKit, KinematicsKit |
| `robotkit-inference` | ONNX image inference, detector implementation and perception host integration | Core/autonomy/simulation |
| `robotkit-policy` | ONNX control policies | Core |

Each package's public modules live under its own `haxe/robotkit` source root.
Pure planar/spatial values and immutable image/detection records stay in core;
interpreting them belongs to autonomy. Simulation is the only RobotKit package
that directly depends on SimKit. The model/runtime dependency closure is
exactly core, NativeKit and TrajectoryKit.

Perception hosts explicitly call `ObjectDetectorPipeline.install()` after opting
into `robotkit-inference`. Deployment records validate model digests without
loading ONNX. `SerialDeployment.openRobot(id)` owns deployment interpretation;
the serial adapter itself accepts a model/profile pair and no vision dependency.

Run `haxeon/scripts/haxeon lint --only layering --workspace materia.workspace.toml` to audit the `[layering.forbid]` package boundaries.
`robot/core/tests` builds and runs a standalone model/runtime consumer with
simulation, vision and ONNX explicitly disabled.

RobotKit receives only compiled runtime blueprints and bulk data at execution
boundaries. A standalone `RobotRuntime` can use the in-memory endpoint for
host bring-up, while `Simulation` owns the shared SimKit backend for live
multi-robot execution. The first physical boundary is a deliberately small
POSIX framed serial endpoint; its device protocol remains replaceable until a
specific controller is selected.

Build and test RobotKit independently:

```sh
cmake -S . -B build -GNinja -DCMAKE_BUILD_TYPE=Debug
cmake --build build
ctest --test-dir build --output-on-failure
```

To run the complete available RobotKit suite, including the Haxe world tests,
native tests, CAD bridge tests, the MuJoCo wall-finishing scenario, and both
world TCP modes, use:

```sh
robot/tests/run-all.sh
```

The runner builds CadKit's shared core when it is missing, adds its directory
to `LD_LIBRARY_PATH` for the CAD bridge process, initializes the vendored
MuJoCo submodule when possible, and reports a clear skip if MuJoCo is not
available.

The canonical native CMake target is `RobotKit::runtime`.

`robotd/native` enables the SimKit simulation and builds the native dependency
graph consumed by the Haxeon host. The Haxe façade and wire protocol live in the owning package source roots;
its bindings deliberately submit one command batch and retrieve one snapshot
per tick.

Multi-robot simulation is coordinated by `rk_simulation`, the set of robots
taking part in one SimKit session (`sim/sim/sim_core`, `nativekit_sim_session.h`).
The session owns the SceneKit scene's physics world, host, clock, and the
environment: props and people are session objects and actors, not robots. On
every session tick the robots' participant drains every robot's commands (all
or none), submits their targets and base drives, and publishes every robot
state from the resulting snapshot. Robot runtimes remain the command/snapshot
boundary, but they do not advance physics independently. The Haxe
`materia.robot.simulation.Simulation` façade exposes the same lifecycle while behavior
code continues to depend on robot-scoped submit/snapshot APIs.

`Simulation.inSession(session)` (`rk_simulation_create_in_session`) is the only
way to construct a `Simulation`: it joins a session the caller owns, steps,
starts, stops, and resets, and whose environment (session objects and actors)
the caller edits directly through the session API; `presentFrame` presents the
robots from the same `SimFrame` the caller reads its props and people from.
`Simulation` itself has no clock or environment calls of its own. Callers that
just want one thing to construct, step, and dispose end to end — mainly
tests, and robotd's standalone/in-memory server mode — can use
`materia.robot.simulation.SimulationHarness` instead, which owns a
`materia.robot.simulation.SimulationSpace` (scene, world, and session) and the
`Simulation` joined to it, and offers the same `step`/`start`/`stop`/`reset`
and box-object convenience the old self-owned mode had.

`Simulation` also owns robot runtime-scene operations: per-robot reset and
robot teleport. These edits are accepted while the session is stopped. Once running,
physics is authoritative and editable-scene changes must go through the
simulation owner.
Kinematic robot bases are the exception: `Simulation.driveRobotBase` moves a
base for the next tick while running or stepped externally, without stopping
the clock, resetting sensor history, or changing the reset pose, and the base
moves with the velocity implied by that motion (differenced in double
precision from its pose at the previous tick), so the IMU measures it.
`Simulation.placeRobotBase` jumps a base the same way but keeps its velocity
through the jump. `Simulation.setDifferentialDrive` (wrapped by
`DifferentialDrivePlant`) rolls a differential-drive chassis natively every
tick by the wheel velocity targets the robot applied for that tick, whoever
submitted them; a normal or emergency stop zeroes those targets in the physics
backend, so wheels, odometry, and chassis all stop on the tick the stop is
applied. The plant hands SimKit its exact double-precision twist, so the IMU
reads no scene-rounding noise far from the origin. It models wheels rolling on
a level floor: the chassis translates in the world XY plane at its height and
turns about world Z while keeping the roll and pitch it was placed with.
`Simulation.setOmniDrive` (wrapped by `HolonomicDrivePlant`) does the same for
a three-omni-wheel base, decoding the full planar twist, lateral motion
included, from the applied wheel targets. Each simulated robot publishes transport-neutral joint
encoder, IMU, and LiDAR frames with the same source clock, frame IDs, and
sequences used by the remote path.

IMU measures mounted sensor-frame angular velocity and specific force from
physics body state; its first sample after reset/teleport primes the derivative.
Frames define mount translation/orientation; IDs and mounts survive compilation,
wire transport, and recording. Sensors configure Hz, LiDAR ray count (1–64),
range, first-ray bearing, angular coverage, and deterministic seeded Gaussian
noise. LiDAR queries box geometry and excludes own links. Runtime receipt
timestamps use the actual local monotonic clock, not the simulation tick hint.
Absolute world-command deadlines are rejected until clock negotiation and
runtime enforcement are available.

Sensors of kind `camera` and `gnss_pose` are authored like any other, with a
frame and mount, but the native runtime does not sample them: a camera driver
or GNSS receiver publishes each observation through
`RobotRuntime.publishSensorFrame(...)` (or `publishCameraFrame(...)` for an
immutable `CameraImage`), and the runtime stamps the authored frame, link,
mount, and receive time. Snapshots carry the latest frame of each such sensor
next to the native ones, and robot views notice an update even without a
physics step. A robot whose authored sensors are all external keeps the native
runtime's default encoder, IMU, and LiDAR slots.

MuJoCo is opt-in and tested through the same runtime/sensor implementation:

```sh
cmake -S robot/robotd/native -B /tmp/materia-mujoco -DROBOTD_BUILD_TESTS=ON -DNKSIM_BUILD_MUJOCO=ON -DCMAKE_BUILD_TYPE=Debug
cmake --build /tmp/materia-mujoco -j 6
ctest --test-dir /tmp/materia-mujoco --output-on-failure
```

Select it with `SimulationSpace.create(SimulationSpace.MUJOCO, 0.01, 2)` (or
`new SimulationHarness(0.01, 2, SimulationSpace.MUJOCO)` in tests); the
deterministic backend remains the default.
MuJoCo self-collision excludes direct parent/child pairs and links that
already overlap in their authored rest pose, while other link pairs can make
contact. Set `blueprint.selfCollision = false` for a model whose simple box
collision approximation is too coarse; it keeps environment collision while
disabling contacts between that robot's own links.

`materia.robot.simulation.SimulatedRobot` adapts one simulation-owned runtime to the same
`Robot` interface used by `RemoteRobot`. `materia.robot.serial.SerialRobot` compiles
an authored `RobotModel` with its `RobotProfile`, opens a POSIX serial device, and owns its standalone
runtime. Both can be attached to `RobotWorld` and used through the same command
and snapshot interfaces. The serial endpoint executes RKD6 scheduled plans. It receives queue status and
actuator state from the device. `robotd --server --auth=FILE --deployment=FILE` hosts that
endpoint behind the existing remote protocol; see
[the device protocol](runtime/DEVICE_PROTOCOL.md).

Use `new SerialRobot(id, model, profile, devicePath, controllerHex, layout, maxTargetError)`.
For direct runtime ownership, pass a `SerialRuntimeEndpoint` to `RobotRuntime.create(blueprint, endpoint)`. The controller is the board's unique id
(`robotd identify` prints it) and the layout wires its channels to the model's
actuators; the error budget bounds the converted
trajectory's position error in the joint's SI units. Serial devices do not
carry bulk sensors.

The complete ownership and tick model is documented in
[`ARCHITECTURE.md`](ARCHITECTURE.md).

`RobotWorld` is a single-owner composition object. Its owner thread is checked
at the boundary; adapter callbacks only enqueue `RobotWorldEvent` values, and
the owner applies them with `pump()` while building a snapshot.
`WorldSnapshot` and `RobotSnapshot` own copied arrays and sensor frames, expose
no mutable maps, and distinguish backend/source time from the time the world
received an observation.

The ownership rule is intentionally simple:

```text
RobotWorld owns attached adapters
A SimKit session owns physics and the simulation clock
Simulation owns simulated runtimes, as a session participant
robotd owns the deployed runtime and endpoint
```

`materia.robot.worldd.WorldHost` is only a headless composition of those existing
objects. It does not introduce a second world model. `ReplayRobot`, recording,
and `WorldBehaviorRunner` use the same `Robot`/snapshot/command boundary for
offline debugging and behavior reuse.

World commands use `RobotCommand.JointTargets` to submit a heterogeneous batch
as one operation. `JointTargetMode` distinguishes position, velocity, and
effort values, so wheel pairs and steering-plus-drive setpoints share the same
transport-neutral API:

```haxe
world.submit("amr-17", JointTargets([
  JointTarget.velocity(leftWheel, leftSpeed),
  JointTarget.velocity(rightWheel, rightSpeed)
], null));
```

Adapters copy and validate a batch before submitting it. Repeated joint indices
are rejected. `RemoteRobot` sends one `JointTargets` protocol frame and
`robotd` queues one native runtime command, preserving the batch sequence.
`SimulatedRobot` submits the same target array through one runtime mailbox call;
`ReplayRobot` retains generated batches separately from the source recording.
The runtime applies configured position, velocity, and effort limits.

`robotkit.mobile` adds planar motion as a configured view over a normal `Robot`.
`MobileBase` applies `MotionLimits` and sends the selected `DriveModel`'s joint
targets as one batch. `DifferentialDrive` maps forward/yaw velocity to left and
right wheel rates; `AckermannDrive` maps them to steering position and drive
wheel rate. `Pose2`, `Twist2`, and `Footprint` are transport-neutral values.
`DifferentialOdometry` integrates wheel-position changes from `RobotSnapshot`
and resets its encoder baseline when the source clock identity changes.

Drive roles can be authored on `RobotProfile` with stable joint IDs instead of
repeating runtime array positions and wheel geometry in application factories.
The compiler resolves those roles against the model's joint ordering and stores
the resolved configuration on `RobotRuntimeBlueprint`. It rejects missing or
reused roles, incompatible joint types, and invalid dimensions before runtime
creation. Factories also check the live robot description against the compiled
joint ordering before exposing a control view.

```haxe
var profile = new RobotProfile();
profile.mobileBase = new RobotMobileConfiguration(
  RobotDriveConfiguration.Differential(leftWheelId, rightWheelId, 0.1, 0.5),
  1.5, 1.2, 0.8, 1.5, 0.8, 0.55);
var blueprint = RobotRuntimeCompiler.compile(model, profile);
var base = MobileBase.fromBlueprint(robot, blueprint);
base.command(new Twist2(0.6, 0.2), 0.02);
```

The optional duration applies acceleration limits relative to the previous
command. Joint indices follow the robot description, and the wrapped robot
continues to own status, snapshots, transport, and lifecycle.

`robotkit.localization` represents estimates separately from robot snapshots.
Each `LocalizationState` carries a pose, reference/body frame IDs, planar
covariance, quality, and both source and receive clock identities.
`WheelOdometryLocalization` derives an `odom` to `base` estimate from a
differential `MobileBase`; `SimulationTruthLocalization` projects a
simulation-owned robot pose into `map` to `base` for deterministic scenarios.
`WheelImuLocalization` keeps wheel-derived travel and blends each wheel heading
change with the IMU's integrated angular velocity. Its model factory resolves
the sensor frame and rotates readings from a tilted mount into the body frame.
It accepts recent samples on a shared source or receive clock, and can serve
as the odometry input to `PoseFusionLocalization`.
`FrameTree2` stores static parent-child transforms and exposes explicit
`target_T_source` lookup direction. `PoseFusionLocalization` combines wheel
odometry with transformed external pose observations using separate covariance
weights for planar position and heading. It reports an invalid estimate until
the odometry frame can be anchored to the requested reference frame. Its
`PoseFusionOptions` bounds observation age, absolute-pose timeout, innovation,
and per-update correction; stale absolute localization degrades quality and
grows covariance, while accepted measurements must advance per-source sequence
and timestamp. Receive-time checks require a shared local clock ID.
`GnssPoseLocalization` converts a `gnss_pose` sensor's latitude, longitude,
and ENU heading into a local map pose, accounting for the antenna mount in the
robot model. It accepts fixes within a symmetric age window on the shared
source clock or local receive clock. Feed its valid states to
`PoseFusionLocalization.fuse()` to anchor wheel odometry to the map frame.
`FrameTree2.fromRobotModel(model, bodyLinkId)` builds planar transforms for
authored frames attached to that body link. It ignores mount height and rejects
roll or pitch. `RobotFrameTree2.fromSnapshot(model, blueprint, snapshot,
bodyLinkId)` resolves the current link and frame poses from stable model IDs and
joint positions. It leaves out nonplanar poses that `FrameTree2` cannot
represent.

`PointCloudObstaclePerception` clusters XYZ sensor returns into circular
obstacles after range and height filtering. `DepthCameraObstaclePerception`
unprojects `depth32f` images through pinhole calibration and the authored 3D
camera mount before clustering. Both publish detections in their source or body
frame; wrap them with `FrameAwarePerception` to use the current robot frame tree
and localization estimate for map-frame obstacles.
Camera images travel over robotd as `CameraFrame` messages with pixel bytes in
a separate attachment. `RemoteRobot` publishes the received image as a normal
sensor frame, preserving sensor identity, mount, and source clock provenance.
`FiducialPerception` maps configured marker IDs to pallet and docking targets.
It accepts five-value detector records or typed observations from an injected
image detector. A detector can supply a `Pose3`; the authored camera mount is
then composed in 3D before the target is projected into the body frame.

`materia.robot.navigation.Navigation` follows a framed `Path` using the latest
localization state and an application-supplied update duration. `Trajectory`
stores time-parameterized pose/twist samples, and `NavigationGoal` defines final
position and heading tolerances. The controller commands `MobileBase`; runtime
limits and native safety checks remain active underneath it.

`Path.project` returns monotonic arc-length progress, signed cross-track error,
and the active segment tangent. `Navigation` adapts lookahead to commanded
speed, limits speed by curvature and lateral acceleration, and slows according
to the remaining braking distance. Path waypoint yaw describes the robot body
heading; when it faces opposite the segment tangent, the follower drives that
segment in reverse.

`Trajectory.fromPath` converts a geometric path into timed pose and body-velocity
samples. It applies the mobile base's linear and angular speed and acceleration
limits, a lateral acceleration limit, and the drive model's steering curvature
limit. `Navigation.followTrajectory` tracks those samples with pose feedback;
`follow` remains available for online geometric path following.

```haxe
navigation.follow(new Path([startPose, stagingPose, goalPose], "odom"));
navigation.updateObservation(robot.snapshot(), 0.02);
```

`materia.robot.navigation.MotionGuard` filters those commands using a
`PerceptionSnapshot`, localization frames, and the mobile base footprint. It
passes clear-path commands, scales linear and angular speed as an obstacle
enters the stopping envelope, and requests a zero twist inside the configured
margin. Feed it body-frame obstacles or use `FrameAwarePerception` to project
sensor observations into the localization frame. This is software collision
avoidance; the native runtime and hardware safety functions remain responsible
for hard stops.

```haxe
var guard = new MotionGuard(navigation, base.footprint);
guard.update(perception.observe(robot.streams().latestFrames()), 0.02);
```

`materia.robot.material.Forks` maps configured lift, tilt, and spread joint names to
atomic position batches. `ForkState` reads their positions, velocities, efforts,
and source/receive clocks. `Payload`, `LoadState`, and `LoadLimits` represent
load knowledge and a configured mass, load-moment, and lift-height envelope;
runtime joint limits remain authoritative.

`materia.cadbridge.MachineAssemblyMassBridge` brings a MachineKit assembly into these
checks. `applyToLink(assembly, link, ?state)` sets RobotKit link mass, centre of
mass, and centroidal inertia in SI units. `payloadViolation(assembly, limits,
liftHeightMeters, lengthMeters, widthMeters, heightMeters, ?state)` uses the
assembly's +X centre coordinate as the forward load arm and returns RobotKit's
load-limit violation, if any. Author the assembly origin at the payload base
for that check. Both calls reject BOM extras without modelled mass; link
conversion also rejects declared members without inertia and names them.

Fork axes can use model-owned joint limits and IDs. Compile the model once and
construct both views from its blueprint:

```haxe
profile.forkMechanism = new RobotForkConfiguration(liftJointId,
  1000.0, 600.0, 1.8, tiltJointId, spreadJointId);
var blueprint = RobotRuntimeCompiler.compile(model, profile);
var base = MobileBase.fromBlueprint(robot, blueprint);
var forks = Forks.fromBlueprint(robot, blueprint);
```

`robotkit.perception` provides timestamped `Detection`, `Obstacle`, `Pallet`,
and `DockingTarget` values. `LidarObstaclePerception.fromSensor()` uses the
compiled sensor's range and angular coverage to turn finite LiDAR returns into
planar obstacle observations in the sensor frame. `fromBlueprint()` selects the
compiled sensor by its stable authored ID, independent of sensor array order.
`FrameAwarePerception` wraps
a perception source and transforms detections, pallets, obstacles, and docking
approach poses through `FrameTree2` and the latest valid localization estimate
into one reference frame. Sensor-to-body transforms must be present in that
planar frame tree; use `FrameTree2.fromRobotModel()` for authored body-mounted
frames, or call the instance's `observeRobotSnapshot(snapshot, model, blueprint,
bodyLinkId)` to update localization and model kinematics together before
transforming the sensor observations. With `observe(sensorFrames)`, update
localization from the matching robot observation first. Disconnected frames and
invalid localization are rejected.
`MotionGuard` accepts obstacles in either the localization body frame or
reference frame. It projects reference-frame detections into the current body
pose, checks their circles against the footprint corridor, and uses
`StoppingEnvelope` plus configured margin to choose clear, approaching, or
blocked command behavior.
`OccupancyGrid2` stores free, occupied, and unknown cells in a framed planar
grid. `Costmap2` conservatively blocks unknown cells by default, inflates map
and dynamic obstacle cells by a circular robot radius, and adds a soft cost
around the inflated region. Cells where a robot centred on them would overlap an
obstacle are lethal; the inflated boundary also blocks up to half a cell
diagonal beyond them, so a route through cell centres stays clear. `AStarPlanner`
implements deterministic 8-connected A* with diagonal corner-cutting disabled
and returns a framed `Path` that can be passed directly to `Navigation.follow()`.
A robot that has strayed into that blocked margin (where it touches nothing)
gets a route that escapes it through non-lethal cells rather than no route.

```haxe
var costmap = new Costmap2(occupancy, base.footprint.radius);
var planner = new AStarPlanner(costmap);
var navigator = new Navigator(navigation, planner, costmap);
navigator.navigateTo(new NavigationGoal(goal, occupancy.frameId));
navigator.update(perception, 0.02);
```

Update localization before each navigator update. The navigator copies dynamic
obstacles from each perception snapshot into the costmap, replans when any
sample of the remaining path becomes blocked, and stops if no route exists. It
retries a blocked goal periodically so it can resume when the map clears. Poses
and perception obstacles must use the grid frame. Call `costmap.refresh()` after
editing the underlying occupancy grid. `Navigation.follow(path)` remains
available for direct path tracking.
`robotkit.safety` exposes operator-facing phase, active restrictions, speed
limit, and stopping envelope values; the native runtime continues to enforce
hard safety. `LoadSafetyPolicy.refresh()` reduces `MobileBase` speed and
acceleration limits from observed payload mass and fork height, reports an
expanded robot-and-load footprint, and blocks new base commands when fork or
payload state exceeds its configured envelope. Unknown load state applies
conservative limits until the application confirms the forks are empty or
carrying a load. `robotkit.power` defines `BatteryState` and a `Power` view for
charge, voltage, current, temperature, energy, and clock provenance.

`robotkit.skill` composes these explicit views into task-sized operations. Each
`Skill` has `start`, `update`, `cancel`, `status`, and `result` methods. `GoTo`
plans and replans to a framed goal through `Navigator`; provide a snapshot
processor that updates localization and returns obstacles in the costmap frame.
`FollowPath` tracks a supplied path and its speed limits without planning.
`Dock`, `PickPallet`, and `PlacePallet` also plan their approach goals through
`Navigator` and update perception on each robot snapshot. `PickPallet` and
`PlacePallet` combine that navigation with fork commands and load confirmation;
`Charge` uses the same planned docking path before waiting for a battery
threshold. Skills run at the application's update frequency and use the same
`Robot` boundary, so the same scenario can run with `SimulatedRobot`,
`RemoteRobot`, or `ReplayRobot`.
`SkillRunner` owns one active skill at a time, forwards snapshots and elapsed
time, cancels the active skill, and retains its terminal status and result.
Starting another skill while one is running is rejected; mission sequencing
and retry policy stay with the application.

```haxe
var goTo = new GoTo(navigator, goal, function(snapshot) {
  return framedPerception.observeRobotSnapshot(snapshot, model, blueprint, bodyLinkId);
});
runner.start(goTo);
// Call runner.update(robot.snapshot(), dt) until runner.status() is terminal.
```

```haxe
var base = new MobileBase(robot,
  new DifferentialDrive(leftWheelJoint, rightWheelJoint, wheelRadius, trackWidth),
  motionLimits);
var localization = new WheelOdometryLocalization(base);
var navigation = new Navigation(base, localization);
var navigator = new Navigator(navigation, planner, costmap);
var forks = new Forks(robot, forkConfig);
var observePerception = function(snapshot) {
  return framedPerception.observeRobotSnapshot(snapshot, model, blueprint, bodyLinkId);
};

var pick = new PickPallet(navigator, observePerception, forks, pallet, payload,
  approachPose, 0.5);
var runner = new SkillRunner();
runner.start(pick);
// Call runner.update(robot.snapshot(), dt) until runner.status() is terminal.
```

### Persistent recordings

`McapRobotRecording` can preserve an in-memory `RobotRecording` while enqueueing
version-7 MessagePack payloads to a byte-bounded native writer thread. Pass
`retainInMemory = false` for file-only capture. Call `close()` to
drain the queue and write the MCAP footer. Queue overflow, I/O failure, and a
writer destroyed without a clean finish are explicit failures; `status()`
exposes accepted, written, queued-event, queued-byte, and dropped counts.
Terminal status is persisted beside the recording and can be inspected after
restart with `McapRecordingReader.status(path)`. Files are currently
LZ4-compressed by default, with an uncompressed option.

`RecordingRobot` decorates any `Robot` with a `RobotRecordingSink`. It records
each returned observation and each accepted command while
delegating status, transport, and lifecycle to the wrapped adapter. Both the
in-memory and MCAP writers implement the sink, so a control client can record a
simulation or remote robot without changing its skill code. Logging failures
are reported through `recordingError` without changing the wrapped robot's
command or observation results.

Every message carries a recording-wide 64-bit ordinal. It is the sole replay
ordering key: robot and sensor source timestamps retain their clock-domain IDs
and are never compared across domains. MessagePack preserves their full-width
integers. Payload schemas cover joint targets, execution plans and lifecycle
commands, robot snapshots, individual sensor frames, faults, world snapshots,
world lifecycle events and process events. Readers accept version 9 only.
Recorded commands are history only; loading a file never forwards them to a
live adapter.

Recording timestamps are captured separately from event ordinals and stored in
MCAP log time; MCAP publish time stores the full-width ordinal for replay ordering. The reader validates
the exact channel schema, channel/event type agreement, envelope ordinal and
timestamp, and payload contract. `McapRecordingReader.next()` is an incremental
cursor; the convenience `load()` method is the explicitly retaining variant.

```haxe
var writer = new McapRobotRecording("session.mcap", 16 * 1024 * 1024, false);
writer.recordSnapshot(robot.snapshot());
writer.close();

var recording = McapRecordingReader.load("session.mcap");
var replay = new ReplayRobot("offline", recording);
while (replay.advance()) { /* deterministic single-step playback */ }
```

The native dependency is pinned to MCAP C++ 2.1.3. To independently inspect a
fixture with the official Python MCAP implementation, retain the test file with
`ROBOTKIT_KEEP_MCAP=1` and open it using `mcap.reader.make_reader`; CI/native
tests also reject truncated files and unknown schemas. Run
`robot/tests/mcap-independent.sh` for the automated official-Python-reader
cross-check.

`robot/tests/world-tcp.sh` exercises the same `HoldJointBehavior` against a
local `SimulatedRobot` and a TCP-connected `RemoteRobot` hosted by `robotd`.
The integration entry without arguments starts this managed fixture too, so
`haxeon workspace test --only robotkit-integration` starts and cleans up its
own server. This network test always runs rather than reusing a cached pass.
Explicit client arguments such as `--port=17942` use an already running peer.
An atomic position/velocity/effort batch is checked before three successive
behavior targets test command counts, unchanged-snapshot suppression, settled
joint positions, and encoder/IMU/LiDAR identities, mounts, and values. The
fixture uses the deterministic simulation backend; independent clocks and
sample sequences are deliberately not compared for equality. Run with
`ROBOTKIT_TEST_SESSIONS=1` to check controller leases, observers, and reconnects,
or `ROBOTKIT_TEST_LEASE_TIMEOUT=1` to verify heartbeat renewal and emergency
stop after a silent controller leaves its TCP socket open.

Behavior hosting builds on that same boundary. `RobotBehaviorRunner` receives a
`RobotSnapshot`, gives a behavior a read-only `RobotContext`, and publishes the
latest expiring intent through `IntentBuffer`. `robotd` turns supported intents
into bulk runtime commands; behaviors never access native handles or MuJoCo
state directly. The initial `robotd --behavior=oscillate` behavior is an
integration probe for this path, not a permanent controller API.

Process work, finishing, welding and earthwork live in [ProcessKit](../process/README.md).
Its skills use RobotKit's generic skill and tool interfaces; RobotKit does not
import process planning or simulated weld behavior.

## Control snapshots and sensor streams

`robot.snapshot()` is the coherent control observation: joint state, runtime,
safety, execution progress, and `streamSequences`. It retains only small numeric
sensor frames; camera, depth, point cloud, LiDAR, and inference payloads belong to
`robot.streams()`. The removed `Robot.sensors()` API has no compatibility alias.

```haxe
var subscription = robot.streams().subscribe("sensor/front-lidar", function(sample) {
  if (sample.frame != null) perception.observe([sample.frame]);
});
var latest = robot.streams().latestFrames();
subscription.cancel();
```

Subscriptions replay the latest retained sample by default and then deliver new
sequence numbers within each source clock. Samples preserve source and receipt
timestamps and clock identities. `"*"` subscribes to all streams; inference samples
use `"inference/" + pipelineId` and expose `sample.detection`. Cancel subscriptions
when their owner closes. Recording stores streams separately from control
snapshots (schema 9), and replay retains stream data without adding control ticks.
Remote adapters authenticate a second TCP connection for bulk streams; see
[robotd authorization](robotd/README.md).
