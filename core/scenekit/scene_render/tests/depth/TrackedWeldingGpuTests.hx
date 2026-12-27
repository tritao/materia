import haxeon.gpu.Renderer;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Scene;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.TrackedWeldingRunner;
import processkit.WeldJointGeometry;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;
import processkit.skill.WeldPlan;
import processkit.tool.WeldArcModel;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.render.SceneLaserProfiler;
import sensorkit.render.SceneLaserSource;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** Full tracked phase/lifecycle fixture. The application checks actual six-axis CAD welding and deposition. */
class TrackedWeldingGpuTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function run(gpu:Renderer):Void {
    var renderer = SceneRenderer.create(gpu.nativeHandle()), scene = Scene.create();
    var geometry = scene.createGeometry(), mesh = new GeometryData();
    for (y in [-0.1, 0.001, 0.1]) {
      for (z in [-0.1, 0.1]) mesh.addVertex(0.202 + Math.abs(y - 0.001), y, z);
    }
    mesh.addTriangle(0, 3, 2);
    mesh.addTriangle(0, 1, 3);
    mesh.addTriangle(2, 5, 4);
    mesh.addTriangle(2, 3, 5);
    mesh.setBounds(0.202, -0.1, -0.1, 0.303, 0.1, 0.1);
    scene.setGeometryData(geometry, mesh);
    var material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    var transaction = scene.beginTransaction(), node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    var model = new RobotModel("Tracked welding Cartesian fixture"),
      base = model.addLink(new Link("base")),
      parent = base;
    var axes = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    for (i in 0...3) {
      var child = model.addLink(new Link('axis$i'));
      var joint = new Joint('q$i', JointType.Prismatic, parent, child) {
        axis = axes[i],
        limits = new JointLimits(-0.1, 0.1, 0.1, 100, 1.0)
      };
      if (i == 0) joint.parentFramePosition = [0.2, 0, 0];
      model.addJoint(joint);
      parent = child;
    }
    var torchRotation = Quat.fromAxisAngle(new Vec3(0, 1, 0), -Math.PI / 2);
    var tcp = new Frame("tcp", parent);
    tcp.rotation = [torchRotation.x, torchRotation.y, torchRotation.z, torchRotation.w];
    model.addFrame(tcp);
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    var channels = {arc: "fixture.arc", wireSpeed: "fixture.wire", voltage: "fixture.voltage"};
    blueprint.addChannel(new ProcessChannelDeclaration(channels.arc, ProcessEventValue.Digital(false)));
    blueprint.addChannel(new ProcessChannelDeclaration(channels.wireSpeed, ProcessEventValue.Analog(0.0)));
    blueprint.addChannel(new ProcessChannelDeclaration(channels.voltage, ProcessEventValue.Analog(0.0)));
    var harness = new SimulationHarness(0.01), runtime = harness.simulation.addRobot(blueprint), tick = 0;
    for (_ in 0...20) harness.step(Int64.ofInt(++tick));
    var robot = new SimulatedRobot("tracked-weld",
      runtime,
      model.name,
      [for (link in model.links) link.id],
      [for (joint in model.joints) joint.id]);
    var arm = new Manipulator(model, base.id, "tcp");
    var calibration = new LaserCalibration(128,
      64,
      0.4,
      0.01,
      1,
      new LaserPoint(0, 0, 1),
      0,
      new LaserPoint(0, -1, 0),
      0.01);
    var clock = robot.snapshot().sourceClockId;
    var source = new SceneLaserSource<Transform3>(new SceneLaserProfiler(calibration, 1), "camera", clock, 50, 0.02);
    var latest:Null<LaserProfileCapture> = null;
    function measured(packet:sensorkit.LaserDeliveryQueue.LaserDeliverySample<Transform3>):LaserProfileCapture {
      var raw = packet.profile, points = raw.points;
      var noisy = [
        for (i in 0...points.length) new LaserPoint(points[i].x + 0.00002 * Math.sin(i * 3.7 + raw.sequence * 0.2),
          points[i].y,
          points[i].z)
      ];
      var profile = new LaserProfile(raw.frame, raw.sequence, raw.captureTime, raw.deliveryTime, raw.clock, noisy);
      return new LaserProfileCapture(profile,
        calibration,
        packet.context,
        processkit.WeldingPlanRunner.FRAME,
        profile.captureTime,
        clock);
    }
    var limits = motionkit.robot.PlanningLimits.ofGroup(arm,
      null,
      1.0,
      null,
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision));
    var runner = new TrackedWeldingRunner(robot,
      arm,
      "camera",
      () -> latest,
      () -> runtime.pollEvents(),
      channels,
      limits,
      0.0012);
    var start = Transform3.from(new Vec3(0.2, 0, 0), torchRotation),
      stop = Transform3.from(new Vec3(0.2, 0, 0.01), torchRotation);
    var joint = new WeldJointGeometry(start.translation(), stop.translation(), new Vec3(1, -1, 0), new Vec3(1, 1, 0));
    var parameters:WeldParameters = {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.005,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.10,
      burnback: 0.05
    };
    var plan = new WeldPlan([new WeldSegment(start, stop, "rendered joint", new Vec3(1, 0, 0), joint)], parameters);
    var contactStop = processkit.WeldContactPath.interiorEnds(plan, 0.0012).stop().translation().z;
    var supply = new WeldArcModel(new WeldArcConfig(maxCurrentA: 350.0, efficiency: 0.88, wireDiameterMm: 1.2,
      stickoutMm: 15.0));
    var phases = new Map<String, Bool>(),
      moved = false,
      maximumError = 0.0,
      endpointOvershoot = 0.0,
      sawArcDuringRelease = false;
    var sawReducedDepositionFeed = false, sawRecipeCraterFeed = false;
    function pose():Transform3 return arm.tcpPose([for (i in 0...3) robot.snapshot().positions.get(i)]);
    runner.run(plan);
    for (_ in 0...2000) {
      var now = Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9;
      if (source.captureDue(now)) {
        var camera = Transform3.from(pose().translation().add(new Vec3(-0.2, 0, 0)), Quat.identity()),
          p = camera.translation();
        source.capture(now, renderer, snapshot, Transform.identity().translated(p.x, p.y, p.z), new SceneView(),
          camera);
      }
      for (packet in source.deliver(now)) latest = measured(packet);
      var commandedArc = switch runtime.channelValue(channels.arc) {
        case Digital(value): value;
        default: false;
      };
      var wire = switch runtime.channelValue(channels.wireSpeed) {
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
      var voltage = switch runtime.channelValue(channels.voltage) {
        case Analog(value): value;
        default: 0.0;
      };
      // A physical supply model stands in for the device; no nominal seam observations enter the controller.
      supply.step(0.01,
        new WeldArcInput(arcCommanded: commandedArc,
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
          var change = scene.beginTransaction();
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
    check(endpointOvershoot < processkit.WeldTrackingMotion.POSITION_TOLERANCE,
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
      var injected = false, missing = false, stale = false, dropout = false;
      function box(z0:Float, z1:Float, size:Float):Array<Float> {
        var vertices:Array<Float> = [];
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
      var bodies = new collisionkit.CollisionDescription(0.003);
      bodies.append(robotkit.collision.CollisionClearance.convex("head", parent.id, box(-0.001, 0.001, 0.001)));
      bodies.append(robotkit.collision.CollisionClearance.convex("wall", base.id, box(0.05, 0.051, 1.0)));
      var obstacle:Null<robotkit.collision.CollisionClearance> = mode == "clearance"
        ? new robotkit.collision.CollisionClearance(arm,
        bodies,
        [0.0, 0.0, 0.0],
        () -> new collisionkit.native.NativeCollisionWorld()) : null;
      var minimumGap = 1.0;
      var trial = new TrackedWeldingRunner(robot,
        arm,
        "camera",
        () -> missing ? null : latest,
        () -> runtime.pollEvents(),
        channels,
        limits,
        0.0012,
        obstacle,
        3,
        mode == "partition" ? [0.0, Math.PI] : null);
      var device = new WeldArcModel(new WeldArcConfig(maxCurrentA: 350.0, efficiency: 0.88, wireDiameterMm: 1.2,
        stickoutMm: 15.0));
      var variant = plan;
      if (mode == "partition") {
        // This Cartesian arm cannot roll. Each half has an allowed physical
        // sheet view, while a continuous roll turn between them is unreachable.
        var middle = new Vec3(0.2, 0.0, 0.005);
        var other = torchRotation.multiply(Quat.fromAxisAngle(new Vec3(0.0, 0.0, 1.0), Math.PI));
        variant = new WeldPlan([
          new WeldSegment(start, Transform3.from(middle, torchRotation), "first view", new Vec3(1.0, 0.0, 0.0),
            new WeldJointGeometry(start.translation(), middle, joint.faceA, joint.faceB)),
          new WeldSegment(Transform3.from(middle, other), Transform3.from(stop.translation(), other), "opposite view",
            new Vec3(1.0, 0.0, 0.0), new WeldJointGeometry(middle, stop.translation(), joint.faceA, joint.faceB))
        ], parameters);
      }
      if (mode == "offset") {
        variant = new WeldPlan(processkit.WeldPassPath.offset(plan.segments,
          [[joint.faceA, joint.faceB]],
          0.0005,
          0.0005),
          parameters);
      }
      if (mode == "weave") {
        var woven:WeldParameters = {
          wireSpeed: 8.0,
          voltage: 24.0,
          travelSpeed: 0.005,
          approach: 0.02,
          startDwell: 0.15,
          craterDwell: 0.10,
          burnback: 0.05,
          weave: new motionkit.path.WeaveProfile(motionkit.path.WeavePattern.Sine, 0.001, 300.0, 0.005, 0.0)
        };
        variant = new WeldPlan(plan.segments, woven);
      }
      var minimumY = Math.POSITIVE_INFINITY, maximumY = Math.NEGATIVE_INFINITY, offsetError = 0.0;
      trial.run(variant);
      var seenRun = trial.runIndex, ignitions = 0, previousArc = false;
      for (_ in 0...2500) {
        var now = Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9;
        if (!stale && source.captureDue(now)) {
          var camera = Transform3.from(pose().translation().add(new Vec3(-0.2, 0, 0)), Quat.identity()),
            p = camera.translation();
          source.capture(now, renderer, snapshot, Transform.identity().translated(p.x, p.y, p.z), new SceneView(),
            camera);
        }
        if (!stale) {
          for (packet in source.deliver(now)) latest = measured(packet);
        }
        var arc = switch runtime.channelValue(channels.arc) {
          case Digital(value): value;
          default: false;
        };
        if (arc && !previousArc) ignitions++;
        previousArc = arc;
        var wire = switch runtime.channelValue(channels.wireSpeed) {
          case Analog(value): value;
          default: 0.0;
        };
        var voltage = switch runtime.channelValue(channels.voltage) {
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
            var wall = bodies.objects[1];
            bodies.objects[1] = new collisionkit.DescribedObject(wall.name,
              wall.body,
              wall.offset,
              collisionkit.CollisionGeometry.Convex(box(0.0095, 0.0105, 1.0)),
              wall.inflation,
              wall.source);
            if (obstacle == null) throw "Expected collision clearance obstacle";
            cast(obstacle, robotkit.collision.CollisionClearance).reset();
          }
        }
        device.step(0.01,
          new WeldArcInput(arcCommanded: arc,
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
        var process:processkit.ProcessRun = trial.current ?? throw new Exception("Missing process");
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
        var reason = trial.failure();
        var expected = mode == "missing" ? "Missing" : mode == "stale" ? "Stale" : mode == "clearance"
          ? "Servo clearance" : "the arc could not be held in 3 restarts";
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
