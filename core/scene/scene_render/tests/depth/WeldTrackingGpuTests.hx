import haxeon.gpu.Renderer;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.motion.robot.ServoSession;
import materia.process.WeldTrackingMotion;
import materia.process.WeldTrackingMotion.WeldTrackingTick;
import materia.process.perception.LaserSeamTracker;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserProfile;
import materia.sensor.laser.LaserProfile.LaserPoint;
import materia.sensor.render.SceneLaserProfiler;
import materia.sensor.render.SceneLaserSource;
import materia.scene.GeometryData;
import materia.scene.MaterialData;
import materia.scene.Scene;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Executed observed-motion check; real welding process/deposition is checked by the application gates. */
class WeldTrackingGpuTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function run(gpu:Renderer):Void {
    final renderer = SceneRenderer.create(gpu.nativeHandle());
    final scene = Scene.create();
    final geometry = scene.createGeometry();
    final mesh = GeometryData();
    for (y in [-0.1, 0.001, 0.1]) {
      for (z in [-0.1, 0.1]) mesh.addVertex(0.202 + Math.abs(y - 0.001), y, z);
    }
    mesh.addTriangle(0, 3, 2);
    mesh.addTriangle(0, 1, 3);
    mesh.addTriangle(2, 5, 4);
    mesh.addTriangle(2, 3, 5);
    mesh.setBounds(0.202, -0.1, -0.1, 0.303, 0.1, 0.1);
    scene.setGeometryData(geometry, mesh);
    final material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    final transaction = scene.beginTransaction();
    final node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    final model = RobotModel("Observed Cartesian fixture");
    final base = model.addLink(Link("base"));
    var parent = base;
    final axes = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    for (i in 0...3) {
      final child = model.addLink(Link('axis$i'));
      final joint = Joint('q$i', JointType.Prismatic, parent, child) {
        axis = axes[i],
        limits = JointLimits(-0.1, 0.1, 0.1, 100, 1.0)
      };
      if (i == 0) joint.parentFramePosition = [0.2, 0, 0];
      model.addJoint(joint);
      parent = child;
    }
    model.addFrame(Frame("tcp", parent));
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    blueprint.addChannel(ProcessChannelDeclaration("fixture.arc", ProcessEventValue.Digital(false)));
    blueprint.addChannel(ProcessChannelDeclaration("fixture.wire", ProcessEventValue.Analog(0.0)));
    blueprint.addChannel(ProcessChannelDeclaration("fixture.voltage", ProcessEventValue.Analog(0.0)));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    var tick = 0;
    for (_ in 0...20) harness.step(Int64.ofInt(++tick));
    final robot = SimulatedRobot("observed",
      runtime,
      model.name,
      [for (link in model.links) link.id],
      [for (joint in model.joints) joint.id]);
    final arm = Manipulator(model, base.id, "tcp");
    final servo = ServoSession(robot,
      arm,
      0.01,
      1e-3,
      1e-4,
      ServoPlanOptions(Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision), 0.02));
    function box(z0:Float, z1:Float, size:Float):Array<Float> {
      final vertices:Array<Float> = [];
      for (x in [-size, size]) {
        for (y in [-size, size]) {
          for (z in [z0, z1]) {
            vertices.push(x);
            vertices.push(y);
            vertices.push(z);
          }
        }
      }
      return vertices;
    }
    final bodies = materia.collision.CollisionDescription(0.003);
    bodies.append(materia.robot.collision.CollisionClearance.convex("head", parent.id, box(-0.001, 0.001, 0.001)));
    bodies.append(materia.robot.collision.CollisionClearance.convex("wall", base.id, box(0.020, 0.021, 1.0)));
    final clearance = materia.robot.collision.CollisionClearance(arm,
      bodies,
      [0.0, 0.0, 0.0],
      () -> materia.collision.native.NativeCollisionWorld());
    servo.clearance = clearance;
    final calibration = LaserCalibration(128,
      64,
      0.4,
      0.01,
      1,
      {
        normal: LaserPoint(0, 0, 1),
        offsetMeters: 0,
        axis: LaserPoint(0, -1, 0),
        maxSurfaceStepMeters: 0.01
      });
    final clock = robot.snapshot().sourceClockId;
    final source = SceneLaserSource<Transform3>(SceneLaserProfiler(calibration, 1), "camera", clock, 50, 0.02);
    var latest:Null<LaserProfileCapture> = null;
    var available = true;
    final owner = WeldTrackingMotion(servo,
      LaserSeamTracker("camera", "base", clock, 0.1),
      () -> available ? latest : null);
    final tangent = Vec3(0, 0, 1);
    final a = Vec3(1, -1, 0);
    final b = Vec3(1, 1, 0);
    function pose():Transform3 return arm.tcpPose([for (i in 0...3) robot.snapshot().positions.get(i)]);
    function advance(z:Float, feed:Float, allowClearanceFailure:Bool = false):Null<WeldTrackingTick> {
      final now = Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9;
      if (source.captureDue(now)) {
        final camera = Transform3.from(pose().translation().add(Vec3(-0.2, 0, 0)), Quat.identity());
        final p = camera.translation();
        source.capture(now, renderer, snapshot, Transform.identity().translated(p.x, p.y, p.z), SceneView(),
          camera);
      }
      for (packet in source.deliver(now)) {
        final points = packet.profile.points;
        final noisy = [
          for (i in 0...points.length) LaserPoint(points[i].x + 0.00002 * Math.sin(i * 3.7),
            points[i].y,
            points[i].z)
        ];
        final profile = LaserProfile(packet.profile.frame,
          packet.profile.sequence,
          packet.profile.captureTime,
          packet.profile.deliveryTime,
          packet.profile.clock,
          noisy);
        latest = LaserProfileCapture(profile, calibration, packet.context, "base", profile.captureTime, clock);
      }
      final result = owner.update(Transform3.from(Vec3(0.2, 0, z), Quat.identity()),
        tangent,
        a,
        b,
        Vec3(0, 0, feed),
        Vec3.zero());
      harness.step(Int64.ofInt(++tick));
      check(owner.failure == null || allowClearanceFailure, 'Observed motion failed: ${owner.failure}');
      return result;
    }
    final recoveryState = owner.processMotionState();
    check(recoveryState.readyForRecovery(), "Unacquired observed-rest owner allows process recovery");
    owner.start();
    check(!recoveryState.readyForRecovery(), "Acquired owner blocks recovery even before its first motion");
    var aligned = false;
    for (_ in 0...300) {
      final result = advance(0, 0);
      if (result != null && result.atTarget) {
        aligned = true;
        break;
      }
    }
    check(aligned && pose().translation().sub(Vec3(0.202, 0.001, 0)).norm() < 0.0001,
      "Executed pre-alignment must reach the measured rendered corner");
    final alignmentError = pose().translation().sub(Vec3(0.202, 0.001, 0)).norm();
    final channels = {arc: "fixture.arc", wireSpeed: "fixture.wire", voltage: "fixture.voltage"};
    final parameters:materia.process.skill.WeldPlan.WeldParameters = {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.005,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.10,
      burnback: 0.05
    };
    final engagement = materia.process.WeldServoSequence(servo,
      channel -> channel == materia.process.WeldEngagementPolicy.ARC_ESTABLISHED
      ? switch runtime.channelValue("fixture.arc") {
        case Digital(value): materia.motion.event.EventValue.Digital(value);
        default: null;
      } : null);
    function runEngagement(ops:Array<materia.motion.program.MotionOp>, z:Float):Void {
      runtime.pollEvents();
      engagement.start(ops);
      for (_ in 0...100) {
        final applied = runtime.pollEvents();
        check(!applied.overflow, "Servo engagement event records must not overflow");
        engagement.update(applied);
        advance(z, 0);
        if (engagement.completed) break;
      }
      check(engagement.completed, "Shared servo engagement must complete its acknowledged operations");
    }
    runEngagement(materia.process.WeldEngagementPolicy.preparation(parameters, channels), 0);
    check(switch runtime.channelValue("fixture.voltage") {
      case Analog(value): value == 24.0;
      default: false;
    }, "Preparation must execute the voltage setpoint with arc off");
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): !value;
      default: false;
    }, "Preparation must leave the physical arc off");
    engagement.start([
      materia.motion.program.MotionOp.WaitInput("unavailable.input",
        materia.motion.program.InputPredicate.Equals(materia.motion.event.EventValue.Digital(true)),
        0.03)
    ]);
    var timedOut = false;
    for (_ in 0...10) {
      try engagement.update(runtime.pollEvents()) catch (_:Exception) {
        timedOut = true;
        break;
      }
      advance(0, 0);
    }
    check(timedOut && engagement.failure != null && engagement.failure.contains("unavailable.input"),
      "Servo engagement must enforce the authored input timeout");
    engagement.start([materia.motion.program.MotionOp.Dwell(0.1)]);
    var lostRecords = false;
    try engagement.update({events: [], overflow: true}) catch (_:Exception) lostRecords = true;
    check(lostRecords && engagement.failure != null, "Lost output acknowledgments must fail the servo engagement");
    runtime.pollEvents();
    engagement.start(materia.process.WeldEngagementPolicy.ignition(parameters, channels));
    final ignitionStart = Int64.toFloat(servo.nowNs()) * 1e-9;
    var firstArc:Null<Float> = null;
    for (_ in 0...100) {
      final records = runtime.pollEvents();
      engagement.update(records);
      advance(0, 0);
      if (firstArc == null && switch runtime.channelValue("fixture.arc") {
        case Digital(value): value;
        default: false;
      }) {
        firstArc = Int64.toFloat(servo.nowNs()) * 1e-9;
      }
      if (engagement.completed) break;
    }
    final arcTime = firstArc;
    check(engagement.completed && arcTime != null,
      'Shared servo ignition sequence must execute its output and finish pooling: complete=${engagement.completed}, firstArc=$firstArc, failure=${engagement.failure}');
    if (arcTime == null) throw "Expected acknowledged arc timestamp";
    check(Int64.toFloat(servo.nowNs()) * 1e-9 - arcTime >= parameters.startDwell - 0.01,
      "Servo pooling must count from actual output acknowledgment");
    check(switch runtime.channelValue("fixture.wire") {
      case Analog(value): value == 8.0;
      default: false;
    }, "Shared servo ignition must execute the wire setpoint");
    check(Int64.toFloat(servo.nowNs()) * 1e-9 - ignitionStart > parameters.startDwell,
      "Queued lead time must not shorten the authored pooling dwell");
    var progress = 0.0;
    for (i in 0...200) {
      if (i == 60) {
        final moved = scene.beginTransaction();
        moved.setTransform(node, Transform.identity().translated(0.001, 0, 0));
        moved.commit();
        snapshot.dispose();
        snapshot = scene.snapshot();
      }
      progress += 0.005 * 0.01;
      advance(progress, 0.005);
    }
    check(Math.abs(pose().translation().x - 0.203) < 0.0001 && Math.abs(pose().translation().y - 0.001) < 0.0001,
      "Live executed motion must follow the rendered displacement");
    check(Math.abs(pose().translation().z - progress) < 0.0001,
      "Measured correction must preserve authored along-seam progress");
    final trackingError = pose().translation().sub(Vec3(0.203, 0.001, progress)).norm();
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): value;
      case _: false;
    }, "Outputs must execute in the tracking owner's stream");
    final craterStart = Int64.toFloat(servo.nowNs()) * 1e-9;
    runEngagement(materia.process.WeldEngagementPolicy.crater(parameters, channels), progress);
    check(Int64.toFloat(servo.nowNs()) * 1e-9 - craterStart >= parameters.craterDwell,
      "Shared servo crater fill must keep its authored dwell");
    check(switch runtime.channelValue("fixture.wire") {
      case Analog(value): value == 0.0;
      default: false;
    }, "Crater exit must execute wire stop");
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): value;
      default: false;
    }, "Crater wire stop must leave the arc up for the motion owner's burnback");
    available = false;
    owner.update(Transform3.from(Vec3(0.2, 0, progress), Quat.identity()),
      tangent,
      a,
      b,
      Vec3(0, 0, 0.005),
      Vec3.zero());
    check(owner.failure != null, "Missing observation must fail active tracking");
    harness.step(Int64.ofInt(++tick));
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): !value;
      case _: false;
    }, "Tracking failure must safe arc output on the first native control cycle");
    for (_ in 0...100) harness.step(Int64.ofInt(++tick));
    check(owner.atRest(), "Native abort must brake the tracking owner to observed rest");
    check(recoveryState.readyForRecovery(), "Native abort and observed rest release shared process recovery");
    available = true;
    owner.start();
    var reacquired = false;
    for (_ in 0...50) {
      if (advance(progress, 0) != null) {
        reacquired = true;
        break;
      }
    }
    check(reacquired, "A new motion acquisition must receive a capture from its own epoch");
    final recoveryIgnitionStart = Int64.toFloat(servo.nowNs()) * 1e-9;
    runEngagement(materia.process.WeldEngagementPolicy.ignition(parameters, channels, true), progress);
    check(Int64.toFloat(servo.nowNs()) * 1e-9 - recoveryIgnitionStart < parameters.startDwell,
      "Shared recovery ignition must omit another pooling dwell");
    check(switch runtime.channelValue("fixture.wire") {
      case Analog(value): value == materia.process.tool.WeldArcModel.MIN_WIRE_SPEED;
      default: false;
    }, "Recovery ignition must execute the shared minimum wire feed");
    for (_ in 0...10) advance(progress, 0);
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): value;
      case _: false;
    }, "Stale-data trial must begin with an executed arc output");
    // Keep returning the same delivered packet while control commands remain live.
    for (_ in 0...30) {
      if (owner.failure != null) break;
      owner.update(Transform3.from(Vec3(0.2, 0, progress), Quat.identity()),
        tangent,
        a,
        b,
        Vec3.zero(),
        Vec3.zero());
      harness.step(Int64.ofInt(++tick));
    }
    check(owner.failure != null && owner.failure.contains("Stale"),
      "Repeated polling must cause an executed stale-observation stop");
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): !value;
      case _: false;
    }, "Stale observation must safe arc on the first native control cycle");
    for (_ in 0...100) harness.step(Int64.ofInt(++tick));
    check(owner.atRest(), "Stale-observation abort must reach observed rest");
    owner.start();
    for (_ in 0...50) {
      if (advance(progress, 0) != null) break;
    }
    servo.queueEvents([ProcessTimedEvent(Int64.ofInt(0), "fixture.arc", ProcessEventValue.Digital(true))]);
    var minimumGap = 1.0;
    for (_ in 0...500) {
      progress += 0.005 * 0.01;
      advance(progress, 0.005, true);
      minimumGap = Math.min(minimumGap, 0.020 - (pose().translation().z + 0.001));
      if (owner.failure != null) break;
    }
    check(owner.failure != null && owner.failure.contains("Servo clearance"),
      "Continuous servo clearance must reject motion toward the wall");
    check(switch runtime.channelValue("fixture.arc") {
      case Digital(value): !value;
      case _: false;
    }, "Clearance rejection must safe arc on the first native control cycle");
    for (_ in 0...100) {
      harness.step(Int64.ofInt(++tick));
      minimumGap = Math.min(minimumGap, 0.020 - (pose().translation().z + 0.001));
    }
    check(owner.atRest(), "Clearance rejection must reach observed rest");
    check(minimumGap >= 0.003 - 0.000001,
      'Native braking must preserve the three millimetre clearance margin: ${minimumGap * 1000} mm');
    println('Shared servo engagement: preparation, acknowledged ignition/pooling, input timeout/lost acknowledgments, crater wire-stop and recovery ignition passed');
    println('Continuous servo clearance: minimum gap ${minimumGap * 1000} mm; arc-off/rest passed');
    println('Rendered observed motion: alignment ${alignmentError * 1000} mm, live displacement tracking ${trackingError * 1000} mm with 20 micrometre noise; missing/stale arc-off/rest passed');
    servo.dispose();
    harness.dispose();
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
  }
}
