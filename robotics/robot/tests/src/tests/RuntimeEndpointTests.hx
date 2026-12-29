package tests;

import RobotKitRuntime;
import materia.robot.runtime.NativeRuntimeEndpoint;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeJointBlueprint;

/** A transport supplied by the caller must receive every execution operation. */
class RuntimeEndpointTests {
  public static function run():Int {
    final blueprint = RobotRuntimeBlueprint(1, 1, 2);
    blueprint.addJoint(RobotRuntimeJointBlueprint(0,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      1,
      {lower: -1.0, upper: 1.0, maxEffort: 1.0}));
    final result = RobotKitRuntime.rk_robot_runtime_create(blueprint.nativeValue());
    RobotRuntime.check(result.status, "endpointTest.create");
    final endpoint = TrackingEndpoint(result.out_runtime);
    final runtime = RobotRuntime.create(blueprint, endpoint);
    runtime.start();
    runtime.submitPositions([0.25], 7);
    // Join the owner before comparing observations: a live worker can publish
    // another position or source timestamp between the reads below.
    runtime.stop();
    final observation = runtime.snapshot();
    if (runtime.sourceClockId
      != endpoint.sourceClockId()) {
      throw "RobotRuntime did not expose its endpoint's current source-clock identity";
    }
    if (endpoint.starts != 1
      || endpoint.submits != 1 || endpoint.observations != 1 || endpoint.stops != 1 || observation.q.length
      != 1) {
      throw "RobotRuntime did not use its supplied endpoint for start, submit, observe and stop";
    }
    if (endpoint.sequence != 7
      || runtime.contacts().length != 0) {
      throw "Endpoint changed command identity or fabricated contacts";
    }
    // stop joins the owner thread. Its final publication can be newer than
    // the snapshot taken while running; compare subsequent reads to that image.
    final stoppedObservation = runtime.snapshot();
    var sensorPolls = 0;
    runtime.installSensorPoller(_ -> sensorPolls++);
    if (runtime.status() != materia.robot.core.RobotStatus.Ready
      || sensorPolls != 0) {
      throw "Status should read the endpoint without polling device sensors";
    }
    endpoint.forceEndpointFault = true;
    if (runtime.status() != materia.robot.core.RobotStatus.Fault) throw "Status lost endpoint faults";
    endpoint.forceEndpointFault = false;
    endpoint.forceSafetyFault = true;
    if (runtime.status() != materia.robot.core.RobotStatus.Fault) throw "Status lost safety faults";
    endpoint.forceSafetyFault = false;
    if (runtime.status() != materia.robot.core.RobotStatus.Ready) throw "Status retained a stale fault";
    final physical = runtime.physicalPositions();
    if (physical.length != stoppedObservation.q.length
      || physical[0] != stoppedObservation.q.get(0)) {
      throw "Physical position read changed endpoint coordinates";
    }
    physical[0] = 12345.0;
    if (runtime.physicalPositions()[0] == 12345.0
      || sensorPolls != 0) {
      throw "Physical position reads must own their arrays and avoid device sensor polling";
    }
    final tracking = runtime.physicalTrackingObservation();
    if (tracking.positions[0] != stoppedObservation.q.get(0)
      || tracking.setpointPositions[0] != stoppedObservation.setpoint.get(0)
      || tracking.sourceTimestampNs != stoppedObservation.sourceTimestampNs || sensorPolls != 0) {
      throw "Physical tracking must preserve paired coordinates and source time without polling sensors";
    }
    tracking.positions[0] = 12345.0;
    tracking.setpointPositions[0] = 12345.0;
    final trackingAgain = runtime.physicalTrackingObservation();
    if (trackingAgain.positions[0] == 12345.0 || trackingAgain.setpointPositions[0] == 12345.0)
      throw "Physical tracking observations must own both coordinate arrays";
    final joints = runtime.jointObservation();
    if (joints.positions.length != stoppedObservation.q.length || joints.positions[0] != stoppedObservation.q.get(0)
      || joints.sourceTimestampNs != stoppedObservation.sourceTimestampNs || sensorPolls
      != 0) {
      throw "Joint observations must preserve counter coordinates and source time without polling sensors";
    }
    joints.positions[0] = 12345.0;
    if (runtime.jointObservation().positions[0] == 12345.0) throw "Joint observations must own their coordinates";
    final authoredPosition = [1.0, 2.0, 3.0];
    final mount = materia.robot.core.SensorMount(authoredPosition, [0.0, 0.0, 0.0, 1.0]);
    final values = [0.25];
    final firstFrame = materia.robot.core.SensorFrame("sensor", "imu", "frame", std.Int64.ofInt(1), std.Int64.ofInt(10),
      values, {
        linkId: "link",
        sourceClockId: "source",
        receivedClockId: "received",
        sharedMount: mount
      });
    final secondFrame = materia.robot.core.SensorFrame("sensor", "imu", "frame", std.Int64.ofInt(2),
      std.Int64.ofInt(20),
      [0.5], {
        linkId: "link",
        sourceClockId: "source",
        receivedClockId: "received",
        sharedMount: mount
      });
    authoredPosition[0] = 999.0;
    values[0] = 999.0;
    final exposedMount = firstFrame.mountPosition.toArray();
    exposedMount[0] = 999.0;
    if (firstFrame.mountPosition != secondFrame.mountPosition || firstFrame.mountRotation
      != secondFrame.mountRotation) {
      throw "Sensor frames should share immutable authored mount storage";
    }
    if (firstFrame.mountPosition.get(0) != 1.0
      || secondFrame.mountPosition.get(0) != 1.0 || firstFrame.values.get(0) != 0.25 || secondFrame.values.get(0)
      != 0.5) {
      throw "Shared mounts and per-frame values must remain isolated from mutable inputs and exports";
    }
    if (firstFrame.sequence == secondFrame.sequence || firstFrame.sourceTimestampNs
      == secondFrame.sourceTimestampNs) {
      throw "Sensor frames must retain independent observation identity";
    }
    final capabilities = runtime.capabilities("test/endpoint");
    if (!capabilities.accepts(materia.robot.core.JointTargetMode.Servo)
      || capabilities.jointCount != 1 || !capabilities.execution.plans
      || capabilities.execution.maximumPolynomialDegree != 5 || capabilities.execution.maximumJoints != 64
      || !capabilities.timing.deadlines) {
      throw "Endpoint capabilities lost modes or bounded execution contracts";
    }
    final encoded = materia.robot.protocol.CapabilityCodec.encode(capabilities, std.Int64.ofInt(42));
    final wire:materia.robot.protocol.RobotCapabilities =
      std.wire.MessagePack.decode<materia.robot.protocol.RobotCapabilities>(std.wire.MessagePack.encode(encoded))
      .unwrap();
    final decoded = materia.robot.protocol.CapabilityCodec.decode(wire, "test/remote");
    if (decoded.execution.maximumSegments != 4096 || !decoded.execution.holdResume
      || !decoded.execution.timedEvents || !decoded.execution.replacementBoundaries
      || !decoded.accepts(materia.robot.core.JointTargetMode.Servo)) {
      throw "Remote capability round trip lost limits or contracts";
    }
    encoded.controlModes.push("unknown");
    var invalidModeRejected = false;
    try materia.robot.protocol.CapabilityCodec.decode(encoded,
      "test/remote") catch (_:Exception) invalidModeRejected = true;
    if (!invalidModeRejected) throw "Unknown remote control mode was accepted";
    final bounded = materia.robot.runtime.RuntimeRobotAdapter("test/bounded",
      runtime,
      "bounded",
      [],
      ["joint"],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "bounded fault",
        executionPolicy: materia.robot.core.ExecutionCapabilities(true,
          {maximumPolynomialDegree: 0, maximumJoints: 1, maximumSegments: 1},
          {timedEvents: false, replacementBoundaries: false, holdResume: false},
          materia.trajectory.validation.ValidationGuarantee.Unchecked)
      });
    final tooLarge = materia.robot.execution.ExecutionPlanSubmission(std.Int64.ofInt(1), std.Int64.ofInt(1),
      std.Int64.ofInt(1), 0, {
        position: [0.0],
        velocity: [0.0],
        acceleration: [0.0]
      }, [materia.robot.execution.TrajectorySegment(std.Int64.ofInt(0), std.Int64.ofInt(1000000), [[
        0.0,
        0.1
      ]])]);
    var limitRejected = false;
    try bounded.submit(materia.robot.core.RobotCommand.ExecutionPlan(tooLarge)) catch (_:Exception) limitRejected =
      true;
    if (!limitRejected) throw "Adapter accepted a plan above its advertised polynomial degree";
    var inflatedRejected = false;
    try materia.robot.runtime.RuntimeRobotAdapter("test/inflated",
      runtime,
      "inflated",
      [],
      ["joint"],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "inflated fault",
        executionPolicy: materia.robot.core.ExecutionCapabilities(true,
          {maximumPolynomialDegree: 6, maximumJoints: 64, maximumSegments: 4096},
          {timedEvents: true, replacementBoundaries: true, holdResume: true},
          materia.trajectory.validation.ValidationGuarantee.Unchecked)
      }) catch (_:Exception) inflatedRejected = true;
    if (!inflatedRejected) throw "Adapter allowed a policy to invent endpoint capabilities";
    if (bounded.status() != materia.robot.core.RobotStatus.Ready) throw "Adapter lost ready status";
    endpoint.forceSafetyFault = true;
    if (bounded.status() != materia.robot.core.RobotStatus.Fault) throw "Adapter lost safety fault status";
    endpoint.forceSafetyFault = false;
    bounded.close();
    if (bounded.status() != materia.robot.core.RobotStatus.Disconnected) throw "Closed adapter stayed connected";
    runtime.dispose();
    runtime.dispose();
    if (endpoint.closes != 1) throw "Runtime did not release its endpoint exactly once";
    var rejected = false;
    try runtime.start() catch (_:Exception) rejected = true;
    if (!rejected) throw "Disposed runtime accepted a start";
    return 26;
  }
}

private class TrackingEndpoint extends NativeRuntimeEndpoint {
  public var forceEndpointFault:Bool = false;
  public var forceSafetyFault:Bool = false;
  public var starts:Int = 0;
  public var submits:Int = 0;
  public var observations:Int = 0;
  public var stops:Int = 0;
  public var closes:Int = 0;
  public var sequence:Int = 0;
  public function new(owner:Ownedrk_robot_runtime) super(owner, materia.robot.time.SourceClock("robotkit.test"));
  override public function start():Int {
    starts++;
    return super.start();
  }
  override public function submit(command:rk_robot_command):Int {
    submits++;
    sequence = std.Int64.toInt(command.get_sequence());
    return super.submit(command);
  }
  override public function observe(snapshot:rk_robot_snapshot):Int {
    observations++;
    final result = super.observe(snapshot);
    if (forceEndpointFault) snapshot.set_endpoint(RobotKitRuntimeConstants.RK_ENDPOINT_FAULT);
    if (forceSafetyFault) snapshot.set_safety(RobotKitRuntimeConstants.RK_SAFETY_FAULT);
    return result;
  }
  override public function stop():Int {
    stops++;
    return super.stop();
  }
  override public function close():Void {
    closes++;
    super.close();
  }
}
