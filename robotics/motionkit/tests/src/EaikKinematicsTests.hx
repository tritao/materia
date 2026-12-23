import motionkit.testing.MotionKitTestSupport;
import RobotKitRuntime;
import motionkit.MotionOptions;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.PathRequest;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.EaikKinematics;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.ValidationLimits;
import robotkit.core.JointTarget;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import spatialkit.Quat;
import spatialkit.Vec3;
import std.Int64;

/** The EAIK closed-form inverse of general six-axis arms. */
class EaikKinematicsTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testEaikKinematics():Void {
    var labels = [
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
      var configuration = motionkit.kinematics.SixAxisConfiguration.of("EAIK", slot, [0, 0, 0, 0, 0, 0]);
      check(configuration.label() == labels[slot] + " turns=[0,0,0,0,0,0]",
        "OPW slots have explicit controller-style conventions");
    }
    var counted = motionkit.kinematics.SixAxisConfiguration.of("EAIK",
      0,
      [-2 * Math.PI - 0.1, -Math.PI, Math.PI, 2 * Math.PI + 0.1, 0, 4 * Math.PI + 0.2]);
    var countedTurns = counted.turns;
    check(countedTurns != null && "[" + countedTurns.join(",") + "]" == "[-1,0,1,1,0,2]",
      "physical turn counts use the half-open principal interval");
    check(new motionkit.kinematics.SixAxisConfiguration("front", "up", "no-flip").accepts(counted),
      "geometric pins leave physical turns free");
    check(!new motionkit.kinematics.SixAxisConfiguration("front", "up", "no-flip", [0, 0, 0, 0, 0, 0]).accepts(counted),
      "turn pins reject a different periodic lift");


    var model = new RobotModel("opw-abb-test");
    var links = [for (index in 0...7) model.addLink(new Link('opw-link-$index'))];
    var positions = [
      [0.0, 0.0, 0.0],
      [0.1, 0.0, 0.615],
      [0.0, 0.0, 0.705],
      [-0.135, 0.0, 0.755],
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]
    ];
    var axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    for (index in 0...6) {
      var joint = model.addJoint(new Joint('opw-joint-$index', JointType.Revolute, links[index], links[index + 1]));
      joint.parentFramePosition = positions[index];
      joint.axis = axes[index];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
    }
    var flange = model.addFrame(new Frame("opw-flange", links[6]));
    flange.position = [0.0, 0.0, 0.085];
    var arm = new Manipulator(model, links[0].id, flange.id);
    var manipulator = arm;
    var solver = new EaikKinematics(manipulator);
    for (pole in [0.0, Math.PI]) {
      var seed = [0.2, -0.3, 0.4, 0.5, pole, 0.7];
      var before = arm.numericSolveCount();
      var request = new PathRequest([0.0],
        [solver.forward(seed)],
        seed,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in seed) 0.5],
        [for (_ in seed) 1.0]);
      var problem = new motionkit.robot.CandidateProblem(arm, request);
      check(problem.family == "EAIK" && problem.samples[0].candidates.length == 1,
        "OPW wrist-pole path retains its pinned start");
      if (problem.samples[0].candidates.length == 1) {
        var candidate = problem.samples[0].candidates[0];
        check(candidate.singular != 0, "OPW pinned wrist-pole candidate reports singularity");
        for (joint in 0...6) near(candidate.q[joint], seed[joint], "OPW singular pinned joints remain exact", 1e-12);
      }
      check(arm.numericSolveCount() == before, "OPW wrist-pole pinning uses no numeric IK");
    }
    // Through the interface: type tests work, and the solver runs its own (analytic) path search.
    {
      var general:KinematicsSolver = solver;
      check((general is EaikKinematics) && !(general is ManipulatorKinematics),
        "an OPW solver is recognised through the KinematicsSolver interface");
      var q0 = [0.2, -0.3, 0.4, 0.5, -0.6, 0.7];
      var path = general.solvePath(new PathRequest([0.0],
        [general.forward(q0)],
        q0,
        new IkTolerance(),
        [for (_ in 0...6) 0.5],
        [for (_ in 0...6) 1.0]));
      check(path.length == 1, "an OPW solver searches its own paths through the interface");
    }
    var q = [0.2, -0.3, 0.4, 0.5, -0.6, 0.7];
    var reference = new ManipulatorKinematics(manipulator).forward(q);
    var actual = solver.forward(q);
    near(actual.x, reference.x, "OPW forward agrees with RobotKit X", 1e-9);
    near(actual.y, reference.y, "OPW forward agrees with RobotKit Y", 1e-9);
    near(actual.z, reference.z, "OPW forward agrees with RobotKit Z", 1e-9);
    var candidates = solver.sampleCandidates(reference, 8, new IkTolerance(), null);
    var found = false;
    for (candidate in candidates) {
      var error = 0.0;
      for (index in 0...6) error += Math.abs(candidate[index] - q[index]);
      if (error < 1e-8) found = true;
    }
    check(found, "OPW analytic candidates include the authored joint pose");
    var next = q.copy();
    next[0] += 0.04;
    var chosen = solver.solvePath(new PathRequest([0.0, 0.04],
      [solver.forward(q), solver.forward(next)],
      q,
      new IkTolerance(),
      [for (_ in 0...6) 0.5],
      [for (_ in 0...6) 1.0]));
    var second = chosen[1];
    if (second == null) throw "structured ladder returned no second sample";
    near(second[0], next[0], "structured ladder selects OPW branches natively across a path", 1e-6);
    var disconnected = "";
    try solver.solvePath(new PathRequest([0.0, 0.04],
      [solver.forward(q), solver.forward(next)],
      q,
      new IkTolerance(),
      [for (_ in 0...6) 1e-6],
      [for (_ in 0...6) 1.0])) catch (error:Exception) disconnected = '$error';
    check(disconnected.indexOf("sample 1") >= 0 && disconnected.indexOf("0.04") >= 0,
      "OPW structured selection reports the first disconnected sample and distance");
    var limits = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02),
      null,
      0.01,
      0.5,
      0.005,
      0.02);
    check((compiler.jointPathPlanner is motionkit.robot.StructuredJointPathPlanner),
      "standalone OPW compiler selects the structured planner by default");
    var program = new MotionProgram([MotionOp.MoveL(solver.forward(next), "work", 0.1, Blend.ExactStop)]);
    var compiled = compiler.compile(program, q, Int64.ofInt(901));
    check(compiled.blocks[0].plans.length == 1, "OPW arm path compiles through the shared ProgramCompiler");
    compiled.dispose();
    var workerCompiler = compiler.forWorker();
    check(workerCompiler.jointPathPlanner != compiler.jointPathPlanner,
      "OPW worker receives its own structured planner");
    var workerPlan = workerCompiler.compile(program, q, Int64.ofInt(902));
    check(workerPlan.blocks[0].plans.length == 1, "OPW worker compiles through structured path refinement");
    workerPlan.dispose();
    function published(name:String, values:Array<Float>, offsets:Array<Float>, signs:Array<Int>):Void {
      var fixture = new RobotModel(name);
      var parts = [for (index in 0...7) fixture.addLink(new Link('$name-$index'))];
      var origins = [
        [0.0, 0.0, 0.0],
        [values[0], values[2], values[3]],
        [0.0, 0.0, values[4]],
        [values[1], 0.0, values[5]],
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0]
      ];
      for (index in 0...6) {
        var direction = index == 0 || index == 3 || index == 5 ? new Vec3(0.0, 0.0, 1.0) : new Vec3(0.0, 1.0, 0.0);
        var joint = fixture.addJoint(new Joint('$name-joint-$index',
          JointType.Revolute, parts[index], parts[index + 1]));
        joint.parentFramePosition = origins[index];
        joint.parentFrameRotation = Quat.fromAxisAngle(direction, -offsets[index]).toArray();
        joint.axis = direction.scale(signs[index]).toArray();
        joint.limits.lower = -2.0 * Math.PI;
        joint.limits.upper = 2.0 * Math.PI;
      }
      var tool = fixture.addFrame(new Frame('$name-flange', parts[6]));
      tool.position = [0.0, 0.0, values[6]];
      var fixtureArm = new Manipulator(fixture, parts[0].id, tool.id);
      var robot = fixtureArm;
      var analytic = new EaikKinematics(robot);
      var probe = [0.17, -0.24, 0.32, -0.41, 0.53, -0.68];
      var expected = new ManipulatorKinematics(robot).forward(probe);
      var probeActual = analytic.forward(probe);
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
    var placedOffsets = [0.2, 0.4, -0.7, 0.3, 0.6, -0.2];
    for (index in 0...6) {
      var joint = model.joints[index];
      var axis = Vec3.fromArray(joint.axis);
      var shift = axis.scale(0.013);
      joint.parentFramePosition = Vec3.fromArray(joint.parentFramePosition).add(shift).toArray();
      joint.childFramePosition = shift.toArray();
      var rotation = Quat.fromAxisAngle(axis, placedOffsets[index]);
      joint.parentFrameRotation = [rotation.x, rotation.y, rotation.z, rotation.w];
    }
    var placedArm = new Manipulator(model, links[0].id, flange.id);
    var placed = new EaikKinematics(placedArm);
    for (sample in 0...30) {
      var sampleQ = [for (joint in 0...6) 1.5 * Math.sin((sample + 1) * (joint + 1))];
      var target = new ManipulatorKinematics(placedArm).forward(sampleQ);
      var solved = placed.solvePose(target, sampleQ, new IkTolerance(1e-6, 1e-6));
      check(solved != null, "placed OPW frame convention has an inverse branch");
      var answer:Array<Float> = solved ?? throw new Exception("Missing IK solution");
      for (joint in 0...6) near(answer[joint], sampleQ[joint], "placed OPW retains original branch", 1e-5);
    }
    var bad = buildContractArmFixture();
    model.joints[5].limits.lower = -4 * Math.PI;
    model.joints[5].limits.upper = 4 * Math.PI;
    var wrappedArm = new Manipulator(model, links[0].id, flange.id);
    var wrappedAnalytic = new EaikKinematics(wrappedArm);
    var shared:motionkit.robot.AnalyticIk = wrappedAnalytic;
    var wrappedQ = [0.2, -0.3, 0.4, -0.5, 0.6, 3 * Math.PI + 0.2];
    var wrappedTarget = new ManipulatorKinematics(wrappedArm).forward(wrappedQ);
    var foundOriginal = false;
    var originalConfiguration:Null<motionkit.kinematics.SixAxisConfiguration> = null;
    for (branch in shared.branches(wrappedTarget, wrappedQ)) {
      check(branch.branch >= 0 && branch.branch < 8, "OPW shared interface preserves native branch identity");
      var same = true;
      for (joint in 0...6) same = same && Math.abs(branch.q[joint] - wrappedQ[joint]) < 1e-5;
      check(branch.configuration != null, "OPW branches carry a six-axis label");
      if (same) originalConfiguration = branch.configuration;
      foundOriginal = foundOriginal || same;
    }
    var pin:motionkit.kinematics.SixAxisConfiguration = originalConfiguration ?? throw new Exception("Missing pin");
    var pinRequest = new PathRequest([0.0, 1.0],
      [wrappedTarget, wrappedTarget],
      wrappedQ,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in wrappedQ) 7.0],
      [for (_ in wrappedQ) 1.0]);
    var pinned = new motionkit.robot.CandidateProblem(wrappedArm,
      pinRequest,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true, null, null, pin));
    for (layer in pinned.samples) {
      check(layer.candidates.length > 0, "configuration-pinned ladder retains the authored branch");
      for (candidate in layer.candidates) check(pin.accepts(candidate.configuration),
        "every pinned candidate preserves branch and turn labels");
    }
    var pinnedSelection = motionkit.robot.StructuredLadder.search(pinned);
    check(pinnedSelection.diagnostic == null, "configuration-pinned ladder selects a complete route");
    var pinnedRefiner = new motionkit.robot.AnalyticPathRefiner(wrappedArm, pinned, pinnedSelection);
    // Seed the same geometric branch on a different legal wrist revolution.
    // Refinement must honor the authored turn constraint rather than proximity.
    var otherTurn = wrappedQ.copy();
    otherTurn[5] -= 2 * Math.PI;
    var refinedPin = pinnedRefiner.sample(0.5, wrappedTarget, OrientationPolicy.Fixed, otherTurn);
    check(pin.accepts(refinedPin.configuration), "refinement re-solves preserve the hard configuration pin");
    near(refinedPin.q[5], wrappedQ[5], "refinement rejects the nearer unpinned wrist revolution", 1e-5);
    var pinnedCompiler = new ProgramCompiler(wrappedAnalytic,
      limits,
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var nextPinned = wrappedQ.copy();
    nextPinned[0] += 0.01;
    var pinnedProgram =
      new MotionProgram([MotionOp.MoveL(wrappedAnalytic.forward(nextPinned), "work", 0.1, Blend.ExactStop)],
      pin);
    var pinnedCompilation = pinnedCompiler.compile(pinnedProgram, wrappedQ, Int64.ofInt(910));
    check(pinnedCompilation.blocks[0].plans.length == 1,
      "authored configuration pin compiles through the program path");
    pinnedCompilation.dispose();
    var workerPinned = pinnedCompiler.forWorker().compile(pinnedProgram, wrappedQ, Int64.ofInt(911));
    check(workerPinned.blocks[0].plans.length == 1, "worker compilation preserves authored configuration pins");
    workerPinned.dispose();
    var pinnedPoseMove =
      pinnedCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(wrappedAnalytic.forward(nextPinned),
      "work", null),
      new MotionOptions(),
      Blend.ExactStop)],
      pin),
      wrappedQ,
      Int64.ofInt(915));
    check(pinnedPoseMove.blocks[0].plans.length == 1, "pose-target joint moves select the pinned analytic lift");
    pinnedPoseMove.dispose();
    var retainedPath = new motionkit.path.PosePath("work",
      [new motionkit.path.PoseLine(new motionkit.path.PoseWaypoint(wrappedTarget, 1e-6, 1e-6),
      new motionkit.path.PoseWaypoint(wrappedAnalytic.forward(nextPinned), 1e-6, 1e-6),
      OrientationPolicy.Interpolated,
      0.01,
      0.1)]);
    var retainedRequest = new PathRequest([0.0, retainedPath.length()],
      [wrappedTarget, wrappedAnalytic.forward(nextPinned)],
      wrappedQ,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in wrappedQ) 1.0],
      [for (_ in wrappedQ) 1.0]);
    var retainedChecking = new motionkit.robot.StructuredJointPathPlanner(wrappedArm);
    var retainedCurve = retainedChecking.withConfiguration(pin).plan(retainedPath, retainedRequest);
    var retainedPlanner = new motionkit.robot.SelectedJointPathPlanner(wrappedAnalytic,
      retainedChecking,
      [retainedPath],
      [retainedCurve]);
    check(retainedPlanner.withConfiguration(pin) != null, "retained execution accepts a matching configuration pin");
    var wrongTurns:Array<Int> = pin.turns ?? throw new Exception("Missing wrong turns");
    wrongTurns = wrongTurns.copy();
    wrongTurns[5] -= 1;
    var retainedMismatch = "";
    try retainedPlanner.withConfiguration(new motionkit.kinematics.SixAxisConfiguration(pin.shoulder,
      pin.elbow,
      pin.wrist,
      wrongTurns)) catch (error:Exception) retainedMismatch = '$error';
    check(retainedMismatch.indexOf("configuration pin") >= 0, "retained execution rejects conflicting physical turns");
    var badPinStart = "";
    try pinnedCompiler.compile(pinnedProgram,
      otherTurn, Int64.ofInt(912)) catch (error:Exception) badPinStart = '$error';
    check(badPinStart.indexOf("configuration pin") >= 0, "program rejects a physical start on a different pinned turn");
    var badPinMove = "";
    try pinnedCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(otherTurn), new MotionOptions(),
      Blend.ExactStop)], pin),
      wrappedQ,
      Int64.ofInt(913)) catch (error:Exception) badPinMove = '$error';
    check(badPinMove.indexOf("configuration pin") >= 0, "joint moves cannot leave the program configuration pin");
    var unconstrained = pinnedCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(otherTurn),
      new MotionOptions(), Blend.ExactStop)]),
      wrappedQ,
      Int64.ofInt(914));
    check(unconstrained.blocks[0].plans.length == 1, "program pins do not mutate the reusable compiler");
    unconstrained.dispose();
    var unsupportedPin = "";
    try new motionkit.robot.ConfigurationConstraint(new ManipulatorKinematics(buildSevenAxisArmFixture().arm),
      pin) catch (error:Exception) unsupportedPin = '$error';
    check(unsupportedPin.indexOf("labelled six-axis") >= 0, "unsupported kinematics reject a hard pin explicitly");
    check(foundOriginal, "OPW enumerates legal periodic lifts beyond the nearest plus/minus turn");
    var singularQ = wrappedQ.copy();
    singularQ[4] = wrappedAnalytic.analytic.configuration.native.get_reference(4);
    var singularBranches = shared.branches(wrappedAnalytic.forward(singularQ), singularQ);
    check([for (branch in singularBranches) if (branch.singular) branch].length > 0,
      "OPW shared interface explicitly reports wrist singularity");
    var ur = new motionkit.robot.EaikAnalyticIk(bad.arm);
    check(motionkit.robot.BranchIk.of(bad.arm).family() == "EAIK",
      "model-derived family selection recognizes UR geometry");
    for (sample in 0...30) {
      var sampleQ = [for (joint in 0...6) 0.7 * Math.sin(sample * 0.37 + joint * 0.61)];
      var sampleActual = bad.arm.tcpPose(sampleQ), predicted = ur.forward(sampleQ);
      near(sampleActual.translation().sub(new Vec3(predicted.x, predicted.y, predicted.z)).norm(),
        0.0,
        "UR model-derived FK",
        1e-6);
      var sampleCandidates = ur.branches(predicted, sampleQ);
      check(sampleCandidates.length > 0, "UR model-derived inverse branches");
      var sampleFound = false;
      for (candidate in sampleCandidates) {
        var same = true;
        for (joint in 0...6) if (Math.abs(candidate.q[joint] - sampleQ[joint]) > 1e-5) same = false;
        sampleFound = sampleFound || same;
      }
      check(sampleFound, "UR inverse contains the original legal lift");
    }
    var placedUrFixture = buildContractArmFixture();
    for (index in 0...6) {
      var joint = placedUrFixture.model.joints[index];
      var axis = Vec3.fromArray(joint.axis), shift = axis.scale(0.013 * (index + 1));
      joint.parentFramePosition = Vec3.fromArray(joint.parentFramePosition).add(shift).toArray();
      joint.childFramePosition = shift.toArray();
      joint.parentFrameRotation = Quat.fromAxisAngle(axis, 0.17 * (index + 1)).toArray();
    }
    var placedUrArm = new Manipulator(placedUrFixture.model, "base", "flange");
    var placedUr = new motionkit.robot.EaikAnalyticIk(placedUrArm);
    for (sample in 0...30) {
      var sampleQ = [for (joint in 0...6) 0.8 * Math.sin(sample * 0.39 + joint * 0.73)];
      var target = new ManipulatorKinematics(placedUrArm).forward(sampleQ);
      var sampleFound = false;
      for (candidate in placedUr.branches(target, sampleQ)) {
        var same = true;
        for (joint in 0...6) if (Math.abs(candidate.q[joint] - sampleQ[joint]) > 1e-5) same = false;
        sampleFound = sampleFound || same;
      }
      check(sampleFound, "UR extraction recovers placed joint references");
    }
    check(new EaikKinematics(bad.arm).family() == "EAIK", "Parallel-axis 6R uses the same production backend");
  }
}
