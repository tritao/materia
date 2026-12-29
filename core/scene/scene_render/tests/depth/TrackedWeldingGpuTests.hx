import haxeon.gpu.Renderer;
import materia.process.TrackedWeldingRunner;
import materia.process.WeldJointGeometry;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.process.skill.WeldPlan;
import materia.process.tool.WeldArcModel;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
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

/** Full tracked phase/lifecycle fixture. The application checks actual six-axis CAD welding and deposition. */
class TrackedWeldingGpuTests {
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
    final model = RobotModel("Tracked welding Cartesian fixture");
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
    final torchRotation = Quat.fromAxisAngle(Vec3(0, 1, 0), -Math.PI / 2);
    final tcp = Frame("tcp", parent);
    tcp.rotation = [torchRotation.x, torchRotation.y, torchRotation.z, torchRotation.w];
    model.addFrame(tcp);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final channels = {arc: "fixture.arc", wireSpeed: "fixture.wire", voltage: "fixture.voltage"};
    blueprint.addChannel(ProcessChannelDeclaration(channels.arc, ProcessEventValue.Digital(false)));
    blueprint.addChannel(ProcessChannelDeclaration(channels.wireSpeed, ProcessEventValue.Analog(0.0)));
    blueprint.addChannel(ProcessChannelDeclaration(channels.voltage, ProcessEventValue.Analog(0.0)));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    var tick = 0;
    for (_ in 0...20) harness.step(Int64.ofInt(++tick));
    final robot = SimulatedRobot("tracked-weld",
      runtime,
      model.name,
      [for (link in model.links) link.id],
      [for (joint in model.joints) joint.id]);
    final arm = Manipulator(model, base.id, "tcp");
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
    function measured(packet:materia.sensor
      .laser.LaserDeliveryQueue.LaserDeliverySample<Transform3>):LaserProfileCapture {
      final raw = packet.profile;
      final points = raw.points;
      final noisy = [
        for (i in 0...points.length) LaserPoint(points[i].x + 0.00002 * Math.sin(i * 3.7 + raw.sequence * 0.2),
          points[i].y,
          points[i].z)
      ];
      final profile = LaserProfile(raw.frame, raw.sequence, raw.captureTime, raw.deliveryTime, raw.clock, noisy);
      return LaserProfileCapture(profile,
        calibration,
        packet.context,
        materia.process.WeldingPlanRunner.FRAME,
        profile.captureTime,
        clock);
    }
    final limits = materia.motion.robot.PlanningLimits.ofGroup(arm,
      null,
      1.0,
      null,
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision));
    final runner = TrackedWeldingRunner(robot, arm, {
      sensorFrame: "camera",
      capture: () -> latest,
      eventSource: () -> runtime.pollEvents(),
      channels: channels,
      limits: limits,
      wireDiameterMeters: 0.0012
    });
    final start = Transform3.from(Vec3(0.2, 0, 0), torchRotation);
    final stop = Transform3.from(Vec3(0.2, 0, 0.01), torchRotation);
    final joint = WeldJointGeometry(start.translation(), stop.translation(), Vec3(1, -1, 0), Vec3(1, 1, 0));
    final parameters:WeldParameters = {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.005,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.10,
      burnback: 0.05
    };
    final plan = WeldPlan([WeldSegment(start, stop, "rendered joint", Vec3(1, 0, 0), joint)], parameters);
    final contactStop = materia.process.WeldContactPath.interiorEnds(plan, 0.0012).stop().translation().z;
    final supply = WeldArcModel(WeldArcConfig(maxCurrentA: 350.0, efficiency: 0.88, wireDiameterMm: 1.2,
      stickoutMm: 15.0));
    final phases = Map<String, Bool>();
    var moved = false;
    var maximumError = 0.0;
    var endpointOvershoot = 0.0;
    var sawArcDuringRelease = false;
    var sawReducedDepositionFeed = false;
    var sawRecipeCraterFeed = false;
    function pose():Transform3 return arm.tcpPose([for (i in 0...3) robot.snapshot().positions.get(i)]);
    runner.run(plan);
    for (_ in 0...2000) {
      final now = Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9;
      if (source.captureDue(now)) {
        final camera = Transform3.from(pose().translation().add(Vec3(-0.2, 0, 0)), Quat.identity());
        final p = camera.translation();
        source.capture(now, renderer, snapshot, Transform.identity().translated(p.x, p.y, p.z), SceneView(),
          camera);
      }
      for (packet in source.deliver(now)) latest = measured(packet);
      final commandedArc = switch runtime.channelValue(channels.arc) {
        case Digital(value): value;
        default: false;
      };
      final wire = switch runtime.channelValue(channels.wireSpeed) {
        case Analog(value): value;
        default: 0.0;
      };
      if (runner.phaseName() == "Depositing" && commandedArc && wire >= WeldArcModel.MIN_WIRE_SPEED
        && wire < parameters.wireSpeed - 1e-6) {
        sawReducedDepositionFeed = true;
      }
      if (runner.phaseName() == "Crater" && commandedArc
        && Math.abs(wire - parameters.wireSpeed) < 1e-12) {
        sawRecipeCraterFeed = true;
      }
      final voltage = switch runtime.channelValue(channels.voltage) {
        case Analog(value): value;
        default: 0.0;
      };
      // A physical supply model stands in for the device; no nominal seam observations enter the controller.
      supply.step(0.01,
        WeldArcInput(arcCommanded: commandedArc,
        wireSpeed: wire,
        voltageSet: voltage,
        supplyReady: true,
        tipDistance: 0.002,
        wireDistance: 0.002));
      runner.update(0.01, supply.reading);
      phases.set(runner.phaseName(), true);
      check(!(runner.motion.running && runner.tracking.ownsMotion()),
        "Checked and tracking motion owners must never overlap");
      if (runner.phaseName() == "Releasing" && commandedArc && wire == 0.0) sawArcDuringRelease = true;
      harness.step(Int64.ofInt(++tick));
      if ((switch runner.phaseName() {
        case "Depositing" | "Crater" | "Releasing": true;
        default: false;
      })) {
        endpointOvershoot = Math.max(endpointOvershoot, pose().translation().z - contactStop);
      }
      if (runner.phaseName() == "Depositing") {
        if (runner.distance > 0.004 && !moved) {
          final change = scene.beginTransaction();
          change.setTransform(node, Transform.identity().translated(0.001, 0, 0));
          change.commit();
          snapshot.dispose();
          snapshot = scene.snapshot();
          moved = true;
        }
        if (runner.distance > 0.007) maximumError = Math.max(maximumError, Math.abs(pose().translation().x - 0.203));
      }
      if (!runner.running()) break;
    }
    check(runner.completed(), 'Tracked welding phase runner failed: ${runner.failure()} at ${runner.phaseName()}');
    check(sawReducedDepositionFeed && sawRecipeCraterFeed,
      "Native deposition feed follows checked progress and restores the recipe for crater dwell");
    for (phase in ["Approaching", "Aligning", "Igniting", "Depositing", "Crater", "Releasing", "Exiting", "Done"])
      check(phases.exists(phase), 'Tracked welding must execute phase $phase');
    check(moved && maximumError < 0.0001,
      'Tracked welding must follow the live rendered displacement: ${maximumError * 1000} mm');
    check(endpointOvershoot < materia.process.WeldTrackingMotion.POSITION_TOLERANCE,
      'Tracked endpoint must settle within its declared position tolerance: ${endpointOvershoot * 1000} mm');
    println('Tracked timed endpoint overshoot: ${endpointOvershoot * 1000} mm');
    check(!switch runtime.channelValue(channels.arc) {
      case Digital(value): value;
      default: false;
    }, "Completed tracked welding must leave the native arc command off");
    check(runner.tracking.atRest() && runner.restarts() == 0,
      "Completed tracked welding must be clear, stopped and without unnecessary restart");
    println('Tracked welding phases with 20 micrometre noise: complete, 0 restarts, live displacement error ${maximumError * 1000} mm; native arc-off/rest passed');
    check(sawArcDuringRelease, "Normal wire-off release must preserve the native arc for checked burnback");
    runner.dispose();
    function faultTrial(mode:String):Void {
      var injected = false;
      var missing = false;
      var stale = false;
      var dropout = false;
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
      bodies.append(materia.robot.collision.CollisionClearance.convex("wall", base.id, box(0.05, 0.051, 1.0)));
      final obstacle:Null<materia.robot.collision.CollisionClearance> = mode == "clearance"
        ? materia.robot.collision.CollisionClearance(arm,
        bodies,
        [0.0, 0.0, 0.0],
        () -> materia.collision.native.NativeCollisionWorld()) : null;
      var minimumGap = 1.0;
      final trial = TrackedWeldingRunner(robot, arm, {
        sensorFrame: "camera",
        capture: () -> missing ? null : latest,
        eventSource: () -> runtime.pollEvents(),
        channels: channels,
        limits: limits,
        wireDiameterMeters: 0.0012,
        clearance: obstacle,
        maxRestarts: 3,
        viewRolls: mode == "partition" ? [0.0, Math.PI] : null
      });
      final device = WeldArcModel(WeldArcConfig(maxCurrentA: 350.0, efficiency: 0.88, wireDiameterMm: 1.2,
        stickoutMm: 15.0));
      var variant = plan;
      if (mode == "partition") {
        // This Cartesian arm cannot roll. Each half has an allowed physical
        // sheet view, while a continuous roll turn between them is unreachable.
        final middle = Vec3(0.2, 0.0, 0.005);
        final other = torchRotation.multiply(Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI));
        variant = WeldPlan([
          WeldSegment(start, Transform3.from(middle, torchRotation), "first view", Vec3(1.0, 0.0, 0.0),
            WeldJointGeometry(start.translation(), middle, joint.faceA, joint.faceB)),
          WeldSegment(Transform3.from(middle, other), Transform3.from(stop.translation(), other), "opposite view",
            Vec3(1.0, 0.0, 0.0), WeldJointGeometry(middle, stop.translation(), joint.faceA, joint.faceB))
        ], parameters);
      }
      if (mode == "offset") {
        variant = WeldPlan(materia.process.WeldPassPath.offset(plan.segments,
          [[joint.faceA, joint.faceB]],
          0.0005,
          0.0005),
          parameters);
      }
      if (mode == "weave") {
        final woven:WeldParameters = {
          wireSpeed: 8.0,
          voltage: 24.0,
          travelSpeed: 0.005,
          approach: 0.02,
          startDwell: 0.15,
          craterDwell: 0.10,
          burnback: 0.05,
          weave: materia.motion.path.WeaveProfile(materia.motion.path.WeavePattern.Sine, 0.001, 300.0, 0.005, 0.0)
        };
        variant = WeldPlan(plan.segments, woven);
      }
      var minimumY = Math.POSITIVE_INFINITY;
      var maximumY = Math.NEGATIVE_INFINITY;
      var offsetError = 0.0;
      trial.run(variant);
      var seenRun = trial.runIndex;
      var ignitions = 0;
      var previousArc = false;
      for (_ in 0...2500) {
        final now = Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9;
        if (!stale && source.captureDue(now)) {
          final camera = Transform3.from(pose().translation().add(Vec3(-0.2, 0, 0)), Quat.identity());
          final p = camera.translation();
          source.capture(now, renderer, snapshot, Transform.identity().translated(p.x, p.y, p.z), SceneView(),
            camera);
        }
        if (!stale) {
          for (packet in source.deliver(now)) latest = measured(packet);
        }
        final arc = switch runtime.channelValue(channels.arc) {
          case Digital(value): value;
          default: false;
        };
        if (arc && !previousArc) ignitions++;
        previousArc = arc;
        final wire = switch runtime.channelValue(channels.wireSpeed) {
          case Analog(value): value;
          default: 0.0;
        };
        final voltage = switch runtime.channelValue(channels.voltage) {
          case Analog(value): value;
          default: 0.0;
        };
        var drop = false;
        if (!injected && (mode == "crater-dropout" ? trial.phaseName() == "Crater" : trial.phaseName()
          == "Depositing" && trial.distance > 0.004)) {
          injected = true;
          if (mode == "arc-loss") drop = true;
          if (mode == "missing") missing = true;
          if (mode == "stale") stale = true;
          if (mode == "crater-dropout") dropout = true;
          if (mode == "clearance") {
            final wall = bodies.objects[1];
            bodies.objects[1] = materia.collision.DescribedObject(wall.name,
              wall.body,
              wall.offset,
              materia.collision.CollisionGeometry.Convex(box(0.0095, 0.0105, 1.0)),
              {inflation: wall.inflation, source: wall.source});
            if (obstacle == null) throw "Expected collision clearance obstacle";
            cast(obstacle, materia.robot.collision.CollisionClearance).reset();
          }
        }
        device.step(0.01,
          WeldArcInput(arcCommanded: arc,
          wireSpeed: wire,
          voltageSet: voltage,
          supplyReady: mode != "no-arc" && !drop && !dropout,
          tipDistance: 0.002,
          wireDistance: 0.002));
        trial.update(0.01, device.reading);
        if (trial.runIndex > seenRun) {
          check(!arc && trial.tracking.atRest() && !trial.motion.running,
            "A partition handoff must leave the native arc off and release both motion owners");
          seenRun = trial.runIndex;
        }
        check(!(trial.motion.running && trial.tracking.ownsMotion()), 'Motion owners overlap during $mode');
        harness.step(Int64.ofInt(++tick));
        if (mode == "clearance" && injected) {
          minimumGap = Math.min(minimumGap,
            0.0095 - (pose().translation().z + 0.001));
        }
        if (trial.phaseName() == "Depositing") {
          minimumY = Math.min(minimumY, pose().translation().y);
          maximumY = Math.max(maximumY, pose().translation().y);
          if (mode == "offset" && trial.distance > 0.007) {
            offsetError = Math.max(offsetError,
              Math.abs(pose().translation().x - (0.203 + 0.0005 * (joint.faceA.x + joint.faceB.x))));
          }
        }
        if (!trial.running()) {
          if (!trial.completed()) {
            check(!switch runtime.channelValue(channels.arc) {
              case Digital(value): value;
              default: false;
            }, 'Tracked $mode must cut the native arc on its first failure control cycle');
          }
          break;
        }
      }
      for (_ in 0...100) {
        harness.step(Int64.ofInt(++tick));
        if (mode == "clearance") minimumGap = Math.min(minimumGap, 0.0095 - (pose().translation().z + 0.001));
      }
      check(!switch runtime.channelValue(channels.arc) {
        case Digital(value): value;
        default: false;
      }, 'Tracked $mode must leave the native arc off');
      check(trial.tracking.atRest(), 'Tracked $mode must reach observed rest');
      if (mode == "arc-loss") {
        check(injected && trial.completed() && trial.restarts() == 1,
          'Tracked arc loss must complete through exactly one shared recovery: ${trial.failure()}');
        final process:materia.process.ProcessRun = trial.current ?? throw Exception("Missing process");
        check(Math.abs(process.lastProgramStart - Math.max(0.0, process.interruptedAt - process.recipe.recoveryBackoff))
          < 1e-9, "Tracked recovery must reuse the actual interrupted-distance backoff");
      } else if (mode == "crater-dropout") {
        check(injected && trial.completed() && trial.restarts() == 0,
          'Crater supply dropout must finish without another weld restart: ${trial.failure()}');
      } else if (mode == "partition") {
        check(trial.completed() && trial.restarts() == 0 && trial.runCount == 2 && trial.runIndex == 2
          && ignitions == 2,
          'Both checked rendered runs must complete with two ignitions and no fault restart: ${trial.failure()}');
        println('Tracked checked run handoff: ${trial.runCount} runs, $ignitions ignitions, native arc-off/rest and exclusive ownership passed');
      } else if (mode == "offset" || mode == "weave") {
        check(trial.completed() && trial.restarts() == 0,
          'Tracked $mode must execute its complete pass: ${trial.failure()}');
        if (mode == "offset") {
          check(offsetError < 0.0001,
            'Measured root correction must preserve the authored face offset: ${offsetError * 1000} mm');
        }
        else {
          check(maximumY - minimumY > 0.0015,
            'Measured root correction must preserve the authored weave: ${(maximumY - minimumY) * 1000} mm');
        }
      } else {
        final reason = trial.failure();
        final expected = if (mode == "missing") "Missing" else if (mode == "stale") "Stale"
          else if (mode == "clearance") "Servo clearance" else "the arc could not be held in 3 restarts";
        check(reason != null && reason.contains(expected), 'Tracked $mode must fail explicitly: $reason');
        if (mode == "clearance") {
          check(minimumGap >= 0.003 - 1e-6,
            'Tracked clearance rejection must preserve braking room: ${minimumGap * 1000} mm');
        }
        check(trial.restarts() == (mode == "no-arc" ? 4 : 0),
          'Tracked $mode has the expected bounded restart attempts');
      }
      if (mode == "clearance") println('Tracked clearance minimum gap: ${minimumGap * 1000} mm');
      if (mode == "offset") println('Tracked face-offset error: ${offsetError * 1000} mm');
      if (mode == "weave") println('Tracked weave peak-to-peak: ${(maximumY - minimumY) * 1000} mm');
      println('Tracked welding $mode: ${trial.completed() ? "completed" : "controlled failure"}, ${trial.restarts()} restart attempts; arc-off/rest passed');
      trial.dispose();
    }
    for (mode in [
      "arc-loss",
      "crater-dropout",
      "missing",
      "stale",
      "no-arc",
      "offset",
      "weave",
      "clearance",
      "partition"
    ]) {
      faultTrial(mode);
    }
    harness.dispose();
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
  }
}
