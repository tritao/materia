import KinematicsKitNative;
import materia.kinematics.FrameOrientation;
import materia.kinematics.FrameTask;
import materia.kinematics.JacobianLayout;
import materia.kinematics.JointKind;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.LinearAlgebra;
import materia.kinematics.PostureTask;
import materia.kinematics.RootDampingTask;
import materia.kinematics.RootMotion;
import materia.kinematics.SolverSupport;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.StepLimits;
import materia.kinematics.SwivelTask;
import materia.kinematics.native.DifferentialIk;
import materia.kinematics.native.NativeKinematics;
import materia.kinematics.native.NativeQpStep;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.test.Shards;

class NativeKinematicsTests {
  static var assertions = 0;

  public static function main():Void {
    final everything = Shards.run([
      {name: "NativeKinematicsTests", run: runCore},
      {name: "NativeStepLimitTests", run: NativeStepLimitTests.main}
    ]);
    if (everything) println('KinematicsKit native tests passed ($assertions assertions)');
  }

  static function runCore():Void {
    testForwardAndJacobianParity();
    testRejectsBadInput();
    testSummedCouplings();
    testUnboundedQpMatchesDampedStep();
    testBoundedQpMeetsOptimalityConditions();
    testOffsetBoxStartsAndUpdates();
    testVelocityMetricPreservesLinearPriority();
    testWarmStartHelps();
    testDifferentialIkReachesWithinLimits();
    testRedundantArmFollowsPosture();
    testSwivelPicksTheSevenAxisConfiguration();
    testMinkOracle();
    testMobileBaseTracking();
  }

  static function testForwardAndJacobianParity():Void {
    var worstPose = 0.0;
    var worstJacobian = 0.0;
    for (seed in 1...6) {
      final rng = Rng(seed);
      final model = randomForest(rng);
      final native = NativeKinematics(model);
      final snapshot = KinematicSnapshot(model);
      final n = model.dofCount();
      for (_ in 0...20) {
        final state = KinematicState(model, [for (_ in 0...n) rng.signed() * 2.0]);
        snapshot.evaluate(state);
        final poses = native.forward(state.q);
        for (body in 0...model.bodyCount()) {
          final expected = snapshot.bodyPose(body);
          final values = [expected.x, expected.y, expected.z, expected.qx, expected.qy, expected.qz, expected.qw];
          for (k in 0...7) worstPose = Math.max(worstPose, Math.abs(poses[body * 7 + k] - values[k]));
        }
        // A subset of columns, in a shuffled order, at a point off each body.
        var columns = [for (dof in 0...n) if (rng.signed() > -0.4) dof];
        columns.reverse();
        if (columns.length == 0) columns = [0];
        final layout = JacobianLayout(model, columns);
        final expectedJacobian = [for (_ in 0...6 * columns.length) 0.0];
        for (body in 0...model.bodyCount()) {
          final point = [rng.signed(), rng.signed(), rng.signed()];
          snapshot.pointJacobianColumns(body, point[0], point[1], point[2], layout, expectedJacobian);
          final got = native.pointJacobian(state.q, body, point, columns);
          for (i in 0...expectedJacobian.length) {
            worstJacobian = Math.max(worstJacobian,
              Math.abs(got[i] - expectedJacobian[i]));
          }
        }
      }
      native.dispose();
    }
    check(worstPose == 0.0, 'native forward kinematics is bit-identical to the Haxe snapshot (worst $worstPose)');
    check(worstJacobian == 0.0, 'native Jacobians are bit-identical to the Haxe snapshot (worst $worstJacobian)');
  }

  static function testSummedCouplings():Void {
    final builder = KinematicModelBuilder();
    var parent = builder.addBody("root");
    for (id in ["a", "b", "sum", "nested", "cancel"]) {
      final child = builder.addBody(id);
      builder.addJoint(id,
        id == "sum" ? JointKind.Prismatic : JointKind.Revolute,
        parent,
        child,
        Transform3.fromTranslation(0.1, 0.2, 0.3),
        Transform3.identity(), {axis: Vec3(0, 0, 1)});
      parent = child;
    }
    builder.couple("sum", "a", 2.0, 0.1);
    builder.couple("sum", "b", -0.5, 0.2);
    builder.couple("nested", "sum", -0.3, 0.4);
    builder.couple("cancel", "nested", 1.0, 0.0);
    builder.couple("cancel", "sum", 0.3, 0.0);
    final model = builder.build();
    final native = NativeKinematics(model);
    final snapshot = KinematicSnapshot(model);
    for (q in [[0.0, 0.0], [0.7, -0.4], [-1.2, 1.1]]) {
      snapshot.evaluate(KinematicState(model, q));
      final poses = native.forward(q);
      for (body in 0...model.bodyCount()) {
        final pose = snapshot.bodyPose(body);
        final expected = [pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw];
        for (i in 0...7) check(poses[7 * body + i] == expected[i], "summed and nested coupling FK matches Haxe");
        final point = [pose.x + 0.1, pose.y - 0.2, pose.z + 0.3];
        final columns = [1, 0];
        final jacobian = [for (_ in 0...12) 0.0];
        snapshot.pointJacobianColumns(body, point[0], point[1], point[2], JacobianLayout(model, columns), jacobian);
        final actual = native.pointJacobian(q, body, point, columns);
        for (i in 0...12) check(actual[i] == jacobian[i], "summed coupling Jacobian matches Haxe");
      }
    }
    native.dispose();
    var ints = NativeKinematics.packInts(model);
    final reals = NativeKinematics.packReals(model);
    final starts = 6 + 2 * model.bodyCount() + 7 * model.jointCount() + model.frameCount();
    ints[starts + model.jointCount()]++;
    check(KinematicsKitNative.kk_model_create(ints, reals).status
      == KinematicsKitNativeConstants.KK_ERROR_INVALID_ARGUMENT,
      "malformed CSR boundaries are rejected");
    ints = NativeKinematics.packInts(model);
    ints[ints.length - 1] = model.dofCount();
    check(KinematicsKitNative.kk_model_create(ints, reals).status
      == KinematicsKitNativeConstants.KK_ERROR_INVALID_ARGUMENT,
      "out-of-range term DOFs are rejected");
  }

  static function testRejectsBadInput():Void {
    final model = randomForest(Rng(9));
    final native = NativeKinematics(model);
    rejects(() -> native.forward([0.0]), "a wrong DOF count is rejected");
    rejects(() -> native.forward([for (_ in 0...model.dofCount()) Math.NaN]), "non-finite joint values are rejected");
    rejects(() -> native.pointJacobian([for (_ in 0...model.dofCount()) 0.0], model.bodyCount(), [0.0, 0.0, 0.0], [0]),
      "an out-of-range body is rejected");
    rejects(() -> native.pointJacobian([for (_ in 0...model.dofCount()) 0.0], 0, [0.0, 0.0, 0.0], [0, 0]),
      "a repeated column is rejected");
    native.dispose();
    rejects(() -> native.forward([for (_ in 0...model.dofCount()) 0.0]), "a disposed model is rejected");
    final ints = NativeKinematics.packInts(model);
    final reals = NativeKinematics.packReals(model);
    ints[0] = 99;
    check(KinematicsKitNative.kk_model_create(ints, reals).status
      == KinematicsKitNativeConstants.KK_ERROR_INVALID_ARGUMENT,
      "an unknown packed format is rejected");
  }

  static function randomSystem(rng:Rng, rows:Int, width:Int):{jacobian:Array<Float>, residual:Array<Float>} {
    return {jacobian: [for (_ in 0...rows * width) rng.signed()], residual: [for (_ in 0...rows) rng.signed() * 2.0]};
  }

  static function testUnboundedQpMatchesDampedStep():Void {
    final rng = Rng(21);
    final qp = NativeQpStep(7);
    var worst = 0.0;
    for (_ in 0...20) {
      final system = randomSystem(rng, 6, 7);
      final free = [for (_ in 0...7) Math.POSITIVE_INFINITY];
      final result = qp.solve(system.jacobian, system.residual, [for (v in free) -v], free, 0.05).unwrap();
      check(result.solved(), "an unbounded QP step solves");
      final expected = LinearAlgebra.dampedStep(system.jacobian, 6, 7, [for (i in 0...7) i], system.residual, 0.05);
      if (expected == null) throw "Expected dampedStep to produce a solution";
      for (i in 0...7) worst = Math.max(worst, Math.abs(result.step[i] - expected[i]));
    }
    qp.dispose();
    // The solver's 1e-9 tolerance bounds its optimality residual; the step itself can be off by up to
    // about 1/λ² (400 here) times that.
    check(worst < 1e-6, 'with no bound active the QP is the damped least-squares step (worst $worst)');
  }

  static function testBoundedQpMeetsOptimalityConditions():Void {
    final rng = Rng(22);
    final qp = NativeQpStep(7);
    final damping = 0.05;
    var boundsHit = 0;
    for (_ in 0...20) {
      final system = randomSystem(rng, 6, 7);
      final lower = [for (_ in 0...7) -0.2 - 0.3 * (rng.signed() + 1.0)];
      final upper = [for (_ in 0...7) 0.2 + 0.3 * (rng.signed() + 1.0)];
      final result = qp.solve(system.jacobian, system.residual, lower, upper, damping).unwrap();
      check(result.solved(), "a bounded QP step solves");
      final x = result.step;
      // Gradient of ½xᵀ(JᵀJ + λ²I)x − (Jᵀe)ᵀx.
      for (i in 0...7) {
        var gradient = damping * damping * x[i];
        for (k in 0...6) {
          var jx = 0.0;
          for (j in 0...7) jx += system.jacobian[k * 7 + j] * x[j];
          gradient += system.jacobian[k * 7 + i] * (jx - system.residual[k]);
        }
        check(x[i] >= lower[i] - 1e-9 && x[i] <= upper[i] + 1e-9, "the step respects its bounds");
        // ProxQP meets complementarity to its tolerance, so an active variable can sit ~1e-6 inside its bound.
        if (x[i] <= lower[i] + 1e-5) {
          boundsHit++;
          check(gradient >= -1e-6, 'a variable at its lower bound would not improve by rising ($gradient)');
        } else if (x[i] >= upper[i] - 1e-5) {
          boundsHit++;
          check(gradient <= 1e-6, 'a variable at its upper bound would not improve by falling ($gradient)');
        } else {
          check(Math.abs(gradient) <= 1e-6,
            'a free variable is stationary (gradient $gradient, x ${x[i]} in [${lower[i]}, ${upper[i]}], iterations ${result.iterations})');
        }
      }
    }
    qp.dispose();
    check(boundsHit > 10, 'the fixture actually exercises active bounds ($boundsHit)');
  }

  /** Streamed acceleration bounds can exclude zero, including on the first solve. */
  static function testOffsetBoxStartsAndUpdates():Void {
    final qp = NativeQpStep(2);
    final root = Math.sqrt(0.75);
    for (scale in [1.0, 1000.0, 0.01, 1.0]) {
      final jacobian = [scale, 0.5 * scale, 0.0, root * scale];
      final residual = [0.005 * scale, -0.0005 * scale / root];
      final lower = [0.0005, 0.0008];
      final upper = [0.0009, 0.0012];
      final result = qp.solve(jacobian, residual, lower, upper, 0.0).unwrap();
      check(result.solved(), "offset box solves on initialization and changing task scales");
      for (index in 0...2) {
        check(Math.abs(result.step[index] - upper[index]) < 1e-8,
          "both offset-box variables reach their unique minimizing upper bound");
      }
    }
    qp.dispose();
  }

  /** A single axis cannot satisfy opposing TCP translation and orientation requests. */
  static function testVelocityMetricPreservesLinearPriority():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final tool = builder.addBody("tool");
    builder.addJoint("tilt", JointKind.Revolute, base, tool, Transform3.identity(), Transform3.identity(), {
      axis: Vec3(0, 1, 0),
      lower: -2.9,
      upper: 2.9
    });
    builder.addFrame("tcp", tool, Transform3.fromTranslation(1, 0, 0));
    final model = builder.build();
    final state = KinematicState(model);
    final task = materia.kinematics.FrameVelocityTask.atFrame(model, model.frameIndex("tcp"));
    task.setTwist([0.0, 0.0, 0.1, 0.0, 0.5, 0.0], 0.01);
    task.setAngularLength(0.1 / 0.5);
    final problem = KinematicProblem(model).add(task);
    final qp = NativeQpStep(1);
    final result = DifferentialIk.step(problem, state, 0.01, qp);
    qp.dispose();
    check(!result.fallback && result.velocity[0] < 0,
      "speed-normalized opposing requests move the TCP upward instead of sacrificing its translation");
    final after = KinematicSnapshot(model);
    after.evaluate(KinematicState(model, [result.velocity[0] * 0.01]));
    check(after.framePose(model.frameIndex("tcp")).z > 0,
      "the normalized twist produces upward motion under forward kinematics");
  }

  static function testWarmStartHelps():Void {
    final rng = Rng(23);
    final system = randomSystem(rng, 6, 7);
    final lower = [for (_ in 0...7) -0.3];
    final upper = [for (_ in 0...7) 0.3];
    final qp = NativeQpStep(7);
    final first = qp.solve(system.jacobian, system.residual, lower, upper, 0.05).unwrap();
    final again = qp.solve(system.jacobian, system.residual, lower, upper, 0.05).unwrap();
    // An insufficient iteration budget returns Err(MaxIterations(_)); disposed handle throws Exception.
    final limitedQp = NativeQpStep(7);
    final budgetExhausted = limitedQp.solve(system.jacobian, system.residual, lower, upper, 0.05, 1e-12, 1);
    limitedQp.dispose();
    check(switch budgetExhausted {
      case Err(MaxIterations(partial)):
        partial.status == KinematicsKitNativeConstants.KK_QP_MAX_ITERATIONS;
      case _:
        false;
    }, "iteration budget exhaustion returns typed QpSolveError.MaxIterations");
    qp.dispose();
    var threwDisposed = false;
    try _ = qp.solve(system.jacobian, system.residual, lower, upper, 0.05) catch (_:Exception) threwDisposed = true;
    check(threwDisposed, "solving on a disposed NativeQpStep throws Exception");
    check(first.solved() && again.solved() && again.iterations <= first.iterations,
      'a repeated solve warm-starts (${first.iterations} then ${again.iterations} iterations)');
  }

  /** A 7-axis arm with alternating Z/Y axes (the layout of common collaborative arms), limits ±2.9 rad. */
  static function sevenAxisArm():KinematicModel {
    final builder = KinematicModelBuilder();
    var previous = builder.addBody("base");
    final z = Vec3(0, 0, 1);
    final y = Vec3(0, 1, 0);
    final offsets = [0.34, 0.0, 0.4, 0.0, 0.4, 0.0, 0.0];
    for (i in 0...7) {
      final body = builder.addBody('link$i');
      builder.addJoint('a$i',
        JointKind.Revolute,
        previous,
        body,
        Transform3.fromTranslation(0, 0, i == 0 ? 0.0 : offsets[i - 1]),
        Transform3.identity(), {axis: i % 2 == 0 ? z : y, lower: -2.9, upper: 2.9});
      previous = body;
    }
    builder.addFrame("flange", previous, Transform3.fromTranslation(0, 0, 0.126));
    return builder.build();
  }

  /** Integrates differential IK steps; returns the final state and whether every step stayed legal. */
  static function track(problem:KinematicProblem, start:Array<Float>, velocityLimits:Array<Float>, steps:Int):{
    q:Array<Float>,
    legal:Bool,
    why:String
  } {
    final model = problem.model;
    final state = KinematicState(model, start);
    final qp = NativeQpStep(problem.layout().width);
    final workspace = SolverWorkspace();
    var dt = 0.01, legal = true, why = "";
    for (_ in 0...steps) {
      final step = DifferentialIk.step(problem,
        state,
        dt,
        qp, {limits: StepLimits.ofVelocity(velocityLimits), gain: 0.5, damping: 1e-3, workspace: workspace});
      if (!(step.status == KinematicsKitNativeConstants.KK_QP_SOLVED)) {
        legal = false;
        why = 'status ${step.status}';
      }
      for (column in 0...problem.layout().width) {
        final dof = problem.layout().dofs[column];
        if (Math.abs(step.velocity[column]) > velocityLimits[column] + 1e-9) {
          legal = false;
          why = 'velocity ${step.velocity[column]}';
        }
        state.q[dof] += step.velocity[column] * dt;
        if (state.q[dof] < problem.lower[dof] - 1e-12 || state.q[dof] > problem.upper[dof] + 1e-12) {
          legal = false;
          why = 'q ${state.q[dof]}';
        }
      }
    }
    qp.dispose();
    return {q: state.q, legal: legal, why: why};
  }

  static function testDifferentialIkReachesWithinLimits():Void {
    final model = sevenAxisArm();
    final flange = model.frameIndex("flange");
    final goal = KinematicSnapshot.of(KinematicState(model, [0.4, 0.7, -0.3, -1.1, 0.5, 0.9, 0.2])).framePose(flange);
    final task = FrameTask.atFrame(model, flange, goal, 1e-6, 1e-6);
    final problem = KinematicProblem(model).add(task).add(PostureTask(model, [for (_ in 0...7) 0.0], 1e-3));
    final speeds = [for (_ in 0...7) 1.5];
    final run = track(problem, [0.1, 0.3, 0.0, -0.6, 0.0, 0.4, 0.0], speeds, 600);
    final reached = KinematicSnapshot.of(KinematicState(model, run.q)).framePose(flange);
    check(run.legal, 'every step solves, respects the velocity limits and stays inside the joint range (${run.why})');
    check(Math.abs(reached.x - goal.x) < 1e-5 && Math.abs(reached.y - goal.y) < 1e-5
      && Math.abs(reached.z - goal.z) < 1e-5,
      "differential IK converges to the target");

    // A target only reachable past a joint's limit: the joint stops exactly on it.
    final tight = KinematicProblem(model).add(FrameTask.atFrame(model, flange, goal, 1e-6, 1e-6));
    tight.setLimits(3, -0.8, 0.8);
    final held = track(tight, [0.1, 0.3, 0.0, -0.6, 0.0, 0.4, 0.0], speeds, 600);
    check(held.legal && Math.abs(held.q[3] - (-0.8)) < 1e-9, 'a limit in the way holds exactly (${held.q[3]})');

    // With limit gain 0.5 the joint covers at most half its remaining distance per step: it slows into the
    // stop and never quite touches it.
    final state = KinematicState(model, [0.1, 0.3, 0.0, -0.6, 0.0, 0.4, 0.0]);
    final qp = NativeQpStep(7);
    final gaps:Array<Float> = [];
    for (_ in 0...60) {
      final step = DifferentialIk.step(tight, state, 0.01, qp, {
        limits: StepLimits.ofVelocity(speeds, 0.5),
        gain: 0.5,
        damping: 1e-3
      });
      for (column in 0...7) state.q[tight.layout().dofs[column]] += step.velocity[column] * 0.01;
      gaps.push(state.q[3] - (-0.8));
    }
    qp.dispose();
    var halving = true;
    for (i in 1...gaps.length) {
      if (gaps[i] < 0.5 * gaps[i - 1] - 1e-12 || gaps[i] <= 0.0) halving = false;
    }
    check(halving && gaps[gaps.length - 1] < 1e-3,
      'a limit gain of 0.5 approaches the stop gradually (last gap ${gaps[gaps.length - 1]})');
  }

  /**
   * A planar 3-link arm with a position-only target has one redundant DOF. A posture preference on the
   * base joint alone slides along that self-motion, so the target is still met exactly.
   * (A 7-axis arm's swivel is a poor fixture for this: at generic poses its self-motion moves the base
   * joints ~9x more than any single "elbow" joint, so a one-joint preference crawls; a swivel-angle task
   * is the right tool there.)
   */
  static function testRedundantArmFollowsPosture():Void {
    final builder = KinematicModelBuilder();
    var previous = builder.addBody("base");
    var reach = 0.0;
    final z = Vec3(0, 0, 1);
    for (i in 0...3) {
      final body = builder.addBody('p$i');
      builder.addJoint('p$i',
        JointKind.Revolute,
        previous,
        body,
        Transform3.fromTranslation(reach, 0, 0),
        Transform3.identity(), {axis: z, lower: -3.0, upper: 3.0});
      reach = [1.0, 0.8, 0.5][i];
      previous = body;
    }
    final tip = builder.addFrame("tip", previous, Transform3.fromTranslation(reach, 0, 0));
    final model = builder.build();
    final target = Transform3.fromTranslation(1.0, 1.0, 0.0);
    function reachPreferring(base:Float):Array<Float> {
      final problem = KinematicProblem(model).add(FrameTask.atFrame(model,
        tip,
        target,
        1e-9,
        1e-9,
        {positionAxes: FrameTask.AXIS_X | FrameTask.AXIS_Y, orientation: FrameOrientation.Free})).add(PostureTask(model,
        [base, 0.0, 0.0],
        0.05,
        [1, 0, 0]));
      final run = track(problem, [0.6, 0.4, 0.3], [for (_ in 0...3) Math.POSITIVE_INFINITY], 400);
      check(run.legal, 'redundant tracking stays legal (${run.why})');
      final reached = KinematicSnapshot.of(KinematicState(model, run.q)).framePose(tip);
      check(Math.abs(reached.x - 1.0) < 1e-6 && Math.abs(reached.y - 1.0) < 1e-6,
        'the target is reached whatever the preference (${reached.x}, ${reached.y})');
      return run.q;
    }
    final high = reachPreferring(0.9);
    final low = reachPreferring(0.3);
    check(Math.abs(high[0] - 0.9) < 1e-4 && Math.abs(low[0] - 0.3) < 1e-4,
      'the preference picks the base angle along the self-motion (${high[0]} vs ${low[0]})');
  }

  static function testSwivelPicksTheSevenAxisConfiguration():Void {
    final model = sevenAxisArm();
    final flange = model.frameIndex("flange");
    final start = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    final goal = KinematicSnapshot.of(KinematicState(model, start)).framePose(flange);
    final origin = Vec3(0, 0, 0);
    function reachAt(swivel:Float):Array<Float> {
      final task = SwivelTask(model, {
        shoulderBody: model.bodyIndex("link1"),
        shoulder: origin,
        elbowBody: model.bodyIndex("link3"),
        elbow: origin,
        wristBody: model.bodyIndex("link5"),
        wrist: origin
      }, swivel, 1e-9, {reference: Vec3(1, 0, 0)});
      final problem = KinematicProblem(model).add(FrameTask.atFrame(model, flange, goal, 1e-9, 1e-9)).add(task);
      final run = track(problem, start, [for (_ in 0...7) Math.POSITIVE_INFINITY], 300);
      final snapshot = KinematicSnapshot.of(KinematicState(model, run.q));
      final reached = snapshot.framePose(flange);
      check(run.legal, 'swivel tracking stays legal (${run.why})');
      check(Math.abs(reached.x - goal.x) < 1e-6
        && Math.abs(reached.y - goal.y) < 1e-6 && Math.abs(reached.z - goal.z) < 1e-6 && Math.abs(Math.abs(reached.qw
        * goal.qw + reached.qx * goal.qx + reached.qy * goal.qy + reached.qz * goal.qz) - 1.0) < 1e-9,
        'the 6D tool target is met at swivel $swivel');
      check(Math.abs(task.angle(snapshot) - swivel) < 1e-6, 'the arm swivels to $swivel (${task.angle(snapshot)})');
      return run.q;
    }
    final one = reachAt(0.4);
    final other = reachAt(-0.6);
    var differs = 0.0;
    for (i in 0...7) differs = Math.max(differs, Math.abs(one[i] - other[i]));
    check(differs > 0.3, 'different swivels are different arm configurations for the same tool pose ($differs)');
  }

  /**
   * The same differential-IK step solved by mink (MuJoCo kinematics, DAQP) and by us (our kinematics,
   * ProxQP). Needs `KK_MINK_PYTHON`: a Python with `mink` and `mujoco` (see mink_oracle.py); skipped otherwise.
   */
  static function testMinkOracle():Void {
    final python = std.process.Environment.variable("KK_MINK_PYTHON");
    if (python == null || python == "" || !std.fs.Files.metadata(python).isOk()) {
      println("mink oracle skipped: set KK_MINK_PYTHON to a Python with mink and mujoco");
      return;
    }
    // The script lives next to this suite; the working directory is wherever `haxeon run` started.
    final script = [for (candidate in [
      "mink_oracle.py",
      "tests/mink_oracle.py",
      "native/tests/mink_oracle.py",
      "core/kinematics/native/tests/mink_oracle.py"
    ]) if (std.fs.Files.metadata(candidate).isOk()) candidate][0];
    if (script == null) throw "mink oracle script not found from the working directory";
    var dir = ({final _p = std.fs.Path.of(script).parent();
    _p?.toString() ?? "";
    });
    dir = (dir == "" ? "." : dir) + "/build/oracle";
    final model = sevenAxisArm();
    final flange = model.frameIndex("flange");
    final q = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    final here = KinematicSnapshot.of(KinematicState(model, q)).framePose(flange);
    // mink's frame error is the SE(3) logarithm, whose translational part couples with any rotation error,
    // so the position-only cases keep the current orientation (there both formulations coincide).
    final shifted = Transform3(here.x + 0.04, here.y - 0.03, here.z + 0.02, here.qx, here.qy, here.qz, here.qw);
    final turned = shifted.compose(Transform3.axisAngle(0.6, 0.0, 0.8, 0.05));
    final nudged = shifted.compose(Transform3.axisAngle(0.6, 0.0, 0.8, 0.005));
    final dt = 0.01;
    final lambda = 1e-3;
    final gain = 0.8;
    final cases:Array<{name:String,
      target:Transform3, orientation:Bool, velocity:Null<Array<Float>>, tolerance:Float}> = [
        {
          name: "position target",
          target: shifted,
          orientation: false,
          velocity: null,
          tolerance: 1e-6
        },
        {
          name: "position target, speed-limited",
          target: shifted,
          orientation: false,
          velocity: [for (_ in 0...7) 0.5],
          tolerance: 1e-6
        },
        // With a rotation error, our world-frame position rows and first-order orientation Jacobian differ from
        // mink's SE(3) logarithm and its exact Jacobian: to first order in the 0.05 rad rotation times the offset.
        {name: "pose target, 0.05 rad", target: turned, orientation: true, velocity: null, tolerance: 5e-2},
        {
          name: "pose target, 0.005 rad",
          target: nudged,
          orientation: true,
          velocity: null,
          tolerance: 5e-3
        }
      ];
    final poseDifferences:Array<Float> = [];
    for (c in cases) {
      final nearby = c.target;
      final task = FrameTask.atFrame(model,
        flange,
        nearby,
        1e-9,
        1e-9, {
          positionAxes: FrameTask.ALL_AXES,
          orientation: c.orientation ? FrameOrientation.Full : FrameOrientation.Free
        });
      final posture = [0.0, 0.5, 0.0, -1.0, 0.0, 0.5, 0.0];
      final problem = KinematicProblem(model).add(task).add(PostureTask(model, posture, 0.05));
      final qp = NativeQpStep(7);
      final ours = DifferentialIk.step(problem,
        KinematicState(model, q),
        dt,
        qp, {limits: StepLimits.ofVelocity(c.velocity), gain: gain, damping: lambda}).velocity;
      qp.dispose();
      final velocityLimits = c.velocity;
      final request = std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("mjcf", std.json.JsonValue.Text(Mjcf.write(model))),
        std.json.JsonField("q", std.json.JsonValue.List([for (v in q) std.json.JsonValue.Number(v)])),
        std.json.JsonField("dt", std.json.JsonValue.Number(dt)),
        std.json.JsonField("damping", std.json.JsonValue.Number(lambda * lambda)),
        std.json.JsonField("site", std.json.JsonValue.Text("flange")),
        std.json.JsonField("target_position",
          std.json.JsonValue.List([
            std.json.JsonValue.Number(nearby.x),
            std.json.JsonValue.Number(nearby.y),
            std.json.JsonValue.Number(nearby.z)
          ])),
        std.json.JsonField("target_wxyz",
          std.json.JsonValue.List([
            std.json.JsonValue.Number(nearby.qw),
            std.json.JsonValue.Number(nearby.qx),
            std.json.JsonValue.Number(nearby.qy),
            std.json.JsonValue.Number(nearby.qz)
          ])),
        std.json.JsonField("position_cost", std.json.JsonValue.Number(1.0)),
        std.json.JsonField("orientation_cost", std.json.JsonValue.Number(c.orientation ? 1.0 : 0.0)),
        std.json.JsonField("gain", std.json.JsonValue.Number(gain)),
        std.json.JsonField("posture_cost", std.json.JsonValue.Number(0.05)),
        std.json.JsonField("posture_target",
          std.json.JsonValue.List([for (v in posture) std.json.JsonValue.Number(v)])),
        std.json.JsonField("velocity_limits",
          velocityLimits == null ? std.json.JsonValue.Null
          : std.json.JsonValue.List([for (v in velocityLimits) std.json.JsonValue.Number(v)])),
        std.json.JsonField("joint_names",
          std.json.JsonValue.List([for (i in 0...7) std.json.JsonValue.Text('a$i')]))
      ]));
      std.fs.Files.createDirectory(dir).unwrap();
      std.fs.Files.writeText('$dir/request.json', std.json.Json.print(request)).unwrap();
      final exit = std.process.Command(python).args([script, '$dir/request.json', '$dir/answer.json']).status();
      check(exit.isOk() && exit.unwrap().succeeded(), 'the mink oracle ran for the ${c.name}');
      final answer = std.json.Json.parse(std.fs.Files.readText('$dir/answer.json').unwrap()).unwrap().asObject();
      if (answer == null) throw "mink oracle answer must be a JSON object";
      final rawVelocity = answer.array("velocity");
      if (rawVelocity == null) throw "mink oracle answer missing velocity";
      final theirs = [for (v in rawVelocity) {
        final n = v.asNumber();
        if (n == null) throw "mink oracle velocity must be numeric";
        n;
      }];
      var worst = 0.0;
      var size = 0.0;
      for (i in 0...7) {
        worst = Math.max(worst, Math.abs(ours[i] - theirs[i]));
        size = Math.max(size, Math.abs(theirs[i]));
      }
      println('mink oracle, ${c.name}: worst difference $worst rad/s (largest velocity $size)');
      check(worst <= c.tolerance * Math.max(1.0, size), 'our step agrees with mink for the ${c.name}');
      if (c.orientation) poseDifferences.push(worst / size);
    }
    // The pose-target difference is the SE(3)-log coupling, first order in the rotation error: 10x less
    // rotation, about 10x less difference.
    final ratio = poseDifferences[0] / poseDifferences[1];
    check(ratio > 7.0 && ratio < 13.0, 'the pose difference scales with the rotation error (ratio $ratio)');
  }

  /** A cart driving (planar base, speed-limited) while its arm tracks a target 4 m away. */
  static function testMobileBaseTracking():Void {
    final builder = KinematicModelBuilder();
    final cart = builder.addBody("cart");
    var previous = cart;
    var reach = 0.0;
    final z = Vec3(0, 0, 1);
    for (i in 0...3) {
      final body = builder.addBody('m$i');
      builder.addJoint('m$i',
        JointKind.Revolute,
        previous,
        body,
        Transform3.fromTranslation(reach, 0, i == 0 ? 0.5 : 0.0),
        Transform3.identity(), {axis: z, lower: -2.8, upper: 2.8});
      reach = [1.0, 0.8, 0.5][i];
      previous = body;
    }
    final tool = builder.addFrame("tool", previous, Transform3.fromTranslation(reach, 0, 0));
    final model = builder.build();
    final target = Transform3.fromTranslation(4.0, 1.5, 0.5);
    final problem = KinematicProblem(model).setRootMotion(cart, RootMotion.Planar).add(FrameTask.atFrame(model,
      tool,
      target,
      1e-6,
      1e-6, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free})).add(RootDampingTask(model,
      cart,
      0.3));
    final width = problem.layout().width;
    check(width == 6, 'three arm joints plus a planar base give six columns ($width)');
    // Arm joints up to 1.5 rad/s; the base up to 0.5 m/s and 0.5 rad/s.
    final limits = [1.5, 1.5, 1.5, 0.5, 0.5, 0.5];
    final state = KinematicState(model, [0.3, 0.4, -0.2]);
    final qp = NativeQpStep(width);
    final dt = 0.02;
    var legal = true;
    for (_ in 0...1000) {
      final step = DifferentialIk.step(problem, state, dt, qp, {
        limits: StepLimits.ofVelocity(limits),
        gain: 0.5,
        damping: 1e-3
      });
      for (c in 0...width) {
        if (Math.abs(step.velocity[c]) > limits[c] + 1e-9) legal = false;
      }
      SolverSupport.applyStep(problem, state, step.velocity, dt);
      for (dof in 0...3) {
        if (state.q[dof] < -2.8 - 1e-12 || state.q[dof] > 2.8 + 1e-12) legal = false;
      }
    }
    qp.dispose();
    final reached = KinematicSnapshot.of(state).framePose(tool);
    check(legal, "base and joint velocities stay within their limits, joints within their range");
    check(Math.abs(reached.x - 4.0) < 1e-5 && Math.abs(reached.y - 1.5) < 1e-5,
      'the base drives until the arm reaches the target (${reached.x}, ${reached.y})');
    final base = state.rootPose(cart);
    check(Math.sqrt(base.x * base.x + base.y * base.y) > 1.2, "the base actually drove");
  }

  /** Two roots; a chain with revolute, prismatic, fixed and coupled joints; a side branch. */
  static function randomForest(rng:Rng):KinematicModel {
    final builder = KinematicModelBuilder();
    final bodies = [builder.addBody("root")];
    final kinds = [
      JointKind.Revolute,
      JointKind.Prismatic,
      JointKind.Fixed,
      JointKind.Revolute,
      JointKind.Revolute,
      JointKind.Prismatic,
      JointKind.Revolute
    ];
    for (i in 0...kinds.length) {
      final body = builder.addBody('b$i');
      final parent = i == 5 ? bodies[2] : bodies[bodies.length - 1];
      builder.addJoint('j$i',
        kinds[i],
        parent,
        body,
        randomTransform(rng),
        randomTransform(rng), {axis: Vec3(rng.signed(), rng.signed(), rng.signed() + 0.1)});
      bodies.push(body);
    }
    builder.couple("j4", "j3", 0.75, 0.1);
    final other = builder.addBody("other_root");
    builder.setRootPose(other, randomTransform(rng));
    final arm = builder.addBody("other_arm");
    builder.addJoint("k0",
      JointKind.Revolute,
      other,
      arm,
      randomTransform(rng),
      randomTransform(rng), {axis: Vec3(0, 0, 1)});
    builder.addFrame("tip", bodies[bodies.length - 1], randomTransform(rng));
    return builder.build();
  }

  static function randomTransform(rng:Rng):Transform3 {
    final ax = rng.signed();
    final ay = rng.signed();
    final az = rng.signed() + 0.1;
    final norm = Math.sqrt(ax * ax + ay * ay + az * az);
    return Transform3(rng.signed(), rng.signed(), rng.signed(), 0.0, 0.0, 0.0,
      1.0).compose(Transform3.axisAngle(ax / norm,
      ay / norm,
      az / norm,
      rng.signed() * 2.0));
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }
}

private class Rng {
  var state:Int;
  public function new(seed:Int) state = seed;
  public function signed():Float {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    return state / 2147483647.0 * 2.0 - 1.0;
  }
}
