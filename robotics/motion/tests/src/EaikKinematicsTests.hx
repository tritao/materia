import RobotKitRuntime;
import materia.motion.MotionOptions;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.EaikKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.JointTarget;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Vec3;
import std.Int64;

/** The EAIK closed-form inverse of general six-axis arms. */
class EaikKinematicsTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testEaikKinematics():Void {
    final labels = [
      "front/up/no-flip",
      "front/down/no-flip",
      "back/up/no-flip",
      "back/down/no-flip",
      "front/up/flip",
      "front/down/flip",
      "back/up/flip",
      "back/down/flip"
    ];
    for (slot in 0...8) {
      final configuration = materia.motion.kinematics.SixAxisConfiguration.of("EAIK", slot, [0, 0, 0, 0, 0, 0]);
      check(configuration.label() == labels[slot] + " turns=[0,0,0,0,0,0]",
        "OPW slots have explicit controller-style conventions");
    }
    final counted = materia.motion.kinematics.SixAxisConfiguration.of("EAIK",
      0,
      [-2 * Math.PI - 0.1, -Math.PI, Math.PI, 2 * Math.PI + 0.1, 0, 4 * Math.PI + 0.2]);
    final countedTurns = counted.turns;
    check(countedTurns != null && "[" + countedTurns.join(",") + "]" == "[-1,0,1,1,0,2]",
      "physical turn counts use the half-open principal interval");
    check(materia.motion.kinematics.SixAxisConfiguration("front", "up", "no-flip").accepts(counted),
      "geometric pins leave physical turns free");
    check(!materia.motion.kinematics.SixAxisConfiguration("front", "up", "no-flip",
      [0, 0, 0, 0, 0, 0]).accepts(counted),
      "turn pins reject a different periodic lift");

    final model = RobotModel("opw-abb-test");
    final links = [for (index in 0...7) model.addLink(Link('opw-link-$index'))];
    final positions = [
      [0.0, 0.0, 0.0],
      [0.1, 0.0, 0.615],
      [0.0, 0.0, 0.705],
      [-0.135, 0.0, 0.755],
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    for (index in 0...6) {
      final joint = model.addJoint(Joint('opw-joint-$index', JointType.Revolute, links[index], links[index + 1]));
      joint.parentFramePosition = positions[index];
      joint.axis = axes[index];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
    }
    final flange = model.addFrame(Frame("opw-flange", links[6]));
    flange.position = [0.0, 0.0, 0.085];
    final arm = Manipulator(model, links[0].id, flange.id);
    final manipulator = arm;
    final solver = EaikKinematics(manipulator);
    for (pole in [0.0, Math.PI]) {
      final seed = [0.2, -0.3, 0.4, 0.5, pole, 0.7];
      final before = arm.numericSolveCount();
      final request = PathRequest([0.0],
        [solver.forward(seed)],
        seed,
        IkTolerance(1e-6, 1e-6),
        [for (_ in seed) 0.5],
        [for (_ in seed) 1.0]);
      final problem = materia.motion.robot.CandidateProblem(arm, request);
      check(problem.family == "EAIK" && problem.samples[0].candidates.length == 1,
        "OPW wrist-pole path retains its pinned start");
      if (problem.samples[0].candidates.length == 1) {
        final candidate = problem.samples[0].candidates[0];
        check(candidate.singular != 0, "OPW pinned wrist-pole candidate reports singularity");
        for (joint in 0...6) near(candidate.q[joint], seed[joint], "OPW singular pinned joints remain exact", 1e-12);
      }
      check(arm.numericSolveCount() == before, "OPW wrist-pole pinning uses no numeric IK");
    }
    // Through the interface: type tests work, and the solver runs its own (analytic) path search.
    {
      final general:KinematicsSolver = solver;
      check((general is EaikKinematics) && !(general is ManipulatorKinematics),
        "an OPW solver is recognised through the KinematicsSolver interface");
      final q0 = [0.2, -0.3, 0.4, 0.5, -0.6, 0.7];
      final path = general.solvePath(PathRequest([0.0],
        [general.forward(q0)],
        q0,
        IkTolerance(),
        [for (_ in 0...6) 0.5],
        [for (_ in 0...6) 1.0]));
      check(path.length == 1, "an OPW solver searches its own paths through the interface");
    }
    final q = [0.2, -0.3, 0.4, 0.5, -0.6, 0.7];
    final reference = ManipulatorKinematics(manipulator).forward(q);
    final actual = solver.forward(q);
    near(actual.x, reference.x, "OPW forward agrees with RobotKit X", 1e-9);
    near(actual.y, reference.y, "OPW forward agrees with RobotKit Y", 1e-9);
    near(actual.z, reference.z, "OPW forward agrees with RobotKit Z", 1e-9);
    final candidates = solver.sampleCandidates(reference, 8, IkTolerance(), null);
    var found = false;
    for (candidate in candidates) {
      var error = 0.0;
      for (index in 0...6) error += Math.abs(candidate[index] - q[index]);
      if (error < 1e-8) found = true;
    }
    check(found, "OPW analytic candidates include the authored joint pose");
    final next = q.copy();
    next[0] += 0.04;
    final chosen = solver.solvePath(PathRequest([0.0, 0.04],
      [solver.forward(q), solver.forward(next)],
      q,
      IkTolerance(),
      [for (_ in 0...6) 0.5],
      [for (_ in 0...6) 1.0]));
    final second = chosen[1];
    if (second == null) throw "structured ladder returned no second sample";
    near(second[0], next[0], "structured ladder selects OPW branches natively across a path", 1e-6);
    var disconnected = "";
    try solver.solvePath(PathRequest([0.0, 0.04],
      [solver.forward(q), solver.forward(next)],
      q,
      IkTolerance(),
      [for (_ in 0...6) 1e-6],
      [for (_ in 0...6) 1.0])) catch (error:Exception) disconnected = '$error';
    check(disconnected.contains("sample 1") && disconnected.contains("0.04"),
      "OPW structured selection reports the first disconnected sample and distance");
    final limits = ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02
      });
    check((compiler.jointPathPlanner is materia.motion.robot.StructuredJointPathPlanner),
      "standalone OPW compiler selects the structured planner by default");
    final program = MotionProgram([MotionOp.MoveL(solver.forward(next), "work", 0.1, Blend.ExactStop)]);
    final compiled = compiler.compile(program, q, Int64.ofInt(901));
    check(compiled.blocks[0].plans.length == 1, "OPW arm path compiles through the shared ProgramCompiler");
    compiled.dispose();
    final workerCompiler = compiler.forWorker();
    check(workerCompiler.jointPathPlanner != compiler.jointPathPlanner,
      "OPW worker receives its own structured planner");
    final workerPlan = workerCompiler.compile(program, q, Int64.ofInt(902));
    check(workerPlan.blocks[0].plans.length == 1, "OPW worker compiles through structured path refinement");
    workerPlan.dispose();
    function published(name:String, values:Array<Float>, offsets:Array<Float>, signs:Array<Int>):Void {
      final fixture = RobotModel(name);
      final parts = [for (index in 0...7) fixture.addLink(Link('$name-$index'))];
      final origins = [
        [0.0, 0.0, 0.0],
        [values[0], values[2], values[3]],
        [0.0, 0.0, values[4]],
        [values[1], 0.0, values[5]],
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0]
      ];
      for (index in 0...6) {
        final direction = index == 0 || index == 3 || index == 5 ? Vec3(0.0, 0.0, 1.0) : Vec3(0.0, 1.0, 0.0);
        final joint = fixture.addJoint(Joint('$name-joint-$index',
          JointType.Revolute, parts[index], parts[index + 1]));
        joint.parentFramePosition = origins[index];
        joint.parentFrameRotation = Quat.fromAxisAngle(direction, -offsets[index]).toArray();
        joint.axis = direction.scale(signs[index]).toArray();
        joint.limits.lower = -2.0 * Math.PI;
        joint.limits.upper = 2.0 * Math.PI;
      }
      final tool = fixture.addFrame(Frame('$name-flange', parts[6]));
      tool.position = [0.0, 0.0, values[6]];
      final fixtureArm = Manipulator(fixture, parts[0].id, tool.id);
      final robot = fixtureArm;
      final analytic = EaikKinematics(robot);
      final probe = [0.17, -0.24, 0.32, -0.41, 0.53, -0.68];
      final expected = ManipulatorKinematics(robot).forward(probe);
      final probeActual = analytic.forward(probe);
      near(probeActual.x, expected.x, '$name FK X', 1e-9);
      near(probeActual.y, expected.y, '$name FK Y', 1e-9);
      near(probeActual.z, expected.z, '$name FK Z', 1e-9);
    }
    published("ABB IRB2400",
      [0.1, -0.135, 0.0, 0.615, 0.705, 0.755, 0.085],
      [0.0, 0.0, -Math.PI * 0.5, 0.0, 0.0, 0.0],
      [1, 1, 1, 1, 1, 1]);
    published("KUKA KR6",
      [0.025, -0.035, 0.0, 0.4, 0.315, 0.365, 0.08],
      [0.0, -Math.PI * 0.5, 0.0, 0.0, 0.0, 0.0],
      [-1, 1, 1, -1, 1, -1]);
    published("Fanuc R2000",
      [0.72, -0.225, 0.0, 0.6, 1.075, 1.28, 0.235],
      [0.0, 0.0, -Math.PI * 0.5, 0.0, 0.0, 0.0],
      [1, 1, 1, 1, 1, 1]);
    published("Stäubli TX40",
      [0.0, 0.0, 0.035, 0.32, 0.225, 0.225, 0.065],
      [0.0, 0.0, -Math.PI * 0.5, 0.0, 0.0, 0.0],
      [1, 1, 1, 1, 1, 1]);
    // Equivalent joint frames with displaced axis origins and a placed q=0:
    // extraction must use axis lines rather than a particular frame convention.
    final placedOffsets = [0.2, 0.4, -0.7, 0.3, 0.6, -0.2];
    for (index in 0...6) {
      final joint = model.joints[index];
      final axis = Vec3.fromArray(joint.axis);
      final shift = axis.scale(0.013);
      joint.parentFramePosition = Vec3.fromArray(joint.parentFramePosition).add(shift).toArray();
      joint.childFramePosition = shift.toArray();
      final rotation = Quat.fromAxisAngle(axis, placedOffsets[index]);
      joint.parentFrameRotation = [rotation.x, rotation.y, rotation.z, rotation.w];
    }
    final placedArm = Manipulator(model, links[0].id, flange.id);
    final placed = EaikKinematics(placedArm);
    for (sample in 0...30) {
      final sampleQ = [for (joint in 0...6) 1.5 * Math.sin((sample + 1) * (joint + 1))];
      final target = ManipulatorKinematics(placedArm).forward(sampleQ);
      final solved = placed.solvePose(target, sampleQ, IkTolerance(1e-6, 1e-6));
      check(solved != null, "placed OPW frame convention has an inverse branch");
      final answer:Array<Float> = solved ?? throw Exception("Missing IK solution");
      for (joint in 0...6) near(answer[joint], sampleQ[joint], "placed OPW retains original branch", 1e-5);
    }
    final bad = buildContractArmFixture();
    model.joints[5].limits.lower = -4 * Math.PI;
    model.joints[5].limits.upper = 4 * Math.PI;
    final wrappedArm = Manipulator(model, links[0].id, flange.id);
    final wrappedAnalytic = EaikKinematics(wrappedArm);
    final shared:materia.motion.robot.AnalyticIk = wrappedAnalytic;
    final wrappedQ = [0.2, -0.3, 0.4, -0.5, 0.6, 3 * Math.PI + 0.2];
    final wrappedTarget = ManipulatorKinematics(wrappedArm).forward(wrappedQ);
    var foundOriginal = false;
    var originalConfiguration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
    for (branch in shared.branches(wrappedTarget, wrappedQ)) {
      check(branch.branch >= 0 && branch.branch < 8, "OPW shared interface preserves native branch identity");
      var same = true;
      for (joint in 0...6) same = same && Math.abs(branch.q[joint] - wrappedQ[joint]) < 1e-5;
      check(branch.configuration != null, "OPW branches carry a six-axis label");
      if (same) originalConfiguration = branch.configuration;
      foundOriginal = foundOriginal || same;
    }
    final pin:materia.motion.kinematics.SixAxisConfiguration = originalConfiguration ?? throw Exception("Missing pin");
    final pinRequest = PathRequest([0.0, 1.0],
      [wrappedTarget, wrappedTarget],
      wrappedQ,
      IkTolerance(1e-6, 1e-6),
      [for (_ in wrappedQ) 7.0],
      [for (_ in wrappedQ) 1.0]);
    final pinned = materia.motion.robot.CandidateProblem(wrappedArm,
      pinRequest,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true, {configuration: pin}));
    for (layer in pinned.samples) {
      check(layer.candidates.length > 0, "configuration-pinned ladder retains the authored branch");
      for (candidate in layer.candidates) {
        check(pin.accepts(candidate.configuration),
          "every pinned candidate preserves branch and turn labels");
      }
    }
    final pinnedSelection = materia.motion.robot.StructuredLadder.search(pinned);
    check(pinnedSelection.diagnostic == null, "configuration-pinned ladder selects a complete route");
    final pinnedRefiner = materia.motion.robot.AnalyticPathRefiner(wrappedArm, pinned, pinnedSelection);
    // Seed the same geometric branch on a different legal wrist revolution.
    // Refinement must honor the authored turn constraint rather than proximity.
    final otherTurn = wrappedQ.copy();
    otherTurn[5] -= 2 * Math.PI;
    final refinedPin = pinnedRefiner.sample(0.5, wrappedTarget, OrientationPolicy.Fixed, otherTurn);
    check(pin.accepts(refinedPin.configuration), "refinement re-solves preserve the hard configuration pin");
    near(refinedPin.q[5], wrappedQ[5], "refinement rejects the nearer unpinned wrist revolution", 1e-5);
    final pinnedCompiler = ProgramCompiler(wrappedAnalytic,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final nextPinned = wrappedQ.copy();
    nextPinned[0] += 0.01;
    final pinnedProgram =
      MotionProgram([MotionOp.MoveL(wrappedAnalytic.forward(nextPinned), "work", 0.1, Blend.ExactStop)],
      pin);
    final pinnedCompilation = pinnedCompiler.compile(pinnedProgram, wrappedQ, Int64.ofInt(910));
    check(pinnedCompilation.blocks[0].plans.length == 1,
      "authored configuration pin compiles through the program path");
    pinnedCompilation.dispose();
    final workerPinned = pinnedCompiler.forWorker().compile(pinnedProgram, wrappedQ, Int64.ofInt(911));
    check(workerPinned.blocks[0].plans.length == 1, "worker compilation preserves authored configuration pins");
    workerPinned.dispose();
    final pinnedPoseMove =
      pinnedCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(wrappedAnalytic.forward(nextPinned),
      "work", null),
      MotionOptions(),
      Blend.ExactStop)],
      pin),
      wrappedQ,
      Int64.ofInt(915));
    check(pinnedPoseMove.blocks[0].plans.length == 1, "pose-target joint moves select the pinned analytic lift");
    pinnedPoseMove.dispose();
    final retainedPath = PosePath("work",
      [PoseLine(PoseWaypoint(wrappedTarget, 1e-6, 1e-6),
      PoseWaypoint(wrappedAnalytic.forward(nextPinned), 1e-6, 1e-6),
      OrientationPolicy.Interpolated,
      0.01,
      0.1)]);
    final retainedRequest = PathRequest([0.0, retainedPath.length()],
      [wrappedTarget, wrappedAnalytic.forward(nextPinned)],
      wrappedQ,
      IkTolerance(1e-6, 1e-6),
      [for (_ in wrappedQ) 1.0],
      [for (_ in wrappedQ) 1.0]);
    final retainedChecking = materia.motion.robot.StructuredJointPathPlanner(wrappedArm);
    final retainedCurve = retainedChecking.withConfiguration(pin).plan(retainedPath, retainedRequest);
    final retainedPlanner = materia.motion.robot.SelectedJointPathPlanner(wrappedAnalytic,
      retainedChecking,
      [retainedPath],
      [retainedCurve]);
    check(retainedPlanner.withConfiguration(pin) != null, "retained execution accepts a matching configuration pin");
    var wrongTurns:Array<Int> = pin.turns ?? throw Exception("Missing wrong turns");
    wrongTurns = wrongTurns.copy();
    wrongTurns[5] -= 1;
    var retainedMismatch = "";
    try retainedPlanner.withConfiguration(materia.motion.kinematics.SixAxisConfiguration(pin.shoulder,
      pin.elbow,
      pin.wrist,
      wrongTurns)) catch (error:Exception) retainedMismatch = '$error';
    check(retainedMismatch.contains("configuration pin"), "retained execution rejects conflicting physical turns");
    var badPinStart = "";
    try pinnedCompiler.compile(pinnedProgram,
      otherTurn, Int64.ofInt(912)) catch (error:Exception) badPinStart = '$error';
    check(badPinStart.contains("configuration pin"), "program rejects a physical start on a different pinned turn");
    var badPinMove = "";
    try pinnedCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(otherTurn), MotionOptions(),
      Blend.ExactStop)], pin),
      wrappedQ,
      Int64.ofInt(913)) catch (error:Exception) badPinMove = '$error';
    check(badPinMove.contains("configuration pin"), "joint moves cannot leave the program configuration pin");
    final unconstrained = pinnedCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(otherTurn),
      MotionOptions(), Blend.ExactStop)]),
      wrappedQ,
      Int64.ofInt(914));
    check(unconstrained.blocks[0].plans.length == 1, "program pins do not mutate the reusable compiler");
    unconstrained.dispose();
    var unsupportedPin = "";
    try materia.motion.robot.ConfigurationConstraint(ManipulatorKinematics(buildSevenAxisArmFixture().arm),
      pin) catch (error:Exception) unsupportedPin = '$error';
    check(unsupportedPin.contains("labelled six-axis"), "unsupported kinematics reject a hard pin explicitly");
    check(foundOriginal, "OPW enumerates legal periodic lifts beyond the nearest plus/minus turn");
    final singularQ = wrappedQ.copy();
    singularQ[4] = wrappedAnalytic.analytic.configuration.native.get_reference(4);
    final singularBranches = shared.branches(wrappedAnalytic.forward(singularQ), singularQ);
    check([for (branch in singularBranches) if (branch.singular) branch].length > 0,
      "OPW shared interface explicitly reports wrist singularity");
    final ur = materia.motion.robot.EaikAnalyticIk(bad.arm);
    check(materia.motion.robot.BranchIk.of(bad.arm).family() == "EAIK",
      "model-derived family selection recognizes UR geometry");
    for (sample in 0...30) {
      final sampleQ = [for (joint in 0...6) 0.7 * Math.sin(sample * 0.37 + joint * 0.61)];
      final sampleActual = bad.arm.tcpPose(sampleQ);
      final predicted = ur.forward(sampleQ);
      near(sampleActual.translation().sub(Vec3(predicted.x, predicted.y, predicted.z)).norm(),
        0.0,
        "UR model-derived FK",
        1e-6);
      final sampleCandidates = ur.branches(predicted, sampleQ);
      check(sampleCandidates.length > 0, "UR model-derived inverse branches");
      var sampleFound = false;
      for (candidate in sampleCandidates) {
        var same = true;
        for (joint in 0...6) {
          if (Math.abs(candidate.q[joint] - sampleQ[joint]) > 1e-5) same = false;
        }
        sampleFound = sampleFound || same;
      }
      check(sampleFound, "UR inverse contains the original legal lift");
    }
    final placedUrFixture = buildContractArmFixture();
    for (index in 0...6) {
      final joint = placedUrFixture.model.joints[index];
      final axis = Vec3.fromArray(joint.axis);
      final shift = axis.scale(0.013 * (index + 1));
      joint.parentFramePosition = Vec3.fromArray(joint.parentFramePosition).add(shift).toArray();
      joint.childFramePosition = shift.toArray();
      joint.parentFrameRotation = Quat.fromAxisAngle(axis, 0.17 * (index + 1)).toArray();
    }
    final placedUrArm = Manipulator(placedUrFixture.model, "base", "flange");
    final placedUr = materia.motion.robot.EaikAnalyticIk(placedUrArm);
    for (sample in 0...30) {
      final sampleQ = [for (joint in 0...6) 0.8 * Math.sin(sample * 0.39 + joint * 0.73)];
      final target = ManipulatorKinematics(placedUrArm).forward(sampleQ);
      var sampleFound = false;
      for (candidate in placedUr.branches(target, sampleQ)) {
        var same = true;
        for (joint in 0...6) {
          if (Math.abs(candidate.q[joint] - sampleQ[joint]) > 1e-5) same = false;
        }
        sampleFound = sampleFound || same;
      }
      check(sampleFound, "UR extraction recovers placed joint references");
    }
    check(EaikKinematics(bad.arm).family() == "EAIK", "Parallel-axis 6R uses the same production backend");
  }
}
