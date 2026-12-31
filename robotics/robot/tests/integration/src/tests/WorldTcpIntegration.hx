package tests;

import RobotKitRuntime;
import haxeon.platform.app.Runtime;
import materia.facility.Facility;
import materia.facility.FacilityRouter;
import materia.facility.FloorPath;
import materia.facility.Lane;
import materia.facility.Station;
import materia.facility.Zone;
import materia.automation.fleet.Dispatcher;
import materia.automation.navigation.FacilityNavigation;
import materia.automation.fleet.Fleet;
import materia.automation.fleet.FleetAssignment;
import materia.automation.mission.Mission;
import materia.automation.mission.MissionExecutionStatus;
import materia.automation.mission.MissionExecutor;
import materia.automation.task.Task;
import materia.automation.task.TaskKind;
import materia.automation.task.Transport;
import materia.motion.trajectory.Trajectory;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.autonomy.skill.FollowPath;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.behavior.HoldJointBehavior;
import materia.robot.behavior.WorldBehaviorRunner;
import materia.robot.core.RobotStatus;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.material.Payload;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.ReplayRobot;
import materia.robot.remote.RemoteRobot;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.robot.world.RobotWorld;
import materia.spatial.Pose2;
import std.Int64;

/** End-to-end assertion of the world adapter against a real robotd TCP peer. */
class WorldTcpIntegration {
  static inline final LOGICAL_ID = "warehouse/forklift-17";

  /** Checks a fresh robotd process against a serial device that stayed powered. */
  public static function runRestartCheck(host:String, port:Int):Void {
    final runtime = Runtime.start();
    final world = RobotWorld();
    final remote = RemoteRobot(LOGICAL_ID, IntegrationCredentials.controller());
    world.attach(remote);
    var failure:Null<Exception> = null;
    try {
      remote.connect(host, port, runtime.events);
      waitUntil(runtime,
        () -> remote.status() == RobotStatus.Ready,
        "restarted robotd did not become ready");
      waitUntil(runtime, () -> {
        final state = remote.snapshot();
        return state.positions.length == 3 && state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP;
      }, "new host process did not latch the persistent device in emergency-stop");
      world.resetSafety(LOGICAL_ID);
      waitUntil(runtime,
        () -> remote.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "restarted serial session did not accept an explicit safety reset");
      remote.submit(materia.robot.core.RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, 0.5)],
        null));
      waitUntil(runtime, () -> {
        final state = remote.snapshot();
        return state.positions.length == 3 && state.positions.get(0) == 0.5;
      }, "restarted host sequence did not reach the still-powered device");
      println("robotd restart negotiated a new safe serial session and reset command sequence");
    } catch (error:Exception) failure = error;
    world.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  public static function run(host:String, port:Int, cameraFixture:Bool = false):Void {
    final runtime = Runtime.start();
    final world = RobotWorld();
    final remote = RemoteRobot(LOGICAL_ID, IntegrationCredentials.controller());
    if (cameraFixture) remote.enableCamera();
    world.attach(remote);
    final simulationHarness = materia.robot.simulation.SimulationHarness();
    final simulation = simulationHarness.simulation;
    var failure:Null<Exception> = null;
    try {
      final profile = materia.robot.profile.RobotProfile();
      final model = materia.robot.model.RobotModel("demo-forklift");
      final base = model.addLink(materia.robot.model.Link("base"));
      final leftWheel = model.addLink(materia.robot.model.Link("left wheel", "link/left-wheel"));
      final rightWheel = model.addLink(materia.robot.model.Link("right wheel", "link/right-wheel"));
      final carriage = model.addLink(materia.robot.model.Link("fork carriage", "link/carriage"));
      final leftWheelJoint = model.addJoint(materia.robot.model.Joint("left wheel joint",
        materia.robot.model.JointType.Continuous,
        base,
        leftWheel,
        "joint/left-wheel"));
      leftWheelJoint.axis = [0.0, 1.0, 0.0];
      leftWheelJoint.limits.lower = -100.0;
      leftWheelJoint.limits.upper = 100.0;
      leftWheelJoint.limits.effort = 100.0;
      final rightWheelJoint = model.addJoint(materia.robot.model.Joint("right wheel joint",
        materia.robot.model.JointType.Continuous,
        base,
        rightWheel,
        "joint/right-wheel"));
      rightWheelJoint.axis = [0.0, 1.0, 0.0];
      rightWheelJoint.limits.lower = -100.0;
      rightWheelJoint.limits.upper = 100.0;
      rightWheelJoint.limits.effort = 100.0;
      final liftJoint = model.addJoint(materia.robot.model.Joint("mast lift",
        materia.robot.model.JointType.Prismatic,
        base,
        carriage,
        "joint/lift"));
      liftJoint.limits.lower = 0.0;
      liftJoint.limits.upper = 1.0;
      liftJoint.limits.velocity = 2.0;
      liftJoint.limits.effort = 100.0;
      profile.mobileBase =
        materia.robot
        .profile.RobotMobileConfiguration(materia.robot.profile.RobotDriveConfiguration.Differential("joint/left-wheel",
        "joint/right-wheel", 0.1, 0.5),
        0.5,
        1.0,
        1.0,
        1.0);
      profile.forkMechanism = materia.robot.profile.RobotForkConfiguration("joint/lift", 1000.0, 600.0, 1.0);
      final mount = model.addFrame(materia.robot.model.Frame("sensor mount", base, "demo/sensor-mount"));
      mount.position = [0.2, 0.0, 0.0];
      for (kind in ["joint_encoder", "imu", "lidar"]) {
        final sensor = model.addSensor(materia.robot.model.Sensor(kind, kind, 0, 'demo/$kind'));
        sensor.frame = mount;
      }
      if (cameraFixture) {
        final camera = model.addSensor(materia.robot.model.Sensor("camera", "camera", 0, "demo/camera"));
        camera.frame = mount;
      }
      final localRuntime = simulation.addRobot(materia.robot.runtime.RobotRuntimeCompiler.compile(model, profile));
      final local = materia.robot.simulation.SimulatedRobot("local",
        localRuntime,
        model.name,
        [for (link in model.links) link.name],
        [for (joint in model.joints) joint.name]);
      if (cameraFixture) {
        final pixels = std.bytes.Bytes.alloc(6);
        for (index in 0...6) pixels.set(index, index + 1);
        localRuntime.publishCameraFrame("demo/camera",
          materia.robot.streams.CameraImage(2, 1, "rgb8", pixels),
          Int64.ofInt(1),
          Int64.ofInt(1),
          "camera.fixture");
      }
      world.attach(local);
      simulationHarness.step(Int64.ofInt(1));
      simulationHarness.step(Int64.ofInt(2));
      remote.connect(host, port, runtime.events);
      waitUntil(runtime, () -> remote.status() == RobotStatus.Ready, "RemoteRobot did not become ready");
      final families = remote.streamCapabilities();
      if (!families.contains("essential") || !families.contains("sensor")
        || !families.contains("camera")) {
        throw "robotd Welcome did not report stream capabilities";
      }
      if (remote.id() != LOGICAL_ID) throw "world changed the logical robot ID";
      final protocolId = remote.protocolRobotId();
      if (protocolId == null || Int64.compare(protocolId,
        Int64.ofInt(42)) != 0) {
        throw 'expected protocol robot ID 42, got ${protocolId}';
      }
      waitUntil(runtime, () -> {
        final capabilities = remote.capabilities();
        return capabilities.jointCount == 3 && capabilities.accepts(materia.robot.core.JointTargetMode.Position)
          && capabilities.accepts(materia.robot.core.JointTargetMode.Velocity)
          && capabilities.accepts(materia.robot.core.JointTargetMode.Effort);
      }, "robotd did not advertise all joint target modes");

      waitUntil(runtime, () -> {
        final state = world.snapshot().robot(LOGICAL_ID);
        return state != null && state.positions.length > 0;
      }, "remote robot did not publish its initial state");
      if (!remote.capabilities().execution.plans) throw "robotd did not advertise its native plan queue";
      final initial = remote.snapshot().positions.toArray();
      final target = initial.copy();
      target[0] += 0.1;
      final generated = Trajectory.generateStateToState({
        position: initial,
        velocity: [0.0, 0.0, 0.0],
        acceleration: [0.0, 0.0, 0.0]
      },
        target,
        {velocity: [0.5, 0.5, 0.5], acceleration: [0.5, 0.5, 0.5], jerk: [1.0, 1.0, 1.0]});
      final planSegments:Array<TrajectorySegment> =
        [for (segment in generated.segments()) TrajectorySegment(segment.timeFromStartNs,
        segment.durationNs,
        segment.coefficients)];
      generated.dispose();
      remote.submit(materia.robot.core.RobotCommand.ExecutionPlan(ExecutionPlanSubmission(Int64.ofInt(1001),
        Int64.ofInt(1),
        Int64.ofInt(0), 0, {
          position: initial,
          velocity: [0.0, 0.0, 0.0],
          acceleration: [0.0, 0.0, 0.0]
        }, planSegments)));
      waitUntil(runtime,
        () -> Int64.compare(remote.snapshot().activePlanId, Int64.ofInt(1001)) == 0,
        'remote Ruckig plan was not accepted: fault=${remote.fault()} state=${remote.snapshot().sessionState} id=${remote.snapshot().activePlanId} depth=${remote.snapshot().trajectoryQueueDepth} q=${remote.snapshot().positions.get(0)} safety=${remote.snapshot().safety} code=${remote.snapshot().faultCode} seq=${remote.snapshot().sourceSequence} status=${remote.status()}');
      remote.submit(materia.robot.core.RobotCommand.Hold);
      waitUntil(runtime,
        () -> remote.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD,
        'remote HOLD did not pause the native plan: state=${remote.snapshot().sessionState} q=${remote.snapshot().positions.get(0)} fault=${remote.fault()}');
      remote.submit(materia.robot.core.RobotCommand.Resume);
      waitUntil(runtime,
        () -> Math.abs(remote.snapshot().positions.get(0) - target[0]) < 1e-4
        && !remote.snapshot().trajectoryActive,
        "remote Ruckig plan did not resume and complete");
      remote.stop(materia.robot.core.StopMode.Emergency);
      waitUntil(runtime,
        () -> remote.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
        "simulated robot did not latch an explicit remote emergency stop");
      world.resetSafety(LOGICAL_ID);
      waitUntil(runtime,
        () -> remote.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "explicit safety reset did not release the new serial session");
      var deadlineRejected = false;
      try remote.submit(materia.robot.core.RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, 0.9)],
        Int64.ofInt(123))) catch (_:Exception) deadlineRejected = true;
      if (!deadlineRejected) throw "remote adapter forwarded an unmapped absolute deadline";
      final behavior = WorldBehaviorRunner(HoldJointBehavior(0, 0.5));
      if (behavior.update(remote) != 1) throw "transport-neutral behavior did not submit a remote command";
      waitUntil(runtime, () -> {
        final state = world.snapshot().robot(LOGICAL_ID);
        return state != null && state.id == LOGICAL_ID && state.positions.length > 0 && state.positions.get(0) == 0.5;
      }, "translated world command did not update robotd state");

      final state = world.snapshot().robot(LOGICAL_ID);
      final position = state?.positions?.get(0) ?? 0.0;
      waitUntil(runtime,
        () -> remote.streams().latestFrames().length == (cameraFixture ? 4 : 3),
        "bulk sensor connection did not publish all frames");
      if (state == null
        || state.sensors.length != 2) {
        throw "robotd did not transport simulated encoder, IMU, and LiDAR frames";
      }
      for (sensor in remote.streams().latestFrames()) {
        if (sensor.sensorId != 'demo/${sensor.kind}' || sensor.frameId != "demo/sensor-mount" || sensor.linkId != "base"
          || sensor.mountPosition.get(0) != 0.2) {
          throw "transport lost configured sensor identity or mount";
        }
        if (sensor.kind == "imu" && (sensor.values.length != 6
          || Math.abs(sensor.values.get(5) - 9.81) > 1e-9)) {
          throw "transport changed the stationary IMU specific force";
        }
        if (sensor.kind == "lidar") {
          for (range in sensor.values.toArray()) {
            if (range
              != 10.0) {
              throw "single-robot LiDAR must exclude self geometry";
            }
          }
        }
        if (sensor.kind == "camera" && (sensor.image == null || sensor.image.width != 2
          || sensor.image.bytes().get(5) != 6)) {
          throw "robotd did not transport the camera fixture pixels";
        }
        if (Int64.compare(sensor.receivedTimestampNs,
          sensor.sourceTimestampNs) == 0) {
          throw "sensor receipt reused simulation source time";
        }
      }
      // Same behavior instance, fresh runner per adapter. Compare settled values,
      // not sequence numbers or timestamps from independently ticking clocks.
      var tick = 3;
      final recordingPath = '/tmp/robotkit-world-tcp-${std.process.Environment.id()}.mcap';
      final recording = McapRobotRecording(recordingPath, 1024 * 1024);
      final recordedTargets:Array<Float> = [];
      for (goal in [-0.4, 0.75, 0.0]) {
        final shared = HoldJointBehavior(0, goal);
        final localRunner = WorldBehaviorRunner(shared);
        final remoteRunner = WorldBehaviorRunner(shared);
        if (localRunner.update(local) != 1
          || remoteRunner.update(remote) != 1) {
          throw "shared behavior did not emit one command on each adapter";
        }
        recording.recordCommand(materia.robot
          .core.RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, goal)],
          null),
          LOGICAL_ID);
        if (localRunner.update(local) != 0
          || remoteRunner.update(remote) != 0) {
          throw "runner emitted duplicate commands for an unchanged snapshot";
        }
        simulationHarness.step(Int64.ofInt(tick++));
        simulationHarness.step(Int64.ofInt(tick++));
        waitUntil(runtime, () -> {
          final value = remote.snapshot();
          if (value.positions.length != 3 || value.positions.get(0) != goal) return false;
          for (sensor in value.sensors.toArray()) {
            if (sensor.kind == "joint_encoder"
              && sensor.values.get(0) == goal) {
              return true;
            }
          }
          return false;
        }, "shared behavior failed to converge remotely");
        final expected = local.snapshot();
        final actual = remote.snapshot();
        recording.recordSnapshot(actual);
        recordedTargets.push(goal);
        if (expected.positions.get(0) != goal || actual.positions.get(0) != expected.positions.get(0)
          || expected.faultCode != 0 || actual.faultCode != 0) {
          throw "local and remote behavior outcomes differ";
        }
        if (actual.sensors.length != expected.sensors.length) throw "sensor counts differ";
        for (sensor in expected.sensors.toArray()) {
          var found = false;
          for (other in actual.sensors.toArray()) {
            if (other.sensorId != sensor.sensorId) continue;
            found = true;
            if (other.kind != sensor.kind || other.frameId != sensor.frameId || other.linkId != sensor.linkId
              || other.values.length != sensor.values.length) {
              throw "sensor contracts differ";
            }
            for (i in 0...3) {
              if (other.mountPosition.get(i)
                != sensor.mountPosition.get(i)) {
                throw "sensor mounts differ";
              }
            }
            for (i in 0...4) {
              if (other.mountRotation.get(i)
                != sensor.mountRotation.get(i)) {
                throw "sensor rotations differ";
              }
            }
            for (i in 0...sensor.values.length) {
              final expectedValue = sensor.values.get(i);
              final actualValue = other.values.get(i);
              if (Math.abs(actualValue - expectedValue)
                > 1e-9) {
                throw 'sensor measurements differ for ${sensor.sensorId}[$i]: expected=$expectedValue actual=$actualValue';
              }
            }
          }
          if (!found) throw "remote sensor identity missing";
        }
      }
      recording.close();
      final loaded = McapRecordingReader.load(recordingPath);
      final replay = ReplayRobot(LOGICAL_ID, loaded);
      for (index in 0...recordedTargets.length) {
        if (index > 0 && !replay.advance()) throw "replay ended before recorded observations";
        if (replay.snapshot().positions.get(0)
          != recordedTargets[index]) {
          throw "replay changed the recorded observation sequence";
        }
        if (WorldBehaviorRunner(HoldJointBehavior(0,
          recordedTargets[index])).update(replay) != 1) {
          throw "replayed observation changed behavior output";
        }
      }
      replay.close();
      if (std.fs.Files.delete(recordingPath) is Err(e)) {
        throw 'Could not delete temporary recording "$recordingPath": $e';
      }
      remote.submit(materia.robot.core.RobotCommand.JointTargets([
        materia.robot.core.JointTarget.position(0, 0.25),
        materia.robot.core.JointTarget.velocity(1, 0.5),
        materia.robot.core.JointTarget.effort(2, 2.0)
      ],
        null));
      waitUntil(runtime, () -> {
        final remoteState = remote.snapshot();
        return remoteState.positions.length == 3
          && remoteState.positions.get(0) == 0.25 && remoteState.velocities.get(1) > 0.0
          && remoteState.efforts.get(2) != 0.0;
      }, "atomic mixed-mode target batch did not reach robotd runtime");
      final mobileBase = MobileBase.fromRobot(remote, model, profile);
      final localization = WheelOdometryLocalization(mobileBase);
      final current = remote.snapshot();
      final estimate = localization.update(current);
      final goalPose = Pose2(estimate.pose.x + 0.1, estimate.pose.y, estimate.pose.yaw);
      final grid = OccupancyGrid2(0.1, Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
      final costmap = Costmap2(grid, 0.25);
      final navigation = Navigation(mobileBase, localization, 0.2, 0.2, 0.8);
      final navigator = Navigator(navigation, AStarPlanner(costmap), costmap);
      final goTo = GoTo(navigator, NavigationGoal(goalPose, "odom", 0.01, 0.05), snapshot -> {
        localization.update(snapshot);
        return PerceptionSnapshot();
      });
      final skillRunner = SkillRunner();
      if (!(switch (skillRunner.start(goTo)) {
        case SkillStatus.Running: true;
        default: false;
      })
        || skillRunner.activeSkill() != goTo) {
        throw "SkillRunner did not start goal-level GoTo for RemoteRobot";
      }
      if (!(switch (skillRunner.update(current,
        0.02)) {
          case SkillStatus.Running: true;
          default: false;
        })) {
        throw "RemoteRobot GoTo did not remain active after its first update";
      }
      waitUntil(runtime, () -> {
        final remoteState = remote.snapshot();
        return remoteState.velocities.length == 3 && remoteState.velocities.get(0) > 0.0
          && remoteState.velocities.get(1) > 0.0;
      }, "GoTo did not send an atomic two-wheel velocity target through robotd");
      skillRunner.cancel();
      if (!(switch (skillRunner.status()) {
        case SkillStatus.Cancelled: true;
        default: false;
      }) || skillRunner.activeSkill() != null
        || skillRunner.result() == null) {
        throw "SkillRunner did not cancel RemoteRobot GoTo cleanly";
      }

      final facility = Facility("serial-facility", "Serial integration facility");
      facility.addZone(Zone("floor", "Floor", "map", materia.facility.FloorPolygon.rectangle(5.0, 5.0)));
      final receiving = Station("receiving", "Receiving", "floor", "map", Pose2());
      final staging = Station("staging", "Staging", "floor", "map", Pose2(0.1, 0.0, 0.0));
      facility.addStation(receiving);
      facility.addStation(staging);
      facility.addLane(Lane("receiving-to-staging",
        receiving.id,
        staging.id,
        FloorPath([receiving.pose, staging.pose], "map"),
        1.5,
        0.5));
      final fleet = Fleet("serial-fleet", world);
      fleet.addRobot(LOGICAL_ID);
      final mission = Mission("serial-transport",
        "Serial robot transport",
        [Transport("transport-pallet", receiving.id, staging.id, Payload(100.0, 0.8, 0.6, 0.4, 0.4))]);
      final assignmentValue = Dispatcher(fleet).dispatch(mission);
      if (assignmentValue == null) throw "serial robot was not assigned the facility mission";
      final assignment:FleetAssignment = assignmentValue ?? throw Exception("Missing assignment");
      final missionFactory = SerialTransportSkillFactory(model, profile);
      final executor = MissionExecutor(fleet, assignment, facility, missionFactory);
      executor.start();
      var missionStatus = executor.status;
      var missionTicks = 0;
      while (switch missionStatus {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }
        && missionTicks < 800) {
        while (runtime.events.poll()) {}
        world.pump();
        missionStatus = executor.update(0.02);
        missionTicks++;
        if (switch missionStatus {
          case MissionExecutionStatus.Running:
            true;
          case _:
            false;
        }) {
          runtime.events.wait(0.01);
        }
      }
      if (!switch missionStatus {
        case MissionExecutionStatus.Succeeded:
          true;
        case _:
          false;
      }) {
        throw 'RemoteRobot mission did not succeed: ${missionStatus}';
      }
      if (!(switch (mission.status) {
        case materia.automation.mission.MissionStatus.Succeeded: true;
        default: false;
      })
        || !fleet.availableRobotIds().contains(LOGICAL_ID)) {
        throw "serial mission did not complete and release its fleet assignment";
      }
      println("SkillRunner GoTo, shared behavior, and MissionExecutor passed: local simulation and robotd serial");
      println('RobotKit TCP world test passed: logical=$LOGICAL_ID protocol=42 q0=$position');
    } catch (error:Exception) failure = error;
    world.close();
    simulationHarness.dispose();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  static function waitUntil(runtime:Runtime, condition:() -> Bool, failure:String):Void {
    for (_ in 0...500) {
      while (runtime.events.poll()) {}
      if (condition()) return;
      runtime.events.wait(0.01);
    }
    throw failure;
  }
}

private class SerialTransportSkillFactory implements materia.automation.mission.TaskSkillFactory {

  public function new(final model:materia.robot.model.RobotModel, final profile:materia.robot.profile.RobotProfile) {}

  public function create(task:Task, robot:materia.robot.core.Robot, facility:Facility):materia.robot.skill.Skill {
    return switch task.kind {
      case TaskKind.Transport:
        final transport = cast(task, Transport);
        final route = FacilityRouter(facility).route(transport.pickupStationId, transport.destinationStationId);
        final base = MobileBase.fromRobot(robot, model, profile);
        final localization = WheelOdometryLocalization(base, route.path.frameId);
        final navigation = Navigation(base, localization, 0.2, route.maximumSpeedMetersPerSecond, 1.0);
        final goalStation = facility.station(transport.destinationStationId);
        if (goalStation == null) throw "transport mission destination is missing";
        FollowPath(navigation, FacilityNavigation.path(route),
          NavigationGoal(goalStation.pose, goalStation.frameId, 0.02, 0.1));
      case _:
        throw 'serial integration does not support task kind ${task.kind}';
    }
  }
}
