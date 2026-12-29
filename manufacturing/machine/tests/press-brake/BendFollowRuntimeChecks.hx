import RobotKitRuntime.RobotKitRuntimeConstants;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.motion.event.EventValue;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.BendFollow;
import materia.process.pressbrake.BendRunner;
import materia.process.pressbrake.BendRunner.BendRunnerSettings;
import materia.process.pressbrake.BendFollowTarget;
import materia.process.pressbrake.PressBrakeDevice;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Known reachable poses isolate streamed follow control from sheet contact and collision planning. */
private class ReachableFollowTarget implements BendFollowTarget {
  final start:Array<Float>;

  public function new(final arm:Manipulator, start:Array<Float>) {
    this.start = start.copy();
  }

  public function atRamPosition(ramPositionMm:Float):Transform3 {
    final q = start.copy();
    q[0] += ramPositionMm * 0.001;
    return arm.tcpPose(q);
  }
}

/** Actual assembled cobot runtime: tracking, stationary readings and a streamed stop. */
class BendFollowRuntimeChecks {
  public static function main():Void run(false);

  /** A wire fixture tests the robot-side handshake separately from physical finger contact. */
  public static function run(withRunner:Bool):Void {
    BendFollowChecks.run();
    BendingVacuumToolChecks.run();
    PressBrakeDeviceChecks.run();
    final source = CobotArm(Reach1300);
    final scene =
      materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(AssemblyPreview.scene(source,
      "follow-arm")));
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Follow test arm scene missing assemblyDefinition";
    BendingCellMotion.configure(definition, "");
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final tip = converted.partLinks.get("toolFlange");
    final root = converted.partLinks.get("baseFlange");
    if (tip == null || root == null) throw "Follow test arm lost its flange or base";
    final frame = converted.model.addFrame(Frame("follow-tcp", converted.model.links[tip.link]));
    frame.position = [tip.offset.x, tip.offset.y, tip.offset.z];
    frame.rotation = [tip.offset.qx, tip.offset.qy, tip.offset.qz, tip.offset.qw];
    final arm = Manipulator(converted.model, converted.model.links[root.link].id, frame.id, null, null, null,
      converted.profile);
    converted.model.addSensor(materia.robot.model.Sensor("measured-ram", "analog_input", 0.0, "measured-ram"));
    final blueprint = RobotRuntimeCompiler.compile(converted.model, converted.profile);
    blueprint.addChannel(materia.robot.execution.ProcessChannelDeclaration("fixture.hold",
      materia.robot.execution.ProcessEventValue.Digital(false), true));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("bend-follow", runtime, converted.model.name,
      [for (link in converted.model.links) link.name], [for (joint in converted.model.joints) joint.name]);
    var tick = 0;
    for (_ in 0...20) harness.step(Int64.ofInt(++tick));
    runtime.publishSensorFrame("measured-ram", [182.25], Int64.ofInt(1), robot.snapshot().sourceTimestampNs,
      "cell.controller.tick");
    final from = [for (i in 0...6) robot.snapshot().positions.get(i)];
    final start = source.ready();
    final span = 4.0;
    final coefficients = [for (j in 0...6) {
      final delta = start[j] - from[j];
      [
        from[j],
        0.0,
        0.0,
        10 * delta / Math.pow(span, 3),
        -15 * delta / Math.pow(span, 4),
        6 * delta / Math.pow(span, 5)
      ];
    }];
    final zero = [for (_ in 0...6) 0.0];
    robot.submit(RobotCommand.ExecutionPlan(ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), 1, {
        position: from,
        velocity: zero,
        acceleration: zero
      }, [TrajectorySegment(Int64.ofInt(0), Int64.fromFloat(span * 1e9), coefficients)])));
    for (_ in 0...450) harness.step(Int64.ofInt(++tick));
    var measured = false;
    final snapshot = robot.snapshot();
    for (index in 0...snapshot.sensors.length) {
      final sensor = snapshot.sensors.get(index);
      if (sensor.sensorId == "measured-ram" && sensor.values.length == 1 && sensor.values.get(0) == 182.25)
        measured = true;
    }
    if (!measured) throw "Native analog wire changed the measured ram value";
    final follow = BendFollow(robot, arm, ReachableFollowTarget(arm, start),
      ServoPlanOptions(Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision)), {
        period: 0.01,
        gain: 20,
        maximumLinearSpeed: 0.1,
        maximumAngularSpeed: 0.5
      });
    var worst = 0.0;
    for (sample in 0...400) {
      // The first half changes the measured coordinate; the second holds it steady.
      final ram = sample < 200 ? sample * 0.02 : 4.0;
      follow.update(ram);
      harness.step(Int64.ofInt(++tick));
      worst = Math.max(worst, follow.deviationMetres);
      if (robot.snapshot().faultCode != 0) throw "Follow stream faulted";
    }
    if (worst >= 0.001) throw 'Streamed follow exceeds 1 mm: $worst m';
    if (follow.deviationMetres > 0.00005) throw "Stationary ram reading failed to settle the measured TCP";
    follow.stop();
    var stopped = false;
    for (_ in 0...200) {
      if (follow.brake()) {
        stopped = true;
        break;
      }
      harness.step(Int64.ofInt(++tick));
    }
    if (!stopped) throw "Follow execution stream did not brake to rest";
    follow.dispose();
    if (withRunner) {
      runtime.writeDigitalOutput("fixture.hold", true);
      checkRunner(robot, arm, harness, tick, blueprint.revision, blueprint.calibrationRevision);
      switch runtime.channelValue("fixture.hold") {
        case Digital(true):
        case _: throw "Stopping registration creep must retain the declared suction hold output";
      }
    }
    harness.dispose();
    trace('Bend follow runtime passed: maximum deviation ${worst * 1000} mm');
  }

  static function checkRunner(robot:SimulatedRobot, arm:Manipulator, harness:SimulationHarness, initialTick:Int,
      revision:Int, calibrationRevision:Int):Void {
    final input = Map<String, EventValue>();
    final output = Map<String, EventValue>();
    for (id in [
      PressBrakeChannels.READY,
      PressBrakeChannels.BACKGAUGE_IN_POSITION,
      PressBrakeChannels.AT_TOP,
      PressBrakeChannels.CLAMPING,
      PressBrakeChannels.AT_BOTTOM,
      PressBrakeChannels.DECOMPRESSED,
      PressBrakeChannels.FINGER_LEFT,
      PressBrakeChannels.FINGER_RIGHT,
      PressBrakeChannels.ALARM
    ]) {
      input.set(id, Digital(false));
    }
    for (bit in PressBrakeChannels.alarmCodeBits()) input.set(bit, Digital(false));
    input.set(PressBrakeChannels.RAM_POSITION_MM, Analog(0));
    input.set(PressBrakeChannels.CONFIGURED_STEP, Analog(1));
    final device = PressBrakeDevice(id -> input.get(id), (id, value) -> output.set(id, value));
    final measured = robot.snapshot();
    final q = [for (index in arm.jointIndices()) measured.positions.get(index)];
    final runner = BendRunner(robot, arm, device, {
      programStep: 2,
      target: ReachableFollowTarget(arm, q),
      plans: ServoPlanOptions(Int64.ofInt(revision), Int64.ofInt(calibrationRevision)),
      settings: BendRunnerSettings({
        registrationAxis: Vec3(0, 0, 1),
        creepSpeed: 0.001,
        maximumCreep: 0.003,
        phaseTimeout: 10,
        period: 0.01,
        gain: 20,
        maximumLinearSpeed: 0.1,
        maximumAngularSpeed: 0.5,
        maximumFollowDeviation: 0.001,
        registrationDistance: 0.00005,
        registrationAngle: 0.0001
      }),
      holding: () -> true,
      releasedPose: () -> arm.tcpPose([for (index in arm.jointIndices()) robot.snapshot().positions.get(index)]),
      registrationEntry: Transform3.from(arm.tcpPose(q).translation().add(Vec3(0, 0, 0.0001)),
        arm.tcpPose(q).rotation()),
      withdrawalTranslation: Vec3(0, 0, 0.001)
    });
    final clock = [initialTick];

    function step():Void {
      final status = runner.update(robot.snapshot(), 0.01);
      if (status is Failed(reason)) {
        throw 'Bend runner wire fixture: $reason';
      }
      harness.step(Int64.ofInt(++clock[0]));
    }
    function digital(id:String):Bool return switch output.get(id) {
      case Digital(value): value;
      case _: throw 'Bend runner did not write the declared digital request "$id"';
    };
    runner.start();
    for (_ in 0...5) step();
    if (runner.registeredTravelMetres != 0 || digital(PressBrakeChannels.REQUEST_STROKE))
      throw "Bend runner must wait for measured press readiness before creeping";
    for (id in [
      PressBrakeChannels.READY,
      PressBrakeChannels.BACKGAUGE_IN_POSITION,
      PressBrakeChannels.AT_TOP,
      PressBrakeChannels.DECOMPRESSED,
      PressBrakeChannels.FINGER_LEFT
    ]) {
      input.set(id, Digital(true));
    }
    input.set(PressBrakeChannels.FINGER_RIGHT, Digital(true));
    step();
    step();
    if (runner.registeredTravelMetres != 0 || digital(PressBrakeChannels.REQUEST_STROKE))
      throw "Ready from the previous configured step must not start lowering";
    input.set(PressBrakeChannels.READY, Digital(false));
    input.set(PressBrakeChannels.BACKGAUGE_IN_POSITION, Digital(false));
    input.set(PressBrakeChannels.CONFIGURED_STEP, Analog(-1));
    step();
    input.set(PressBrakeChannels.CONFIGURED_STEP, Analog(2));
    step();
    if (runner.registeredTravelMetres != 0) throw "A matching step alone must not bypass press readiness";
    input.set(PressBrakeChannels.READY, Digital(true));
    input.set(PressBrakeChannels.BACKGAUGE_IN_POSITION, Digital(true));
    step();
    step();
    if (digital(PressBrakeChannels.REQUEST_STROKE))
      throw "Finger feedback must not request a stroke before the measured lowering target settles";
    input.set(PressBrakeChannels.FINGER_RIGHT, Digital(false));
    for (_ in 0...50) step();
    if (runner.registeredTravelMetres <= 0 || digital(PressBrakeChannels.REQUEST_STROKE))
      throw "One finger contact must keep the robot creeping without requesting a stroke";
    input.set(PressBrakeChannels.FINGER_RIGHT, Digital(true));
    step();
    if (digital(PressBrakeChannels.REQUEST_STROKE))
      throw "Confirmed fingers must stop queued creep before requesting a stroke";
    if (!runner.registrationStopping()) throw "Confirmed fingers must expose their owned registration stop";
    var stopped = false;
    for (_ in 0...200) {
      final current = robot.snapshot();
      step();
      if (digital(PressBrakeChannels.REQUEST_STROKE)) {
        if (current.trajectoryActive || current.sessionState != RobotKitRuntimeConstants.RK_SESSION_IDLE)
          throw "A press stroke must wait for the queued creep to be discarded";
        for (index in arm.jointIndices()) {
          if (Math.abs(current.velocities.get(index)) > 0.0001)
            throw "A press stroke must wait for measured robot rest";
        }
        stopped = true;
        break;
      }
    }
    if (!stopped) throw "A stopped, registered robot must request the configured stroke";
    if (runner.registrationStopping()) throw "The completed registration stop must not exempt later safety stops";
    switch output.get(PressBrakeChannels.PROGRAM_STEP) {
      case Analog(value): if (value != 2) throw "Bend runner changed the configured program step";
      case _: throw "Bend runner did not write the program-step analog request";
    }
    input.set(PressBrakeChannels.READY, Digital(false));
    input.set(PressBrakeChannels.AT_TOP, Digital(false));
    input.set(PressBrakeChannels.DECOMPRESSED, Digital(false));
    input.set(PressBrakeChannels.CLAMPING, Digital(true));
    step();
    if (digital(PressBrakeChannels.REQUEST_STROKE)) throw "Measured clamping must consume the stroke request";
    for (i in 0...100) {
      input.set(PressBrakeChannels.RAM_POSITION_MM, Analog(i * 0.02));
      step();
    }
    input.set(PressBrakeChannels.AT_BOTTOM, Digital(true));
    step();
    if (!digital(PressBrakeChannels.REQUEST_OPEN)) throw "Measured bottom must request press opening";
    for (_ in 0...20) step();
    switch runner.status() {
      case Running:
      case _: throw "Bend runner finished before measured decompression";
    }
    input.set(PressBrakeChannels.DECOMPRESSED, Digital(true));
    input.set(PressBrakeChannels.CLAMPING, Digital(false));
    input.set(PressBrakeChannels.AT_BOTTOM, Digital(false));
    for (_ in 0...20) step();
    switch runner.status() {
      case Running:
      case _: throw "Bend runner finished before measured top";
    }
    final withdrawalStart = arm.tcpPose([for (index in arm.jointIndices()) robot.snapshot().positions.get(index)]);
    input.set(PressBrakeChannels.AT_TOP, Digital(true));
    input.set(PressBrakeChannels.RAM_POSITION_MM, Analog(0));
    for (_ in 0...200) {
      step();
      if (runner.status().match(Succeeded)) {
        break;
      }
    }
    switch runner.status() {
      case Succeeded:
      case _: throw "Bend runner did not finish its withdrawal and streamed brake after measured top";
    }
    final withdrawn = arm.tcpPose([for (index in arm.jointIndices()) robot.snapshot().positions.get(index)]);
    if (withdrawn.translation().sub(withdrawalStart.translation().add(Vec3(0, 0, 0.001))).norm() > 0.0001)
      throw "Bend runner finished before the measured stock withdrawal reached its target";
    if (digital(PressBrakeChannels.REQUEST_OPEN) || !digital(PressBrakeChannels.HOLDING)
      || !digital(PressBrakeChannels.SAFETY_READY) || runner.maximumDeviationMetres >= 0.001) {
      throw "Bend runner lost its held stock, safe image or submillimetre follow at completion";
    }
    for (id in [
      PressBrakeChannels.READY,
      PressBrakeChannels.BACKGAUGE_IN_POSITION,
      PressBrakeChannels.AT_TOP,
      PressBrakeChannels.DECOMPRESSED
    ]) {
      input.set(id, Digital(true));
    }
    input.set(PressBrakeChannels.FINGER_LEFT, Digital(false));
    input.set(PressBrakeChannels.FINGER_RIGHT, Digital(false));
    final missingContact = BendRunner(robot, arm, device, {
      programStep: 2,
      target: ReachableFollowTarget(arm, q),
      plans: ServoPlanOptions(Int64.ofInt(revision), Int64.ofInt(calibrationRevision)),
      settings: BendRunnerSettings({
        registrationAxis: Vec3(0, 0, 1),
        creepSpeed: 0.001,
        maximumCreep: 0.00001,
        phaseTimeout: 10,
        period: 0.01,
        gain: 20,
        maximumLinearSpeed: 0.1,
        maximumAngularSpeed: 0.5,
        maximumFollowDeviation: 0.001,
        registrationDistance: 0.00005,
        registrationAngle: 0.0001
      }),
      holding: () -> true,
      releasedPose: () -> arm.tcpPose(q),
      registrationEntry: arm.tcpPose([for (index in arm.jointIndices()) robot.snapshot().positions.get(index)]),
      withdrawalTranslation: Vec3.zero()
    });
    missingContact.start();
    for (_ in 0...4) {
      missingContact.update(robot.snapshot(), 0.01);
      harness.step(Int64.ofInt(++clock[0]));
    }
    switch missingContact.status() {
      case Failed(reason): if (!reason.contains("creep bound"))
        throw 'Missing contact failed for the wrong reason: $reason';
      case _: throw "Missing finger contacts must fail at the explicit creep bound";
    }
    if (digital(PressBrakeChannels.REQUEST_STROKE) || digital(PressBrakeChannels.SAFETY_READY)
      || !digital(PressBrakeChannels.HOLDING)) {
      throw "Registration failure must request a press hold while retaining the tool hold";
    }
    println("Bend runner wire fixture and native streamed follow passed");
  }
}
