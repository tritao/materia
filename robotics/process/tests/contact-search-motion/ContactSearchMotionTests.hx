import materia.collision.native.NativeCollisionWorld;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ServoSession;
import materia.process.ContactProbeRunner;
import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.process.ContactRegistrationRunner;
import materia.process.ContactSearchRunner;
import materia.process.ProbeMotionPlanner;
import materia.process.WeldStowPlanner;
import materia.process.WeldingPlanRunner;
import materia.process.tool.WeldArcModel;
import materia.process.tool.WeldSensor;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.testing.ArmFixture;
import materia.robot.testing.CollisionFixture;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

@:access(materia.process.ContactRegistrationRunner) @:access(materia.process.ContactProbeRunner) class ContactSearchMotionTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function axis(flip:Bool = false):{model:RobotModel, arm:Manipulator, base:Link, tool:Link} {
    final model = RobotModel("contact-search-axis");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final joint = model.addJoint(Joint("probe", JointType.Prismatic, base, tool));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits.lower = -0.1;
    joint.limits.upper = 0.1;
    joint.limits.velocity = 0.1;
    joint.limits.maxAcceleration = 1.0;
    final flange = model.addFrame(Frame("tip", tool));
    if (flip) flange.rotation = [1.0, 0.0, 0.0, 0.0];
    final arm = Manipulator(model, base.id, flange.id);
    return {model: model, arm: arm, base: base, tool: tool};
  }
  static function run(dropFeedback:Bool, noTouch:Bool):Void {
    final fixture = axis();
    final model = fixture.model;
    final arm = fixture.arm;
    final tool = fixture.tool;
    if (!dropFeedback && !noTouch) {
      final planning = WeldingPlanRunner.planning(arm, 1.0);
      final source = planning.compiler;
      final solver = ObservedProbeSolver(arm);
      final compiler = materia.motion.robot.ProgramCompiler(solver,
        source.limits,
        source.frameId,
        {
          maxVelocity: source.maxVelocity,
          maxAcceleration: source.maxAcceleration,
          maxJerk: source.maxJerk,
          jerkProvenance: source.jerkProvenance,
          startTolerances: source.startTolerances
        },
        {
          timing: source.timing,
          cartesianResolution: source.cartesianResolution,
          maxJointJump: source.maxJointJump,
          positionTolerance: source.positionTolerance,
          orientationTolerance: source.orientationTolerance,
          ikTolerance: source.ikTolerance,
          perJointMaxJump: source.perJointMaxJump
        });
      compiler.planCheck = source.planCheck;
      final probePlanner = ProbeMotionPlanner(arm, compiler);
      final screening = materia.process.ProbePosePlanner(probePlanner);
      check(screening.hasClearApproachConfiguration(Vec3(0, 0, -0.02), Vec3(0, 0, -1), 0.02, [0.0]),
        "Candidate screening keeps a reachable aligned probe");
      check(!screening.hasClearApproachConfiguration(Vec3(0, 0, -0.02), Vec3(0, 1, 0), 0.02, [0.0]),
        "Candidate screening excludes unreachable torch orientations before pattern selection");
      check(screening.hasClearObservedApproachConfiguration(Vec3(0, 0, -0.02), Vec3(0, 0, -1), 0.02, [0.0]),
        "observed branch screening accepts a clear reachable normal");
      check(!screening.hasClearObservedApproachConfiguration(Vec3(0, 0, -0.02), Vec3(0, 1, 0), 0.02, [0.0]),
        "observed branch screening rejects an unreachable normal");
      solver.discoveries = 0;
      final preparedProbe = materia.process.ProbePosePlanner(probePlanner).prepare(Vec3(0, 0, -0.02),
        Vec3(0, 0, -1),
        0.02,
        [0.0],
        WeldArcModel.TOUCH_TOLERANCE,
        {airMargin: 0.003, rolls: 1});
      check(Math.abs(preparedProbe.approach.translation().z + 0.043 + probePlanner.airPoseReserve) < 1e-9
        && Math.abs(preparedProbe.distance - 0.043 - probePlanner.airPoseReserve) < 1e-9,
        "Prepared search covers both signs of uncertainty and the IK air-clearance reserve in metres");
      check(preparedProbe.approachJoints != null, "Preparation retains the checked sensing configuration");
      check(solver.discoveries == 0,
        "Observed-branch preparation proves the sensing corridor without global IK discovery");
      final minimumZ = -0.02 - (0.02 + 0.003 + probePlanner.airPoseReserve);
      final liftedMotion = StandoffObstacleProbePlanner(arm, source, minimumZ);
      check(liftedMotion.violation([minimumZ]) != null, "The test fixture blocks the minimum probe standoff");
      final lifted = materia.process.ProbePosePlanner(liftedMotion).prepareObserved(Vec3(0, 0, -0.02),
        Vec3(0, 0, -1),
        0.02,
        [0.0],
        WeldArcModel.TOUCH_TOLERANCE,
        {airMargin: 0.003, rolls: 1});
      check(Math.abs(lifted.approach.translation().z - (minimumZ - 0.005)) < 1e-9,
        'A blocked minimum standoff selects the next checked clearance height: got ${lifted.approach.translation().z}, expected ${minimumZ - 0.005}');
      check(Math.abs(lifted.approach.translation().z + lifted.distance) < 1e-9,
        "Lifting the probe start preserves the far edge of its CAD uncertainty interval");
      final local = screening.prepareObserved(Vec3(0, 0, -0.02),
        Vec3(0, 0, -1),
        0.02,
        [0.0],
        WeldArcModel.TOUCH_TOLERANCE,
        {airMargin: 0.003, rolls: 1});
      check(local.approachJoints != null && solver.discoveries == 0,
        "Observed-only preparation returns a checked sensing goal");
      var localRejected = false;
      try screening.prepareObserved(Vec3(0, 0, -0.02),
        Vec3(0, 1, 0),
        0.02,
        [0.0],
        WeldArcModel.TOUCH_TOLERANCE,
        {airMargin: 0.003, rolls: 1}) catch (_:Exception) localRejected = true;
      check(localRejected && solver.discoveries == 0, "A failed local refinement never invokes global IK discovery");
      var globalRejected = false;
      try screening.prepare(Vec3(0, 0, -0.02),
        Vec3(0, 1, 0),
        0.02,
        [0.0],
        WeldArcModel.TOUCH_TOLERANCE,
        {airMargin: 0.003, rolls: 1}) catch (_:Exception) globalRejected = true;
      check(globalRejected && solver.discoveries > 0, "Full preparation retains global discovery after local failure");
      final locked = probePlanner.approachJoints(preparedProbe.approachJoints
        ?? throw Exception("Missing approach joints"), [0.0]);
      check(arm.tcpPose(locked.endJoints).translation().sub(preparedProbe.approach.translation()).norm() < 0.0001,
        "Joint-goal execution preserves the prepared TCP approach");
      check(!probePlanner.corridorReachable([0.09], Vec3(0, 0, 1), 0.04),
        "Execution rejects a sensing corridor beyond mechanical travel");
      final direct = probePlanner.observedApproach(Transform3.from(Vec3(0, 0, 0.03), Quat.identity()), [0.0]);
      check(Math.abs(direct.endJoints[0] - 0.03) < 5e-5, "Direct approach reaches the checked goal");
      check(preparedProbe.approach.rotation().rotate(Vec3(0, 0, 1)).sub(preparedProbe.direction).norm() < 1e-9,
        "Prepared torch wire points into the CAD plane");
      var corridorRejected = false;
      try materia.process.ProbePosePlanner(probePlanner).prepare(Vec3(0, 0, 0.095),
        Vec3(0, 0, -1),
        0.02,
        [0.0],
        0,
        {airMargin: 0.003, rolls: 1}) catch (error:Exception) corridorRejected = '$error'.contains("corridor");
      check(corridorRejected, "A reachable nominal contact cannot hide an unreachable uncertainty corridor");
      final approach = probePlanner.approach(Transform3.from(Vec3(0, 0, 0.03), Quat.identity()), [0.0], 32);
      check(Math.abs(approach.endJoints[0] - 0.03) < 5e-5,
        'Checked approach ends at the requested search pose (${approach.endJoints[0]})');
      final retreat = probePlanner.line(Transform3.identity(), approach.endJoints, 0.01);
      check(Math.abs(retreat.endJoints[0]) < 5e-5, "Checked straight retreat returns along the probe direction");
      var forbidden = false;
      try probePlanner.approach(Transform3.from(Vec3(0,
        0, 0.2), Quat.identity()), [0.0], 32) catch (_:Exception) forbidden = true;
      check(forbidden, "Probe approach rejects a target outside the mechanical travel");
      var badStart = false;
      try probePlanner.approachJoints([0.01],
        [0.11]) catch (error:Exception) badStart = '$error'.contains("start joint probe=0.11");
      check(badStart, "Probe approach identifies an observed start outside its finite joint bounds");
      var badGoal = false;
      try probePlanner.approachJoints([0.11],
        [0.0]) catch (error:Exception) badGoal = '$error'.contains("IK goal joint probe=0.11");
      check(badGoal, "Probe approach identifies a discovered IK goal outside its finite joint bounds");
      final roundoffGoal = probePlanner.approachJoints([0.1000000000000005], [0.0]);
      check(Math.abs(roundoffGoal.endJoints[0] - 0.1) < 1e-12,
        "Probe approach clamps representation-sized IK overshoot to the exact joint limit");
      final roundoffStart = probePlanner.approachJoints([0.08], [0.1000000000000005]);
      check(Math.abs(roundoffStart.endJoints[0] - 0.08) < 1e-12,
        "Probe approach clamps representation-sized observed-start overshoot to the exact joint limit");
      function cube(z:Float):Array<Float> return [for (x in [-0.001, 0.001]) for (y in [-0.001, 0.001]) for (height in [
        z - 0.001,
        z + 0.001
      ]) for (value in [
        x,
        y,
        height
      ]) value];
      final contactFixture = CollisionFixture(arm, [0.0], 0.003, CollisionClearance.CONTACT_MARGIN);
      contactFixture.mechanism("tool", tool.id, cube(0), true);
      contactFixture.fixture("fixture", cube(0.014612), true);
      final probeContact = contactFixture.clearance();
      final blocked = probeContact;
      final checkedProbe = ProbeMotionPlanner(arm, planning.compiler, probeContact);
      final brakingHit = checkedProbe.stoppingViolation([0.012], [0.005], 0.02);
      final clearCorridor = checkedProbe.sensingCorridorViolation([0.0], Vec3(0, 0, 1), 0.012);
      final blockedCorridor = checkedProbe.sensingCorridorViolation([0.0], Vec3(0, 0, 1), 0.0122);
      check(brakingHit != null && brakingHit.a == "tool"
        && brakingHit.b == "fixture" && Math.abs(brakingHit.required - CollisionClearance.CONTACT_MARGIN) < 1e-12,
        "Probe braking retains the standard tool-body contact clearance");
      check(clearCorridor == null && blockedCorridor != null && blockedCorridor.a == "tool" && blockedCorridor.b
        == "fixture" && Math.abs(blockedCorridor.required - CollisionClearance.CONTACT_MARGIN) < 1e-12,
        "A probe candidate proves its swept sensing corridor at the standard contact clearance");
      final uncertainProbe = ContactProbeRequest(Transform3.identity(), Vec3(0, 0, 1), 0.032, {
        coarseSpeed: 0.01,
        fineSpeed: 0.0005,
        backoff: 0.002,
        contactOffset: 0.0005
      });
      final precontact = uncertainProbe.precontactDistance(0.022, 0.01);
      check(Math.abs(precontact - 0.0115) < 1e-12 && checkedProbe.sensingCorridorViolation([0.0],
        Vec3(0, 0, 1),
        precontact) == null && checkedProbe.sensingCorridorViolation([0.0],
        Vec3(0, 0, 1),
        0.022) != null,
        "A surface inside contact uncertainty does not invalidate the guaranteed pre-contact corridor");
      var noAir = false;
      try uncertainProbe.precontactDistance(0.01, 0.01) catch (_:Exception) noAir = true;
      check(noAir, "A probe with no clearance before possible touch cannot be prepared");
      final wireScene = materia.robot.collision.CollisionSceneBuilder(arm, [0.0], "probe", 0.003);
      wireScene.add("fixture", materia.robot.collision.CollisionSceneBuilder.CollisionOwner.Fixture, cube(0.015));
      final wire = materia.process.ProbeWire.describe(wireScene, arm, {
        link: tool.id,
        tip: Transform3.identity(),
        diameter: 0.001,
        stickout: 0.015,
        toolObjects: [],
        workObjects: wireScene.memberObjects(["fixture"])
      });
      final wireClearance = wireScene.clearance(() -> NativeCollisionWorld());
      final wireGuarded = ProbeMotionPlanner(arm, planning.compiler, wireClearance, wire);
      check(switch wireScene.description.objects[wire.object].geometry {
        case Cylinder(radius, halfLength):
          Math.abs(radius - 0.0005) < 1e-12 && Math.abs(2 * halfLength - 0.015) < 1e-12;
        case _:
          false;
      }, "The shared flat-ended cylinder has the declared wire diameter and complete stickout");
      final wireGap = wireClearance.closest([0.0]);
      check(wireGap != null && Math.abs(wireGap.distance - 0.014) < 1e-9,
        "Native collision geometry puts the flat-ended cylinder's distal surface at the physical sensing tip");
      final safeSpeed = wireGuarded.sensingSpeed([0.0], Vec3(0, 0, 1), 0.04, 0.02, 0.0005);
      check(safeSpeed > 0 && safeSpeed < 0.02, "Calibration and CAD wire extent bound requested sensing speed");
      check(safeSpeed * 0.04 + safeSpeed * safeSpeed / 2 <= 0.0005 - planning.compiler.ikTolerance.position + 1e-10,
        "The derived prismatic speed fits the entire deadline and braking travel inside touch stand-off");
      final rimScene = materia.robot.collision.CollisionSceneBuilder(arm, [0.0], "cut-wire", 0.003);
      rimScene.addGeometry("rim obstacle",
        materia.robot.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
        materia.collision.CollisionGeometry.Sphere(0.000005),
        Transform3.from(Vec3(0.000499, 0, -0.000001), Quat.identity()));
      materia.process.ProbeWire.describe(rimScene, arm, {
        link: tool.id,
        tip: Transform3.identity(),
        diameter: 0.001,
        stickout: 0.015,
        toolObjects: [],
        workObjects: rimScene.memberObjects(["rim obstacle"])
      });
      final rimClearance = rimScene.clearance(() -> NativeCollisionWorld());
      check(rimClearance.violation([0.0], true) != null,
        "the flat cut-end rim collides where a rounded capsule would miss the obstacle");
      rimClearance.world.dispose();
      final localSolver = StepLimitedProbeSolver(arm, 0.0005);
      final localCompiler = materia.motion.robot.ProgramCompiler(localSolver,
        source.limits,
        source.frameId,
        {
          maxVelocity: source.maxVelocity,
          maxAcceleration: source.maxAcceleration,
          maxJerk: source.maxJerk,
          jerkProvenance: source.jerkProvenance,
          startTolerances: source.startTolerances
        },
        {
          timing: source.timing,
          cartesianResolution: source.cartesianResolution,
          maxJointJump: source.maxJointJump,
          positionTolerance: source.positionTolerance,
          orientationTolerance: source.orientationTolerance,
          ikTolerance: source.ikTolerance,
          perJointMaxJump: source.perJointMaxJump
        });
      final localPlanner = ProbeMotionPlanner(arm, localCompiler);
      final locallyContinuedSpeed = localPlanner.sensingSpeed([0.0], Vec3(0, 0, 1), 0.004, 0.02, 0.0005);
      check(locallyContinuedSpeed > 0
        && localSolver.largestRequest > 0.0005 && localSolver.largestAcceptedStep <= 0.0005000001,
        'Sensing speed refines the Cartesian step while staying on the observed IK branch (${localSolver.largestRequest}/${localSolver.largestAcceptedStep}, $locallyContinuedSpeed)');
      final unreachableSolver = StepLimitedProbeSolver(arm, 0.00001);
      final unreachableCompiler = materia.motion.robot.ProgramCompiler(unreachableSolver,
        source.limits,
        source.frameId,
        {
          maxVelocity: source.maxVelocity,
          maxAcceleration: source.maxAcceleration,
          maxJerk: source.maxJerk,
          jerkProvenance: source.jerkProvenance,
          startTolerances: source.startTolerances
        },
        {
          timing: source.timing,
          cartesianResolution: source.cartesianResolution,
          maxJointJump: source.maxJointJump,
          positionTolerance: source.positionTolerance,
          orientationTolerance: source.orientationTolerance,
          ikTolerance: source.ikTolerance,
          perJointMaxJump: source.perJointMaxJump
        });
      var boundedFailure = false;
      try ProbeMotionPlanner(arm, unreachableCompiler).sensingSpeed([0.0], Vec3(0, 0, 1), 0.004, 0.02,
        0.0005) catch (error:Exception) boundedFailure = '$error'.contains("minimum continuation step");
      check(boundedFailure, "Sensing speed fails closed when bounded local IK continuation cannot advance");
      check(wireGuarded.sensingSpeed([0.0], Vec3(0, 0, 1), 0.04, 0.02, 0.0005, 0.08) < safeSpeed,
        "A longer command deadline reduces safe sensing speed");
      check(wireGuarded.sensingSpeed([0.0], Vec3(0, 0, 1), 0.04, 0.02, 0.001) > safeSpeed,
        "A larger calibrated stand-off permits faster sensing");
      var missingReserve = false;
      try wireGuarded.sensingSpeed([0.0], Vec3(0, 0, 1), 0.04, 0.02, 0) catch (_:Exception) missingReserve = true;
      check(missingReserve, "A physical wire cannot invent a sensing stand-off when calibration is absent");
      missingReserve = false;
      try wireGuarded.sensingSpeed([0.0],
        Vec3(0, 0, 1), 0.04, 0.02, 0.000000001) catch (_:Exception) missingReserve = true;
      check(missingReserve, "Calibration smaller than the geometry and IK reserve cannot authorize sensing");
      check(wireGuarded.violation([0.0]) == null, "The CAD wire is initially clear of the fixture");
      check(wireGuarded.violation([0.012]) != null, "Air clearance includes the wire beyond the nozzle");
      check(wireGuarded.violation([0.0135], true) == null,
        "Calibrated near-contact sensing permits the wire to approach without penetration");
      check(wireGuarded.violation([0.0145], true) != null, "Touch sensing cannot authorize wire penetration");
      final wireBrakingHit = wireGuarded.stoppingViolation([0.011], [0.1], 0.02);
      check(wireBrakingHit != null && ((wireBrakingHit.a == "contact sensing wire" && wireBrakingHit.b == "fixture")
        || (wireBrakingHit.b == "contact sensing wire" && wireBrakingHit.a == "fixture")),
        'A rejected deadline brake retains the obstructing CAD bodies: $wireBrakingHit');
      check(!wireGuarded.stoppingClear([0.011], [0.1], 0.02), "Predicted braking also guards the unconsumed wire");
      forbidden = false;
      try wireGuarded.approach(Transform3.from(Vec3(0,
        0, 0.06), Quat.identity()), [0.0], 32) catch (_:Exception) forbidden = true;
      check(forbidden, "Clear approach endpoints cannot hide a wire collision between them");
      forbidden = false;
      try wireGuarded.line(Transform3.from(Vec3(0,
        0, 0.06), Quat.identity()), [0.0], 0.01) catch (_:Exception) forbidden = true;
      check(forbidden, "Compiled straight air motion checks the protruding wire");
      final guarded = ProbeMotionPlanner(arm, planning.compiler, blocked);
      forbidden = false;
      try guarded.observedApproach(Transform3.from(Vec3(0,
        0, 0.03), Quat.identity()), [0.0]) catch (_:Exception) forbidden = true;
      check(forbidden, "Direct preference cannot authorize an intervening fixture collision");
      check(guarded.stoppingClear([0.0], [0.0], 0.02), "A stationary clear probe has a safe braking sweep");
      check(guarded.stoppingClear([0.1000000000000005], [0.0], 0.02),
        "Stationary braking tolerates representation-sized sensor overshoot at a joint limit");
      check(!guarded.stoppingClear([0.1000001], [0.0], 0.02),
        "Stationary braking rejects a measured joint position beyond numerical limit tolerance");
      check(!guarded.stoppingClear([0.008], [0.1], 0.02),
        "A clear current posture can still have an obstructed braking sweep");
      forbidden = false;
      try guarded.approach(Transform3.from(Vec3(0,
        0, 0.03), Quat.identity()), [0.0], 32) catch (_:Exception) forbidden = true;
      check(forbidden, "A clear approach endpoint does not authorize travel through a fixture");
      forbidden = false;
      try guarded.line(Transform3.from(Vec3(0,
        0, 0.03), Quat.identity()), [0.0], 0.01) catch (_:Exception) forbidden = true;
      check(forbidden, "Compiled straight probe motion checks intervening clearance");
    }
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    blueprint.sensors.push(RobotRuntimeSensorBlueprint("torch",
      WeldSensor.KIND,
      {
        frameId: "tip",
        linkId: "tool",
        link: 1,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0]
      }));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("probe", runtime, model.name, ["base", "tool"], ["probe"]);
    final servo = ServoSession(robot, arm);
    final runner = ContactSearchRunner(servo, "torch", Vec3(0, 0, -1), 0.04, 0.005, {
      maxAgeSeconds: 0.02,
      lateralTolerance: 0.002,
      contactOffset: WeldArcModel.TOUCH_TOLERANCE
    });
    final sensing = WeldArcModel(WeldArcConfig(maxCurrentA: 300.0, efficiency: 0.85, wireDiameterMm: 1.2,
      stickoutMm: 15.0));
    var tick = 0;
    var firstTouch = 0.0;
    var touched = false;
    var fastest = 0.0;
    while (tick < 1200 && !runner.stopped) {
      harness.step(Int64.ofInt(tick));
      tick++;
      final snapshot = robot.snapshot();
      final q = snapshot.positions.get(0);
      fastest = Math.max(fastest, Math.abs(snapshot.velocities.get(0)));
      if (!dropFeedback || tick < 20) {
        final gap = noTouch ? 1.0 : Math.max(0.0, q + 0.02);
        final reading = sensing.step(0.01,
          WeldArcInput(arcCommanded: false,
          wireSpeed: 0.0,
          voltageSet: 20.0,
          supplyReady: true,
          tipDistance: gap,
          wireDistance: gap));
        if (reading.touch && !touched) {
          firstTouch = q;
          touched = true;
        }
        runtime.publishSensorFrame("torch",
          WeldSensor.values(reading),
          Int64.ofInt(tick),
          snapshot.sourceTimestampNs,
          snapshot.sourceClockId);
      }
      runner.update();
    }
    check(runner.stopped, "Probe completes braking within a bounded number of ticks");
    check(Math.abs(robot.snapshot().velocities.get(0)) < 1e-5,
      "Search handoff requires observed joint rest before reporting stopped");
    check(fastest > 0.001 && fastest <= 0.0051, "Probe executes bounded inward native motion");
    if (dropFeedback || noTouch) {
      check(!runner.completed() && runner.search.failure != null && runner.search.contact == null,
        "Missing contact or stale feedback fails without a registration point");
      if (dropFeedback) {
        check(robot.snapshot().positions.get(0) > -0.002,
          "Stale feedback stops well before the material");
      }
    } else {
      check(runner.completed() && runner.search.failure == null, 'Executed contact succeeds: ${runner.search.failure}');
      final contact:Vec3 = runner.search.contact ?? throw Exception("Missing contact");
      check(Math.abs(contact.z + 0.02) < 0.00006,
        "Calibrated measured contact recovers the physical plane within one servo period");
      check(Math.abs(contact.z - (firstTouch - WeldArcModel.TOUCH_TOLERANCE)) < 1e-12,
        "Contact is captured at detection rather than at the later braking endpoint");
    }
    for (_ in 0...10) harness.step(Int64.ofInt(tick++));
    check(Math.abs(robot.snapshot().velocities.get(0)) < 1e-6, "The native joint is at rest after probing");
    servo.dispose();
    harness.dispose();
  }
  static function completeProbe(registration:Bool = false, precision:Bool = false):Void {
    final fixture = axis(true);
    final model = fixture.model;
    final arm = fixture.arm;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final channels = {arc: "torch.arc", wireSpeed: "torch.wire", voltage: "torch.voltage"};
    blueprint.addTool(materia.process.tool.WeldChannels(channels.arc, channels.wireSpeed, channels.voltage));
    blueprint.sensors.push(RobotRuntimeSensorBlueprint("torch",
      WeldSensor.KIND,
      {
        frameId: "tip",
        linkId: "tool",
        link: 1,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0]
      }));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("complete-probe", runtime, model.name, ["base", "tool"], ["probe"]);
    final planning = WeldingPlanRunner.planning(arm, 1.0);
    final motion = ManipulatorMotion(robot, planning.compiler, (_) -> null, () -> runtime.pollEvents(), [0]);
    final probe = ContactProbeRunner(motion,
      ProbeMotionPlanner(arm, planning.compiler),
      channels,
      "torch",
      () -> ServoSession(robot, arm));
    final prepared = Transform3.from(Vec3(0, 0, 0.01), arm.tcpPose([0.0]).rotation());
    var requested = ContactProbeRequest(prepared, Vec3(0, 0, -1), 0.04, {
      coarseSpeed: 0.005,
      fineSpeed: 0.0005,
      backoff: 0.002,
      contactOffset: WeldArcModel.TOUCH_TOLERANCE
    });
    if (precision) requested = requested.withPrecision(0.000001, 0.0, ContactProbeRunner.SEARCH_AGE_SECONDS);
    final registrationRunner = ContactRegistrationRunner(probe,
      materia.process
      .perception.ContactRegistrationSequence(materia.process.perception.ContactPoseEnvelope(Transform3.identity(),
      Vec3(0, 0, 0.001),
      Vec3(),
      0.00001), (count,
      _,
      _) -> {
        if (count != 3) throw "No second independent reachable plane";
        return materia.process.perception.ContactRegistrationSequence.ContactRegistrationStage(Vec3(0, 0, 1),
          -0.02,
          [requested, requested, requested]);
      }));
    if (!registration) {
      probe.start(ContactProbeRequest(prepared, Vec3(0, 0, -1), 0.04, {
        coarseSpeed: 0.005,
        fineSpeed: 0.0005,
        backoff: 0.002,
        contactOffset: WeldArcModel.TOUCH_TOLERANCE,
        approachJoints: [0.05]
      }));
      check(probe.failure != null && probe.failure.contains("does not match") && !motion.running,
        "A mismatched prepared joint goal fails before any movement");
      harness.step(Int64.ofInt(0));
      probe.start(ContactProbeRequest(prepared, Vec3(0, 0, -1), 0.2));
      check(probe.failure != null && probe.failure.contains("corridor") && !motion.running,
        "A manual request also proves its executed sensing corridor before movement");
      harness.step(Int64.ofInt(1));
    }
    if (registration) registrationRunner.start();
    else probe.start(requested);
    final sensing = WeldArcModel(WeldArcConfig(maxCurrentA: 300.0, efficiency: 0.85, wireDiameterMm: 1.2,
      stickoutMm: 15.0));
    var tick = 0;
    var safe = true;
    var touchEpisodes = 0;
    var touching = false;
    var fineRangeChecked = false;
    while (tick < 7200 && (registration ? registrationRunner.running() : probe.running())) {
      harness.step(Int64.ofInt(tick++));
      final snapshot = robot.snapshot();
      final on = switch runtime.channelValue(channels.arc) {
        case Digital(value):
          value;
        default:
          true;
      };
      final feed = switch runtime.channelValue(channels.wireSpeed) {
        case Analog(value):
          value;
        default:
          -1.0;
      };
      safe = safe && !on && feed == 0;
      final gap = Math.max(0.0, snapshot.positions.get(0) + 0.02);
      final reading = sensing.step(0.01,
        WeldArcInput(arcCommanded: on, wireSpeed: feed, voltageSet: 20.0, supplyReady: true, tipDistance: gap,
        wireDistance: gap));
      if (reading.touch && !touching) touchEpisodes++;
      touching = reading.touch;
      runtime.publishSensorFrame("torch",
        WeldSensor.values(reading),
        Int64.ofInt(tick),
        snapshot.sourceTimestampNs,
        snapshot.sourceClockId);
      if (registration) registrationRunner.update(0.01);
      else probe.update(0.01);
      if (!registration && !fineRangeChecked && '${probe.phase}' == "Fine") {
        final fine = probe.search;
        check(fine != null && Math.abs(fine.search.distance - requested.backoff) < 1e-12,
          "Fine search reaches the corrected material point without adding the calibrated contact offset twice");
        fineRangeChecked = true;
      }
    }
    if (registration) {
      check(!registrationRunner.running() && !registrationRunner.completed() && registrationRunner.workFrame == null
        && registrationRunner.failure == "No second independent reachable plane",
        "Unreachable later registration stage fails without a work frame");
      check(touchEpisodes == 6, "Three registration contacts each execute coarse and fine touch episodes");
      check(safe && Math.abs(robot.snapshot().velocities.get(0)) < 1e-5,
        "Registration failure leaves arc and wire off and the observed arm at rest");
      harness.dispose();
      return;
    }
    check(probe.completed() && probe.failure == null,
      'The complete checked/refined probe succeeds: ${probe.failure}, tick=$tick, q=${robot.snapshot().positions.get(0)}, contacts=$touchEpisodes');
    check(fineRangeChecked, "Fine contact refinement executes with its bounded material distance");
    final point:Vec3 = probe.contact ?? throw Exception("Missing contact point");
    check(point != null && Math.abs(point.z + 0.02) < 0.000006,
      "Fine probing improves the calibrated observation to within 6 micrometres");
    if (precision) {
      check(Math.abs(point.z + 0.02) <= 0.000001,
        "A precision-limited native probe meets its micrometre contact budget after a shortened coarse backoff");
    }
    check(touchEpisodes == 2, "The executed probe withdraws and measures a fresh second contact");
    check(safe, "Arc and wire remain off throughout approach, sensing, refinement and retreat");
    check(Math.abs(robot.snapshot().positions.get(0) - 0.01) < 0.0001,
      "Completed probing returns to the prepared air pose");
    check(Math.abs(robot.snapshot().velocities.get(0)) < 1e-5, "Completed retreat leaves the joint at rest");
    harness.dispose();
  }
  static function sixAxisPreparation():Void {
    final fixture = ArmFixture.arm();
    final planning = WeldingPlanRunner.planning(fixture.arm, 1.0);
    final prepared = materia.process.ProbePosePlanner(ProbeMotionPlanner(fixture.arm, planning.compiler));
    final start = [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0];
    for (normal in [Vec3(0, 0, 1), Vec3(0, 1, 0), Vec3(1, 0, 0)]) {
      final request = prepared.prepare(Vec3(0.35, 0.2, 0.15), normal, 0.02, start, 0.0005);
      check(request.approach.rotation().rotate(Vec3(0, 0, 1)).sub(normal.scale(-1)).norm() < 1e-8,
        "Six-axis preparation aligns the wire with each independent CAD normal");
      final speed = prepared.motion.sensingSpeed(request.approachJoints ?? throw Exception("Missing approach joints"),
        request.direction,
        request.distance,
        0.01,
        request.contactOffset);
      check(speed > 0 && speed <= 0.01, "Each checked six-axis sensing branch has a positive bounded stopping speed");
      final move =
        prepared.motion.approachJoints(request.approachJoints ?? throw Exception("Missing approach joints"), start);
      check(fixture.arm.tcpPose(move.endJoints).translation().sub(request.approach.translation()).norm() < 0.0001,
        "Six-axis checked approach reaches the prepared uncertain contact pose");
      final near = move.endJoints.copy();
      near[0] += 0.001;
      final returned = prepared.motion.retreat(request.approach, near, 0.01, move.endJoints);
      for (joint in 0...move.endJoints.length) {
        check(Math.abs(returned.endJoints[joint] - move.endJoints[joint]) < 1e-8,
          "Retreat restores the original checked joint configuration after Cartesian withdrawal");
      }
    }
  }
  static function resetEpochs():Void {
    for (mode in 0...3) resetEpoch(mode);
  }
  static function resetEpoch(mode:Int):Void {
    final fixture = axis(true);
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final channels = {arc: "torch.arc", wireSpeed: "torch.wire", voltage: "torch.voltage"};
    blueprint.addTool(materia.process.tool.WeldChannels(channels.arc, channels.wireSpeed, channels.voltage));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("reset-probe", runtime, fixture.model.name, ["base", "tool"], ["probe"]);
    if (mode == 0) {
      final servo = ServoSession(robot, fixture.arm);
      final search = ContactSearchRunner(servo, "torch", Vec3(0, 0, -1), 0.04, 0.005);
      harness.resetRobot(0);
      var rejected = false;
      try search.update() catch (error:Exception) rejected = '$error'.contains("changed epoch");
      check(rejected && search.search.contact == null, "Search aborts a reset even when numeric joint time repeats");
      servo.dispose();
      harness.dispose();
      return;
    }
    final planning = WeldingPlanRunner.planning(fixture.arm, 1.0);
    final clear = CollisionFixture(fixture.arm, [0.0]).clearance();
    final stow = WeldStowPlanner.plan(fixture.arm, planning.compiler, clear, [0.03], [0.0]);
    check(stow.ops.length == 1 && switch stow.ops[0] {
      case materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(goal), _, _):
        Math.abs(goal[0]) < 1e-12;
      case _:
        false;
    }, "Live weld stow compiles a checked return from the measured configuration to CAD ready");
    final motion = ManipulatorMotion(robot, planning.compiler, (_) -> null, () -> runtime.pollEvents(), [0]);
    final probe = ContactProbeRunner(motion,
      ProbeMotionPlanner(fixture.arm, planning.compiler),
      channels,
      "torch",
      () -> ServoSession(robot, fixture.arm));
    final requested = ContactProbeRequest(Transform3.from(Vec3(0, 0, 0.01),
      fixture.arm.tcpPose([0.0]).rotation()),
      Vec3(0, 0, -1),
      0.04);
    if (mode == 1) {
      probe.start(requested);
      check(probe.failure == null, 'Reset test starts a valid probe: ${probe.failure}');
      harness.resetRobot(0);
      probe.update(0.01);
      check(probe.failure != null && probe.failure.contains("changed epoch") && probe.contact == null,
        "Probe rejects a reset across buffered approach/refinement/retreat ownership");
      harness.dispose();
      return;
    }
    final registration = ContactRegistrationRunner(probe,
      materia.process
      .perception.ContactRegistrationSequence(materia.process.perception.ContactPoseEnvelope(Transform3.identity(),
      Vec3(0, 0, 0.001), Vec3(), 0.00001),
      (_, _, _) -> materia.process.perception.ContactRegistrationSequence.ContactRegistrationStage(Vec3(0, 0, 1),
      0,
      [requested, requested, requested])));
    registration.start();
    check(registration.failure == null, 'Reset test starts a valid registration: ${registration.failure}');
    harness.resetRobot(0);
    registration.update(0.01);
    check(registration.failure == "Contact registration joint clock changed epoch" && registration.workFrame == null,
      'Registration never combines contact points across endpoint reset epochs: ${registration.failure}');
    harness.dispose();
  }
  public static function main():Void {
    fiveAxisPreparation();
    checkedJointRetreatFallback();
    run(false, false);
    run(true, false);
    run(false, true);
    completeProbe();
    completeProbe(true);
    completeProbe(false, true);
    registrationReturnsToStart();
    registrationReturnsToStart(false, true);
    registrationReturnsToStart(true, true);
    sixAxisPreparation();
    resetEpochs();
    println('Contact search native motion: $checks assertions passed');
  }

  static function registrationReturnsToStart(neverSettles:Bool = false, explicitReturn:Bool = false):Void {
    final fixture = axis();
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final channels = {arc: "torch.arc", wireSpeed: "torch.wire", voltage: "torch.voltage"};
    blueprint.addTool(materia.process.tool.WeldChannels(channels.arc, channels.wireSpeed, channels.voltage));
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SettlingRegistrationRobot("registration-return", runtime, fixture.model.name, ["base", "tool"],
      ["probe"]);
    final planning = WeldingPlanRunner.planning(fixture.arm, 1.0);
    final motion = ManipulatorMotion(robot, planning.compiler, (_) -> null, () -> runtime.pollEvents(), [0]);
    final probe = RegistrationReturnProbe(motion,
      ProbeMotionPlanner(fixture.arm, planning.compiler),
      channels,
      "torch",
      () -> ServoSession(robot, fixture.arm));
    final points = [
      Vec3(-0.1, -0.1, 0),
      Vec3(0.1, -0.1, 0),
      Vec3(0.1, 0.1, 0),
      Vec3(-0.1, 0.02, 0.05),
      Vec3(0.1, 0.02, 0.05),
      Vec3(0.04, -0.04, 0.05)
    ];
    final normals = [Vec3(0, 0, 1), Vec3(0, 1, 0), Vec3(1, 0, 0)];
    final selectionStarts:Array<Float> = [];
    final sequence =
      materia.process
      .perception.ContactRegistrationSequence(materia.process.perception.ContactPoseEnvelope(Transform3.identity(),
      Vec3(0.1, 0.1, 0.1),
      Vec3(0.1, 0.1, 0.1),
      0.00001), (count,
      _,
      _) -> {
        selectionStarts.push(robot.snapshot().positions.get(0));
        final first = if (count == 3) 0 else if (count == 2) 3 else 5;
        final normal = normals[3 - count];
        return materia.process.perception.ContactRegistrationSequence.ContactRegistrationStage(normal,
          normal.dot(points[first]),
          [for (index in first...first + count) ContactProbeRequest(Transform3.from(points[index], Quat.identity()),
          Vec3(0, 0, -1),
          0.1)],
          if (count == 2) [0.03] else if (count == 1 && explicitReturn) [0.02] else null);
      });
    final registration = ContactRegistrationRunner(probe, sequence);
    final initial = robot.snapshot().positions.get(0);
    registration.start();
    var tick = 0;
    var injected = 0;
    while (registration.running() && tick < 12000) {
      harness.step(Int64.ofInt(tick++));
      robot.settlingVelocity = null;
      if (((registration.returning && registration.acceptedFrame != null)
        || (!registration.betweenStages && probe.requests == 6 && probe.completed())) && (neverSettles || injected < 3))
        {
        robot.settlingVelocity = 0.001;
        if (!robot.snapshot().trajectoryActive) injected++;
      }
      registration.update(0.01);
      if (robot.settlingVelocity != null) {
        check(!registration.completed() && registration.workFrame == null,
          "Registration cannot publish a work frame while its final return is still physically settling");
      }
    }
    if (neverSettles) {
      check(registration.failure == "Contact registration return did not reach observed rest"
        && registration.workFrame == null,
        'An unsettled registration return fails within its source-clock bound: ${registration.failure}');
      check(injected >= 3 && injected < 250, "Final return settling cannot wait indefinitely");
      harness.dispose();
      return;
    }
    check(injected == 3, "Final registration handoff waits for all transient velocity observations");
    check(registration.completed() && registration.failure == null && registration.workFrame != null,
      'Accepted registration completes only after returning to its start: ${registration.failure}');
    check(probe.requests == 6, "Registration executes all 3–2–1 contacts before restoring the arm");
    check(selectionStarts.length == 3 && Math.abs(selectionStarts[0]) < 1e-9
      && Math.abs(selectionStarts[1] - 0.03) < 0.005 && Math.abs(selectionStarts[2] - 0.03) < 0.005,
      "Each next plane is selected from completed measurements before moving to its selected entry");
    check(probe.starts.length == 6 && Math.abs(probe.starts[0]) < 0.005
      && Math.abs(probe.starts[3] - 0.03) < 0.005 && Math.abs(probe.starts[5] - (explicitReturn ? 0.02 : 0.0)) < 0.005,
      "Probes begin only after their checked stage entry, including return to the saved start");
    check(Math.abs(robot.snapshot().positions.get(0) - initial) < 0.005
      && Math.abs(robot.snapshot().velocities.get(0)) < 1e-5,
      "Accepted contact registration restores the measured starting posture at rest");
    harness.dispose();
  }

  static function fiveAxisPreparation():Void {
    final model = RobotModel("five-axis-probe");
    final links = [for (i in 0...6) model.addLink(Link('link-$i'))];
    final axes = [[1.0, 0, 0], [0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 1], [0.0, 1, 0]];
    for (i in 0...5) {
      final joint = model.addJoint(Joint('joint-$i',
        i < 3 ? JointType.Prismatic : JointType.Revolute,
        links[i],
        links[i + 1]));
      joint.axis = axes[i];
      joint.limits.lower = i < 3 ? -1.0 : -Math.PI;
      joint.limits.upper = i < 3 ? 1.0 : Math.PI;
      joint.limits.velocity = 0.5;
      joint.limits.maxAcceleration = 1.0;
    }
    final flange = model.addFrame(Frame("tip", links[5]));
    final arm = Manipulator(model, links[0].id, flange.id);
    final planning = WeldingPlanRunner.planning(arm, 1.0);
    final source = planning.compiler;
    final solver = ObservedProbeSolver(arm);
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      source.limits,
      source.frameId,
      {
        maxVelocity: source.maxVelocity,
        maxAcceleration: source.maxAcceleration,
        maxJerk: source.maxJerk,
        jerkProvenance: source.jerkProvenance,
        startTolerances: source.startTolerances
      },
      {
        timing: source.timing,
        cartesianResolution: source.cartesianResolution,
        maxJointJump: source.maxJointJump,
        positionTolerance: source.positionTolerance,
        orientationTolerance: source.orientationTolerance,
        ikTolerance: source.ikTolerance,
        perJointMaxJump: source.perJointMaxJump
      });
    compiler.planCheck = source.planCheck;
    final motion = ProbeMotionPlanner(arm, compiler);
    final preparation = materia.process.ProbePosePlanner(motion);
    final point = Vec3(0.2, 0.1, 0.05);
    final outward = Vec3(1, 1, -1).normalized();
    final start = [0.0, 0, 0, 0, 0];
    check(preparation.hasClearObservedApproachConfiguration(point, outward, 0.01, start),
      "Five-axis contact screening constrains the wire axis without requiring independent tool spin");
    final prepared = preparation.prepareObserved(point, outward, 0.01, start, 0.0005, {airMargin: 0.003, rolls: 1});
    check(solver.discoveries == 0, "Five-axis preparation uses observed continuation only");
    final actual = arm.tcpPose(prepared.approachJoints ?? throw Exception("Missing approach joints"));
    check(actual.rotation().rotate(Vec3(0, 0, 1)).dot(outward.scale(-1))
      >= Math.cos(compiler.ikTolerance.orientation),
      "Selected roll retains the inward wire axis tolerance");
    check(actual.translation().sub(prepared.approach.translation()).norm() < 1e-9
      && actual.rotation().angularDistance(prepared.approach.rotation()) < 1e-9,
      "Preparation locks the actual checked pose for execution");
    final spin = actual.rotation().multiply(Quat.fromAxisAngle(Vec3(0, 0, 1), 0.3));
    final fixed = Transform3(actual.translation().x,
      actual.translation().y,
      actual.translation().z,
      spin.x,
      spin.y,
      spin.z,
      spin.w);
    check(solver.solvePose(fixed, prepared.approachJoints ?? throw Exception("Missing approach joints"),
      compiler.ikTolerance) == null,
      "An unreachable independent spin does not invalidate the reachable contact-axis task");
    final replay = motion.approachJoints(prepared.approachJoints ?? throw Exception("Missing approach joints"),
      start);
    check(motion.corridorReachable(replay.endJoints, outward.scale(-1), prepared.distance),
      "The locked five-axis goal retains a fully checked sensing corridor");
  }

  static function checkedJointRetreatFallback():Void {
    final fixture = axis();
    final planning = WeldingPlanRunner.planning(fixture.arm, 1.0);
    final source = planning.compiler;
    final solver = RetreatProbeSolver(fixture.arm);
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      source.limits,
      source.frameId,
      {
        maxVelocity: source.maxVelocity,
        maxAcceleration: source.maxAcceleration,
        maxJerk: source.maxJerk,
        jerkProvenance: source.jerkProvenance,
        startTolerances: source.startTolerances
      },
      {
        timing: source.timing,
        cartesianResolution: source.cartesianResolution,
        maxJointJump: source.maxJointJump,
        positionTolerance: source.positionTolerance,
        orientationTolerance: source.orientationTolerance,
        ikTolerance: source.ikTolerance,
        perJointMaxJump: source.perJointMaxJump
      });
    final planner = ProbeMotionPlanner(fixture.arm, compiler);
    final goal = [0.01];
    final contact = [0.02];
    final returned = planner.retreat(fixture.arm.tcpPose(goal), contact, 0.01, goal);
    check(returned.program.ops.length == 1 && switch returned.program.ops[0] {
      case materia.motion.program.MotionOp.MoveJ(_, _, _):
        true;
      case _:
        false;
    }, "A checked joint retreat replaces a Cartesian path that the solver cannot compile");
    check(Math.abs(returned.endJoints[0] - goal[0]) < 5e-5,
      "The fallback restores the checked air configuration after sweeping the contact-aware joint path");
  }
}

/** Report a physical settling interval while preserving the endpoint's idle
 * state and all other immutable feedback. No plant pose enters registration. */
private class SettlingRegistrationRobot extends SimulatedRobot {
  public var settlingVelocity:Null<Float> = null;

  override public function snapshot():materia.robot.core.RobotSnapshot {
    final s = super.snapshot();
    final speed = settlingVelocity;
    if (speed == null) return s;
    final velocities = s.velocities.toArray();
    velocities[0] = speed;
    return materia.robot.core.RobotSnapshot(s.id, s.sourceSequence, s.sourceTimestampNs, {
      positions: s.positions.toArray(),
      velocities: velocities,
      efforts: s.efforts.toArray(),
      setpointPositions: s.setpointPositions.toArray()
    }, s.mode, s.faultCode, {
      receivedTimestampNs: s.receivedTimestampNs,
      sensors: s.sensors.toArray(),
      sourceClockId: s.sourceClockId,
      receivedClockId: s.receivedClockId,
      safety: s.safety,
      trajectoryQueueDepth: s.trajectoryQueueDepth,
      trajectoryActive: s.trajectoryActive,
      trajectoryTimeNs: s.trajectoryTimeNs,
      trajectoryDurationNs: s.trajectoryDurationNs,
      trajectoryTag: s.trajectoryTag,
      trajectoryTagTimeNs: s.trajectoryTagTimeNs,
      sessionState: s.sessionState,
      activePlanId: s.activePlanId,
      committedUntilNs: s.committedUntilNs,
      queueEndTimeNs: s.queueEndTimeNs,
      streamSequences: s.streamSequences
    });
  }
}

private class ObservedProbeSolver extends materia.motion.robot.ManipulatorKinematics {
  public var discoveries:Int = 0;
  public function new(arm:Manipulator) {
    super(arm, 1e-8);
    preferTargetOrientation = true;
  }
  override public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:materia.motion.kinematics.IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Array<Array<Float>> {
    discoveries++;
    return super.sampleCandidates(target, maxCount, tolerance, freedom);
  }
}

private class StandoffObstacleProbePlanner extends ProbeMotionPlanner {
  public function new(arm:Manipulator, compiler:materia.motion.robot.ProgramCompiler, final blockedZ:Float) {
    super(arm, compiler);
  }
  override public function violation(q:Array<Float>,
      contact:Bool = false):Null<materia.robot.manipulation.ClearanceViolation> {
    return q.length == 1 && Math.abs(q[0] - blockedZ) < 0.00015 ? {
      a: "probe", b: "fixture", distance: 0.0, required: 0.003
    }
      : null;
  }
  override public function observedApproachJoints(goal:Array<Float>,
      start:Array<Float>):materia.process.ProbeMotionPlanner.CheckedProbeMove {
    if (violation(goal) != null) throw "Probe approach goal is blocked by the fixture";
    final move = materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(goal),
      materia.motion.MotionOptions(),
      materia.motion.program.Blend.ExactStop);
    return materia.process.ProbeMotionPlanner.CheckedProbeMove(materia.motion.program.MotionProgram([move]), goal);
  }
  override public function corridorReachable(start:Array<Float>, direction:Vec3, distance:Float):Bool return true;
}

private class RetreatProbeSolver extends materia.motion.robot.ManipulatorKinematics {
  public function new(arm:Manipulator) {
    super(arm);
  }
  override public function solvePathWithRates(request:materia.motion.kinematics.PathRequest):materia.motion
    .kinematics.PathSolution return materia.motion.kinematics.PathSolution([for (_ in request.poses)
    null]);
}

private class StepLimitedProbeSolver extends materia.motion.robot.ManipulatorKinematics {
  public private(set) var largestRequest:Float = 0.0;
  public private(set) var largestAcceptedStep:Float = 0.0;
  public function new(final arm:Manipulator, final maximumStep:Float) {
    super(arm, 1e-8);
  }
  override public function solvePose(target:Transform3,
      seed:Array<Float>,
      tolerance:materia.motion.kinematics.IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Null<Array<Float>> {
    final current = arm.tcpPose(seed).translation();
    final requested = Vec3(target.x, target.y, target.z).sub(current).norm();
    largestRequest = Math.max(largestRequest, requested);
    if (requested > maximumStep + 1e-12) return null;
    largestAcceptedStep = Math.max(largestAcceptedStep, requested);
    return super.solvePose(target, seed, tolerance, freedom);
  }
}

@:access(materia.process.ContactProbeRunner) private class RegistrationReturnProbe extends ContactProbeRunner {
  public private(set) var requests:Int = 0;
  public final starts:Array<Float> = [];
  var fakeRunning = false;
  var fakeCompleted = false;
  var measured:Null<Vec3> = null;

  public function new(motion:ManipulatorMotion,
      planner:ProbeMotionPlanner,
      channels:materia.process.WelderProcessDevice.WelderChannels,
      sensor:String,
      makeServo:() -> ServoSession) {
    super(motion, planner, channels, sensor, makeServo);
  }

  function recordMeasurement(point:Null<Vec3>):Void {
    contact = point;
    if (point == null) {
      contactMeasurement = null;
      return;
    }
    final snapshot = motion.robot.snapshot();
    final stamp = snapshot.sourceTimestampNs + Int64.ofInt(requests);
    contactMeasurement = materia.process.perception.ContactMeasurement({
      sensorId: sensor,
      sensorFrame: sensor,
      sensorKind: sensorKind,
      coordinateFrame: coordinateFrame,
      sequence: Int64.ofInt(requests),
      sourceTimestampNs: stamp,
      sourceClockId: snapshot.sourceClockId,
      jointTimestampNs: stamp,
      clockErrorNs: Int64.ofInt(0),
      point: point,
      uncertaintyMeters: 0.000001
    });
  }

  override public function start(request:ContactProbeRequest):Void {
    if (fakeRunning) throw "Fake registration probe is already running";
    starts.push(motion.robot.snapshot().positions.get(0));
    requests++;
    measured = request.approach.translation();
    recordMeasurement(null);
    failure = null;
    fakeCompleted = false;
    if (requests == 1) {
      motion.reset();
      motion.run(materia.motion.program.MotionProgram([materia.motion
        .program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget([0.03]),
        materia.motion.MotionOptions(),
        materia.motion.program.Blend.ExactStop)]));
      fakeRunning = true;
    } else {
      recordMeasurement(measured);
      fakeCompleted = true;
    }
  }

  override public function update(dt:Float):Void {
    if (!fakeRunning) return;
    motion.update(dt);
    if (motion.failure != null) {
      failure = motion.failure;
      fakeRunning = false;
    } else if (motion.completed) {
      recordMeasurement(measured);
      fakeRunning = false;
      fakeCompleted = true;
    }
  }

  override public function running():Bool return fakeRunning;
  override public function completed():Bool return fakeCompleted;

  override public function cancel():Void {
    fakeRunning = false;
    fakeCompleted = false;
    try motion.abort() catch (_:Exception) {}
  }
}
