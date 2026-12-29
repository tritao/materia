import materia.kinematics.ClosureKind;
import materia.kinematics.ClosureTask;
import materia.kinematics.DampedLeastSquares;
import materia.kinematics.FrameOrientation;
import materia.kinematics.FrameTask;
import materia.kinematics.JacobianLayout;
import materia.kinematics.JointKind;
import materia.kinematics.JointValue;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.KinematicStatus;
import materia.kinematics.LevenbergMarquardt;
import materia.kinematics.LookAtTask;
import materia.kinematics.PostureTask;
import materia.kinematics.PrioritizedSolver;
import materia.kinematics.RootDampingTask;
import materia.kinematics.RootMotion;
import materia.kinematics.SolverSupport;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.StepLimits;
import materia.kinematics.SwivelTask;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.test.Shards;

class KinematicsKitTests {
  static var assertions = 0;

  public static function main():Void {
    final everything = Shards.run([
      {name: "KinematicsKitTests", run: runCore},
      {name: "StepLimitTests", run: StepLimitTests.main},
      {name: "AssemblyConstraintSolverTests", run: AssemblyConstraintSolverTests.main}
    ]);
    if (everything) println('KinematicsKit tests passed ($assertions assertions)');
  }

  static function runCore():Void {
    testClearanceMotionBounds();
    testRelativeMotionReach();
    testKinematicPeriods();
    testTransformAlgebra();
    testPlanar2R();
    testPrismaticAndRootPose();
    testSnapshotStateChanges();
    testBranchingForest();
    testCouplings();
    testMultiLeaderCouplings();
    testJacobianMatchesFiniteDifferences();
    testCompileErrors();
    testClosuresAreNotTreeEdges();
    testDampedLeastSquaresReachesAndReports();
    testMaskedPositionAndAxisTasks();
    testPostureResolvesRedundancy();
    testClosureJacobiansMatchFiniteDifferences();
    testFourBarClosure();
    testDualArmTargets();
    testCameraLooksAtPart();
    testLargeAssemblyUsesActiveColumns();
    testNoAllocationPerIteration();
    testSwivelJacobian();
    testRelativeFrameTask();
    testPrioritizedSolver();
    testRootJacobianMatchesFiniteDifferences();
    testMobileManipulatorDrivesWhenTheArmCannotReach();
    testFloatingBodyIsPlacedExactly();
    testDampedLeastSquaresChecksItsLastStep();
    testTypedUnitsBoundary();
  }

  static function testTransformAlgebra():Void {
    final a = Transform3(0.3, -1.2, 2.0, 0.0, 0.0, 0.0, 1.0).compose(Transform3.axisAngle(0.0, 0.6, 0.8, 0.9));
    final b = Transform3(-0.5, 0.25, 1.0, 0.0, 0.0, 0.0, 1.0).compose(Transform3.axisAngle(1.0, 0.0, 0.0, -1.3));
    final identity = a.compose(a.inverse());
    check(near(identity.x, 0.0, 1e-12) && near(identity.y, 0.0, 1e-12) && near(identity.z, 0.0, 1e-12)
      && near(Math.abs(identity.qw),
      1.0,
      1e-12),
      "a · a⁻¹ is the identity");
    final p = a.compose(b).transformPoint(0.1, 0.2, 0.3);
    final inner = b.transformPoint(0.1, 0.2, 0.3);
    final q = a.transformPoint(inner.x, inner.y, inner.z);
    check(near(p.x, q.x, 1e-12) && near(p.y, q.y, 1e-12) && near(p.z, q.z, 1e-12), "(a · b)(p) = a(b(p))");
  }

  static function testClearanceMotionBounds():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("motion base");
    final rotary = builder.addBody("rotary");
    final slide = builder.addBody("slide");
    final work = builder.addBody("work");
    final z = Vec3(0, 0, 1);
    builder.addJoint("rotate", Revolute, base, rotary, Transform3.identity(), Transform3.identity(), {axis: z});
    builder.addJoint("slide",
      Prismatic,
      rotary,
      slide,
      Transform3.fromTranslation(0.5, 0, 0),
      Transform3.identity(), {axis: Vec3(1, 0, 0)});
    builder.addJoint("work rotate", Revolute, base, work, Transform3.fromTranslation(-0.3, 0, 0), Transform3.identity(),
      {axis: z});
    final flange = builder.addFrame("flange", slide, Transform3.fromTranslation(0.2, 0, 0));
    final reference = builder.addFrame("reference", work, Transform3.fromTranslation(0.1, 0, 0));
    final model = builder.build();
    final state = KinematicState(model, [0.4, 0.3, -0.2]);
    state.setRootPose(base, Transform3.fromTranslation(2, 3, 4));
    final dofs = [model.dofIndex("rotate"), model.dofIndex("work rotate")];
    final error = [0.1, 0.07];
    final offset = Transform3.fromTranslation(0.15, 0.02, 0);
    final bounds = materia.kinematics.ClearanceMotionBounds(model, dofs, state, error, flange, offset, reference);
    final envelope = materia.kinematics.ClearanceMotionEnvelope(model,
      state,
      {dofs: dofs, lower: [0.3, -0.27], upper: [0.5, -0.13]},
      {bodies: [slide], corners: [[0.35, 0.02, 0]]},
      {flangeFrame: flange, tcpOffset: offset, workFrame: reference});
    final first = KinematicSnapshot.of(state);
    final p = first.bodyPose(slide).transformPoint(0.35, 0.02, 0);
    final tcp = first.framePose(reference).inverse().compose(first.framePose(flange)).compose(offset);
    final radius = Math.sqrt(0.35 * 0.35 + 0.02 * 0.02);
    for (i in 0...21) {
      final moved = state.copy();
      moved.q[dofs[0]] += error[0] * (i / 10 - 1);
      moved.q[dofs[1]] += error[1] * Math.sin(i);
      final snapshot = KinematicSnapshot.of(moved);
      final point = snapshot.bodyPose(slide).transformPoint(0.35, 0.02, 0);
      final distance = Math.sqrt(Math.pow(point.x - p.x, 2) + Math.pow(point.y - p.y, 2) + Math.pow(point.z - p.z, 2));
      check(distance <= bounds.point(slide, radius) + 1e-12 && distance <= envelope.bounds(error)[0] + 1e-12,
        "kit body motion bounds contain actual motion with a held prismatic joint");
      final tip = snapshot.framePose(reference).inverse().compose(snapshot.framePose(flange)).compose(offset);
      final displacement = Math.sqrt(Math.pow(tip.x - tcp.x,
        2) + Math.pow(tip.y - tcp.y, 2) + Math.pow(tip.z - tcp.z, 2));
      check(displacement <= bounds.tcp() + 1e-12 && displacement <= envelope.tcp(error) + 1e-12,
        "kit TCP bounds contain actual motion relative to a moving work frame");
    }
  }

  static function testRelativeMotionReach():Void {
    final builder = KinematicModelBuilder();
    final root = builder.addBody("root");
    final shared = builder.addBody("shared");
    final a = builder.addBody("a");
    final b = builder.addBody("b");
    final carried = builder.addBody("carried");
    final foreign = builder.addBody("foreign");
    final z = Vec3(0, 0, 1);
    builder.addJoint("shared rotation", Revolute, root, shared, Transform3.fromTranslation(3, 0, 0),
      Transform3.identity(), {axis: z, lower: -3, upper: 3});
    builder.addJoint("a rotation", Revolute, shared, a, Transform3.fromTranslation(0.5, 0, 0), Transform3.identity(), {
      axis: z,
      lower: -2,
      upper: 2
    });
    builder.addJoint("b slide", Prismatic, shared, b, Transform3.fromTranslation(-0.5, 0, 0), Transform3.identity(), {
      axis: Vec3(1, 0, 0),
      lower: -0.4,
      upper: 0.4
    });
    builder.addJoint("payload mount", Fixed, a, carried, Transform3.fromTranslation(0.2, 0, 0), Transform3.identity(),
      {axis: z});
    builder.addJoint("foreign rotation", Revolute, root, foreign, Transform3.fromTranslation(-1, 0, 0),
      Transform3.identity(), {axis: z, lower: -2, upper: 2});
    // Sharing a source DOF is not sharing an ancestor transform: retain the follower below it.
    builder.couple("a rotation", "shared rotation", 0.25, 0.1);
    builder.couple("a rotation", "foreign rotation", -0.5, 0);
    final model = builder.build();
    final reach = materia.kinematics.RelativeMotionReach(model);
    final c = reach.coefficients(carried, 0.15, b, 0.1);
    final turn = model.dofIndex("shared rotation");
    final slide = model.dofIndex("b slide");
    final other = model.dofIndex("foreign rotation");
    check(c[turn] > 0 && c[turn] < 0.1, "common rotation cancels but its descendant affine follower remains");
    check(c[slide] == 1, "independent descendant slide retains its translation bound");
    check(c[other] > 0, "multi-source descendant follower keeps every source term");
    final rigid = reach.coefficients(a, 0.1, carried, 0.15);
    check([for (v in rigid) if (v != 0) v].length == 0, "a fixed carried body has zero relative motion");
    final external = reach.coefficients(carried, 0.15, foreign, 0.1);
    check(external[turn] > c[turn], "a different branch retains the otherwise common rotation");
    final origin = KinematicState(model);
    final initial = KinematicSnapshot.of(origin);
    final pa = initial.bodyPose(carried).transformPoint(0.1, 0.05, 0.01);
    final pb = initial.bodyPose(b).transformPoint(-0.05, 0.02, 0.03);
    final first = Math.sqrt(Math.pow(pa.x - pb.x, 2) + Math.pow(pa.y - pb.y, 2) + Math.pow(pa.z - pb.z, 2));
    for (i in 0...41) {
      for (j in 0...11) {
        final moved = origin.copy();
        moved.q[turn] = 2 * (i / 20 - 1);
        moved.q[slide] = 0.4 * (j / 5 - 1);
        moved.q[other] = 0.7 * Math.sin(i + j);
        final snapshot = KinematicSnapshot.of(moved);
        final qa = snapshot.bodyPose(carried).transformPoint(0.1, 0.05, 0.01);
        final qb = snapshot.bodyPose(b).transformPoint(-0.05, 0.02, 0.03);
        final distance = Math.sqrt(Math.pow(qa.x - qb.x, 2) + Math.pow(qa.y - qb.y, 2) + Math.pow(qa.z - qb.z, 2));
        var bound = 0.0;
        for (k in 0...c.length) bound += c[k] * Math.abs(moved.q[k]);
        check(Math.abs(distance - first) <= bound + 0.000000000001,
          "relative pair coefficients enclose actual FK separation with common motion, a slide and affine followers");
      }
    }
    var refused = false;
    try reach.coefficients(a, -1, b, 0.1) catch (_:Exception) refused = true;
    check(refused, "relative motion coefficients reject invalid geometry radii");
  }

  static function testKinematicPeriods():Void {
    for (ratio in [1.0, 0.5]) {
      final b = KinematicModelBuilder();
      final root = b.addBody("root");
      final drive = b.addBody("drive");
      final gear = b.addBody("gear");
      b.addJoint("drive", Revolute, root, drive, Transform3.identity(), Transform3.identity(), {
        axis: Vec3(0, 0, 1),
        lower: -20,
        upper: 20
      });
      b.addJoint("gear", Revolute, drive, gear, Transform3.fromTranslation(0.2, 0, 0), Transform3.identity(), {
        axis: Vec3(0, 0, 1),
        lower: -20,
        upper: 20
      });
      b.couple("gear", "drive", ratio, 0.1);
      final model = b.build();
      check(materia.kinematics.KinematicPeriods.equivalent(model, [0.0], [2 * Math.PI]) == (ratio == 1),
        "a rotary turn must also preserve its fractional geared follower");
      check(materia.kinematics.KinematicPeriods.equivalent(model, [0.0], [4 * Math.PI]),
        "two turns preserve a half-speed mechanical follower");
      final first = KinematicSnapshot.of(KinematicState(model, [0.0]));
      final next = KinematicSnapshot.of(KinematicState(model, [4 * Math.PI]));
      for (body in 0...model.bodyCount()) {
        for (point in [[0.0, 0.0, 0.0], [0.1, 0.2, 0.3]]) {
          final a = first.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          final c = next.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          check(Math.abs(a.x - c.x) + Math.abs(a.y - c.y) + Math.abs(a.z - c.z) < 0.000000001,
            "certified periodic coordinates preserve full FK, beyond just the tool frame");
        }
      }
    }
    final b = KinematicModelBuilder();
    final root = b.addBody("root");
    final drive = b.addBody("drive");
    final slide = b.addBody("slide");
    b.addJoint("drive", Revolute, root, drive, Transform3.identity(), Transform3.identity(), {
      axis: Vec3(0, 0, 1),
      lower: -20,
      upper: 20
    });
    b.addJoint("slide", Prismatic, drive, slide, Transform3.identity(), Transform3.identity(), {
      axis: Vec3(1, 0, 0),
      lower: -1,
      upper: 1
    });
    b.couple("slide", "drive", 0.01, 0);
    final model = b.build();
    check(!materia.kinematics.KinematicPeriods.equivalent(model, [0.0], [2 * Math.PI]),
      "a driven translation prevents wrapping its rotary source");
    check(materia.kinematics.KinematicPeriods.equivalent(model, [0.3], [0.3]),
      "identical coordinates retain every mechanical pose");
    var refused = false;
    try materia.kinematics.KinematicPeriods.equivalent(model, [0.0], [Math.NaN]) catch (_:Exception) refused = true;
    check(refused, "nonfinite periodic configurations are refused");
    check(!materia.kinematics.KinematicPeriods.equivalent(model, [-1e308], [1e308]),
      "a nonrepresentable periodic coordinate difference cannot certify equivalent geometry");
  }

  static function testPlanar2R():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final link1 = builder.addBody("link1");
    final link2 = builder.addBody("link2");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("j1", JointKind.Revolute, base, link1, Transform3.identity(), Transform3.identity(), {axis: z});
    builder.addJoint("j2",
      JointKind.Revolute,
      link1,
      link2,
      Transform3.fromTranslation(1.0, 0.0, 0.0),
      Transform3.identity(), {axis: z});
    final tip = builder.addFrame("tip", link2, Transform3.fromTranslation(0.7, 0.0, 0.0));
    final model = builder.build();
    check(model.dofCount() == 2, "planar 2R has two DOFs");
    final state = KinematicState(model);
    final snapshot = KinematicSnapshot(model);
    for (sample in [[0.0, 0.0], [0.4, -0.9], [-1.2, 0.6], [Math.PI * 0.5, Math.PI * 0.25]]) {
      state.q[0] = sample[0];
      state.q[1] = sample[1];
      snapshot.evaluate(state);
      final pose = snapshot.framePose(tip);
      check(near(pose.x, Math.cos(sample[0]) + 0.7 * Math.cos(sample[0] + sample[1]), 1e-12) && near(pose.y,
        Math.sin(sample[0]) + 0.7 * Math.sin(sample[0] + sample[1]),
        1e-12) && near(pose.z,
        0.0,
        1e-12),
        "planar 2R tip matches the closed form");
      check(near(2.0 * Math.atan2(pose.qz, pose.qw), sample[0] + sample[1], 1e-12), "planar 2R tip yaw is q1 + q2");
    }
  }

  static function testPrismaticAndRootPose():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final carriage = builder.addBody("carriage");
    builder.setRootPose(base, Transform3.fromTranslation(10.0, 0.0, 0.0));
    builder.addJoint("slide",
      JointKind.Prismatic,
      base,
      carriage,
      Transform3.axisAngle(0.0, 0.0, 1.0, Math.PI * 0.5),
      Transform3.fromTranslation(0.0, 0.0, -1.0), {axis: Vec3(2.0, 0.0, 0.0), lower: -5.0, upper: 5.0});
    final model = builder.build();
    check(model.dofLower[0] == -5.0 && model.dofUpper[0] == 5.0, "prismatic limits become the DOF range");
    final state = KinematicState(model, [3.0]);
    var pose = KinematicSnapshot.of(state).bodyPose(carriage);
    // The joint frame is turned 90° about Z, so its X axis points along world Y.
    check(near(pose.x, 10.0, 1e-12) && near(pose.y, 3.0, 1e-12) && near(pose.z, -1.0, 1e-12),
      "prismatic motion follows the normalized axis in the joint frame, after the root pose");
    state.setRootPose(base, Transform3.identity());
    pose = KinematicSnapshot.of(state).bodyPose(carriage);
    check(near(pose.x, 0.0, 1e-12) && near(pose.y, 3.0, 1e-12), "a state root pose overrides the model's");
    rejects(() -> state.setRootPose(carriage, Transform3.identity()), "only roots take root poses");
  }

  static function testSnapshotStateChanges():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final carriage = builder.addBody("carriage");
    final otherRoot = builder.addBody("other-root");
    builder.addJoint("slide",
      JointKind.Prismatic,
      base,
      carriage,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(1.0, 0.0, 0.0)});
    final tip = builder.addFrame("tip", carriage, Transform3.fromTranslation(0.0, 0.2, 0.0));
    final model = builder.build();
    final state = KinematicState(model, [0.3]);
    final snapshot = KinematicSnapshot(model);
    function compare(current:KinematicState):Void {
      snapshot.evaluate(current);
      final fresh = KinematicSnapshot.of(current);
      for (body in 0...model.bodyCount()) {
        final actual = snapshot.bodyPose(body);
        final expected = fresh.bodyPose(body);
        check(near(actual.x,
          expected.x, 1e-12) && near(actual.y, expected.y, 1e-12) && near(actual.z, expected.z, 1e-12)
          && near(actual.qx,
          expected.qx,
          1e-12) && near(actual.qy,
          expected.qy,
          1e-12) && near(actual.qz,
          expected.qz,
          1e-12) && near(actual.qw,
          expected.qw,
          1e-12),
          "reused snapshots match fresh evaluation across state changes");
      }
      final actual = snapshot.frameJacobian(tip);
      final expected = fresh.frameJacobian(tip);
      for (i in 0...actual.length) {
        check(near(actual[i], expected[i], 1e-12),
          "cached joint origins and axes remain current");
      }
    }
    compare(state);
    compare(state); // Identical object and values.
    compare(state.copy()); // Different object, identical configuration.
    state.q[0] = 0.7; // In-place mutations must invalidate the snapshot.
    compare(state);
    state.setRootPose(base, Transform3.fromTranslation(2.0, 3.0, 0.0).compose(Transform3.axisAngle(0, 0, 1, 0.5)));
    compare(state);
    compare(state.copy());
    state.setRootPose(otherRoot, Transform3.fromTranslation(-1.0, 0.0, 0.0));
    compare(state); // A root unrelated to the tool still changes body poses.
    compare(KinematicState(model, [0.7])); // Restore model roots at the same q.
    state.q[0] = 0.3;
    compare(state); // Restore earlier q with different root overrides.
    state.q.push(0.0);
    rejects(() -> snapshot.evaluate(state), "cached evaluation still validates state dimensions");
    state.q.pop();
    compare(state);
  }

  static function testBranchingForest():Void {
    final builder = KinematicModelBuilder();
    final torso = builder.addBody("torso");
    final left = builder.addBody("left");
    final right = builder.addBody("right");
    final table = builder.addBody("table");
    final lid = builder.addBody("lid");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("left_shoulder",
      JointKind.Revolute,
      torso,
      left,
      Transform3.fromTranslation(0.0, 0.5, 0.0),
      Transform3.identity(), {axis: z});
    builder.addJoint("right_shoulder",
      JointKind.Revolute,
      torso,
      right,
      Transform3.fromTranslation(0.0, -0.5, 0.0),
      Transform3.identity(), {axis: z});
    builder.setRootPose(table, Transform3.fromTranslation(3.0, 0.0, 0.0));
    builder.addJoint("hinge",
      JointKind.Revolute,
      table,
      lid,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(1.0, 0.0, 0.0)});
    final leftHand = builder.addFrame("left_hand", left, Transform3.fromTranslation(1.0, 0.0, 0.0));
    final rightHand = builder.addFrame("right_hand", right, Transform3.fromTranslation(1.0, 0.0, 0.0));
    final model = builder.build();
    check(model.dofCount() == 3, "forest exposes every tree DOF");
    final snapshot = KinematicSnapshot.of(KinematicState(model, [Math.PI * 0.5, -Math.PI * 0.5, 0.2]));
    final l = snapshot.framePose(leftHand);
    final r = snapshot.framePose(rightHand);
    check(near(l.x, 0.0, 1e-12) && near(l.y, 1.5, 1e-12), "left branch tip");
    check(near(r.x, 0.0, 1e-12) && near(r.y, -1.5, 1e-12), "right branch tip");
    check(near(snapshot.bodyPose(lid).x, 3.0, 1e-12), "second root is placed by its own pose");
    final jacobian = snapshot.frameJacobian(leftHand);
    check(jacobian[1] == 0.0 && jacobian[2] == 0.0, "a branch tip does not move with the other branch's DOFs");
  }

  static function testCouplings():Void {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final gearA = builder.addBody("gear_a");
    final gearB = builder.addBody("gear_b");
    final gearC = builder.addBody("gear_c");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("a", JointKind.Revolute, base, gearA, Transform3.identity(), Transform3.identity(), {
      axis: z,
      lower: -2.0,
      upper: 2.0
    });
    builder.addJoint("b",
      JointKind.Revolute,
      base,
      gearB,
      Transform3.fromTranslation(1.0, 0.0, 0.0),
      Transform3.identity(), {axis: z, lower: -1.0, upper: 3.0});
    builder.addJoint("c",
      JointKind.Revolute,
      base,
      gearC,
      Transform3.fromTranslation(2.0, 0.0, 0.0),
      Transform3.identity(), {axis: z});
    // Chain c <- b <- a, declared target-first to exercise ordering.
    builder.couple("c", "b", 2.0, 0.5);
    builder.couple("b", "a", -0.5, 0.0);
    final model = builder.build();
    check(model.dofCount() == 1 && model.dofId(0) == "a", "coupled joints share their source's DOF");
    check(model.dofIndex("b") == -1, "a coupled joint has no DOF of its own");
    // b = -0.5 a in [-1, 3] gives a in [-6, 2]; with a's own [-2, 2] the range is [-2, 2].
    check(near(model.dofLower[0], -2.0, 1e-12) && near(model.dofUpper[0], 2.0, 1e-12),
      "coupled limits narrow the source range only where tighter");
    final snapshot = KinematicSnapshot.of(KinematicState(model, [1.0]));
    check(near(snapshot.jointValue(model.jointIndex("b")), -0.5, 1e-15), "b follows a");
    check(near(snapshot.jointValue(model.jointIndex("c")), -0.5, 1e-15), "c follows b: 2 * -0.5 + 0.5");
    check(model.jointScale[model.jointIndex("c")] == -1.0, "c's Jacobian scale is the ratio product");

    final tight = KinematicModelBuilder();
    final tb = tight.addBody("base");
    final t1 = tight.addBody("one");
    final t2 = tight.addBody("two");
    tight.addJoint("p", JointKind.Revolute, tb, t1, Transform3.identity(), Transform3.identity(), {
      axis: z,
      lower: -2.0,
      upper: 2.0
    });
    tight.addJoint("q", JointKind.Revolute, tb, t2, Transform3.identity(), Transform3.identity(), {
      axis: z,
      lower: 0.0,
      upper: 1.0
    });
    tight.couple("q", "p", 1.0, 0.0);
    final tightModel = tight.build();
    check(tightModel.dofLower[0] == 0.0 && tightModel.dofUpper[0] == 1.0, "tighter coupled limits win");
  }

  static function testMultiLeaderCouplings():Void {
    // A CoreXY head: slides x and y; belt joints a = x + y, b = x - y, and a joint following a.
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final bx = builder.addBody("bx");
    final head = builder.addBody("head");
    final ba = builder.addBody("ba");
    final bb = builder.addBody("bb");
    final bc = builder.addBody("bc");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("x",
      JointKind.Prismatic,
      base,
      bx,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(1.0, 0.0, 0.0), lower: -1.0, upper: 1.0});
    builder.addJoint("y",
      JointKind.Prismatic,
      bx,
      head,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(0.0, 1.0, 0.0), lower: -1.0, upper: 1.0});
    builder.addJoint("a", JointKind.Revolute, base, ba, Transform3.identity(), Transform3.identity(), {axis: z});
    builder.addJoint("b", JointKind.Revolute, base, bb, Transform3.identity(), Transform3.identity(), {axis: z});
    builder.addJoint("c", JointKind.Revolute, base, bc, Transform3.identity(), Transform3.identity(), {axis: z});
    final tip = builder.addFrame("tip", ba, Transform3.fromTranslation(1.0, 0.0, 0.0));
    builder.couple("a", "x", 1.0, 0.0);
    builder.couple("a", "y", 1.0, 0.25);
    builder.couple("b", "x", 1.0, 0.0);
    builder.couple("b", "y", -1.0, 0.0);
    builder.couple("c", "a", 2.0, 0.0);
    final model = builder.build();
    check(model.dofCount() == 2, "the leaders are the only DOFs");
    final snapshot = KinematicSnapshot.of(KinematicState(model, [0.5, 0.25]));
    check(near(snapshot.jointValue(model.jointIndex("a")), 1.0, 1e-15), "a = x + y + offset");
    check(near(snapshot.jointValue(model.jointIndex("b")), 0.25, 1e-15), "b = x - y");
    check(near(snapshot.jointValue(model.jointIndex("c")), 2.0, 1e-15), "c follows the combined a");
    final ia = model.jointIndex("a");
    check(model.jointTermStart[ia + 1] - model.jointTermStart[ia] == 2, "a sums two terms");
    check(model.dofIndex("a") == -1, "a combined joint has no DOF of its own");
    final jacobian = snapshot.frameJacobian(tip);
    // Rotating about z by a = x + y moves the tip along y: d(tipY)/dx = d(tipY)/dy = cos(a).
    check(near(jacobian[model.dofCount() + 0], Math.cos(1.0), 1e-12) && near(jacobian[model.dofCount() + 1],
      Math.cos(1.0),
      1e-12),
      "a combined joint's Jacobian sums its terms");
    final state = KinematicState(model, [0.5, 0.25]);
    for (q in [[0.6, 0.15], [0.6, 0.15], [-0.2, 0.15], [0.5, 0.25]]) {
      state.q[0] = q[0];
      state.q[1] = q[1];
      snapshot.evaluate(state);
      final fresh = KinematicSnapshot.of(state);
      for (joint in 0...model.jointCount()) {
        check(near(snapshot.jointValue(joint), fresh.jointValue(joint), 1e-15),
          "snapshot reuse updates every combined and downstream coupled joint");
      }
      final actual = snapshot.framePose(tip);
      final expected = fresh.framePose(tip);
      check(near(actual.x, expected.x, 1e-12) && near(actual.y, expected.y, 1e-12),
        "DOF changes invalidate snapshots even when a combined joint's value is unchanged");
    }
    var threw = false;
    final twice = KinematicModelBuilder();
    final tb = twice.addBody("base");
    final t1 = twice.addBody("one");
    final t2 = twice.addBody("two");
    twice.addJoint("p", JointKind.Revolute, tb, t1, Transform3.identity(), Transform3.identity(), {axis: z});
    twice.addJoint("q", JointKind.Revolute, tb, t2, Transform3.identity(), Transform3.identity(), {axis: z});
    twice.couple("p", "q", 1.0, 0.0);
    twice.couple("q", "p", 1.0, 0.0);
    try twice.build() catch (_:Exception) threw = true;
    check(threw, "terms that form a cycle are rejected");
  }

  static function testJacobianMatchesFiniteDifferences():Void {
    final rng = Rng(7);
    final builder = KinematicModelBuilder();
    final bodies = [builder.addBody("b0")];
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
      final body = builder.addBody('b${i + 1}');
      // Mostly a chain, with one side branch hanging off b2.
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
    final tip = builder.addFrame("tip", bodies[bodies.length - 1], randomTransform(rng));
    final side = builder.addFrame("side", bodies[6], randomTransform(rng));
    final model = builder.build();
    final n = model.dofCount();
    check(n == 5, "fixture has five DOFs (one fixed, one coupled)");
    final q = [for (_ in 0...n) rng.signed()];
    final snapshot = KinematicSnapshot.of(KinematicState(model, q));
    final plus = KinematicSnapshot(model);
    final minus = KinematicSnapshot(model);
    final eps = 1e-6;
    for (frame in [tip, side]) {
      final jacobian = snapshot.frameJacobian(frame);
      for (dof in 0...n) {
        final qp = q.copy();
        qp[dof] += eps;
        final qm = q.copy();
        qm[dof] -= eps;
        plus.evaluate(KinematicState(model, qp));
        minus.evaluate(KinematicState(model, qm));
        final a = minus.framePose(frame);
        final b = plus.framePose(frame);
        final w = logMap(a, b);
        final numeric = [
          (b.x - a.x) / (2 * eps),
          (b.y - a.y) / (2 * eps),
          (b.z - a.z) / (2 * eps),
          w.x / (2 * eps),
          w.y / (2 * eps),
          w.z / (2 * eps)
        ];
        for (row in 0...6) {
          check(near(jacobian[row * n + dof], numeric[row], 1e-6),
            'Jacobian row $row, DOF $dof of frame ${model.frameIds[frame]} matches central differences');
        }
      }
    }
    // A point Jacobian at an offset point is the frame Jacobian shifted by ω × r.
    final pose = snapshot.framePose(tip);
    final px = pose.x + 0.3;
    final py = pose.y - 0.2;
    final pz = pose.z + 0.4;
    final atPoint = snapshot.pointJacobian(model.frameBody[tip], px, py, pz);
    final shortBuffer = [9.0];
    final grown = snapshot.pointJacobian(model.frameBody[tip], px, py, pz, shortBuffer);
    check(grown == shortBuffer && grown.length == 6 * n, "point Jacobian grows the supplied buffer in place");
    for (i in 0...grown.length) check(grown[i] == atPoint[i], "grown point Jacobian matches a fresh result");
    final atFrame = snapshot.frameJacobian(tip);
    for (dof in 0...n) {
      final wx = atFrame[3 * n + dof];
      final wy = atFrame[4 * n + dof];
      final wz = atFrame[5 * n + dof];
      check(near(atPoint[dof], atFrame[dof] + wy * 0.4 - wz * -0.2, 1e-12) && near(atPoint[n + dof],
        atFrame[n + dof] + wz * 0.3 - wx * 0.4,
        1e-12) && near(atPoint[2 * n + dof],
        atFrame[2 * n + dof] + wx * -0.2 - wy * 0.3,
        1e-12),
        'point Jacobian column $dof is the shifted frame Jacobian');
    }
    final reused = [for (_ in 0...100) 9.0];
    snapshot.frameJacobian(tip, reused);
    check(reused.length == 6 * n && reused[0] == atFrame[0], "a supplied output array is resized and filled");
  }

  static function testCompileErrors():Void {
    final z = Vec3(0.0, 0.0, 1.0);
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c"), d = b.addBody("d");
      b.addJoint("one", JointKind.Fixed, a, d, Transform3.identity(), Transform3.identity());
      b.addJoint("two", JointKind.Fixed, c, d, Transform3.identity(), Transform3.identity());
      b.build();
    }, "a body with two parent joints is rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c");
      b.addJoint("one", JointKind.Fixed, a, c, Transform3.identity(), Transform3.identity());
      b.addJoint("two", JointKind.Fixed, c, a, Transform3.identity(), Transform3.identity());
      b.build();
    }, "a cycle is rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c");
      b.addJoint("one", JointKind.Revolute, a, c, Transform3.identity(), Transform3.identity(), {axis: Vec3(0, 0, 0)});
    }, "a zero axis is rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c"), d = b.addBody("d");
      b.addJoint("one", JointKind.Revolute, a, c, Transform3.identity(), Transform3.identity(), {axis: z});
      b.addJoint("two", JointKind.Revolute, a, d, Transform3.identity(), Transform3.identity(), {axis: z});
      b.couple("two", "one", 1.0, 0.0);
      b.couple("two", "one", 2.0, 0.0);
      b.build();
    }, "a joint driven by two couplings is rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c"), d = b.addBody("d");
      b.addJoint("one", JointKind.Revolute, a, c, Transform3.identity(), Transform3.identity(), {axis: z});
      b.addJoint("two", JointKind.Revolute, a, d, Transform3.identity(), Transform3.identity(), {axis: z});
      b.couple("two", "one", 1.0, 0.0);
      b.couple("one", "two", 1.0, 0.0);
      b.build();
    }, "a coupling cycle is rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      b.addBody("a");
      b.addBody("a");
    }, "duplicate body IDs are rejected");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a"), c = b.addBody("c");
      b.addJoint("one", JointKind.Fixed, a, c, Transform3(0, 0, 0, 0, 0, 0, 2), Transform3.identity());
    }, "a non-unit quaternion is rejected");
  }

  static function testClosuresAreNotTreeEdges():Void {
    final builder = KinematicModelBuilder();
    final ground = builder.addBody("ground");
    final crank = builder.addBody("crank");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("pivot", JointKind.Revolute, ground, crank, Transform3.identity(), Transform3.identity(),
      {axis: z});
    final pin = builder.addFrame("pin", crank, Transform3.fromTranslation(1.0, 0.0, 0.0));
    final anchor = builder.addFrame("anchor", ground, Transform3.fromTranslation(1.0, 0.0, 0.0));
    builder.addClosure("loop", ClosureKind.Revolute, pin, anchor, z, 1e-3);
    final model = builder.build();
    check(model.closureCount() == 1 && model.closureIndex("loop") == 0, "closures are recorded");
    check(model.bodyParentJoint[ground] == -1, "a closure does not make its body a child");
    rejects(() -> {
      final b = KinematicModelBuilder();
      final a = b.addBody("a");
      final f = b.addFrame("f", a, Transform3.identity());
      b.addClosure("bad", ClosureKind.Revolute, f, f);
    }, "a revolute closure needs an axis");
  }

  static function planarArm(links:Array<Float>):KinematicModel {
    final builder = KinematicModelBuilder();
    var previous = builder.addBody("base");
    final z = Vec3(0.0, 0.0, 1.0);
    var reach = 0.0;
    for (i in 0...links.length) {
      final body = builder.addBody('link$i');
      builder.addJoint('j$i',
        JointKind.Revolute,
        previous,
        body,
        Transform3.fromTranslation(reach, 0.0, 0.0),
        Transform3.identity(), {axis: z, lower: -3.0, upper: 3.0});
      reach = links[i];
      previous = body;
    }
    builder.addFrame("tip", previous, Transform3.fromTranslation(reach, 0.0, 0.0));
    return builder.build();
  }

  static function testDampedLeastSquaresReachesAndReports():Void {
    final model = planarArm([1.0, 0.7]);
    final tip = model.frameIndex("tip");
    final truth = KinematicSnapshot.of(KinematicState(model, [0.5, -0.8])).framePose(tip);
    final problem = KinematicProblem(model).add(FrameTask.atFrame(model, tip, truth, 1e-6, 1e-6));
    final solution = DampedLeastSquares.solve(problem, KinematicState(model, [0.3, -0.4]), {
      maxIterations: 200,
      damping: 0.01
    });
    check(solution.status == KinematicStatus.Converged && solution.tasks[0].positionError <= 1e-6,
      "DLS reaches a reachable planar pose");
    check(solution.rank == 2 && solution.freeDofs == 0, "a planar pose task has full rank over two DOFs");

    final far = Transform3.fromTranslation(10.0, 0.0, 0.0);
    final unreachable = DampedLeastSquares.solve(KinematicProblem(model).add(FrameTask.atFrame(model,
      tip,
      far,
      1e-6,
      1e-6, {positionAxes: FrameTask.AXIS_X | FrameTask.AXIS_Y, orientation: FrameOrientation.Free})),
      KinematicState(model, [0.3, 0.2]), {maxIterations: 25, damping: 0.02});
    check(unreachable.status == KinematicStatus.IterationLimit && unreachable.iterations == 25,
      "an unreachable target reports the iteration limit");
    check(unreachable.unsatisfied()[0] == "tip", "the solution names the unmet task");

    final seed = KinematicState(model, [0.3, -0.4]);
    DampedLeastSquares.solve(problem, seed);
    check(seed.q[0] == 0.3 && seed.q[1] == -0.4, "solvers leave the seed untouched");
  }

  static function testMaskedPositionAndAxisTasks():Void {
    // Three planar links: a position-only target leaves one DOF free.
    final model = planarArm([1.0, 0.8, 0.5]);
    final tip = model.frameIndex("tip");
    final target = Transform3(1.2, 0.9, 0.0, 0.0, 0.0, 0.0, 1.0);
    final solution = LevenbergMarquardt.solve(KinematicProblem(model).add(FrameTask.atFrame(model,
      tip,
      target,
      1e-8,
      1e-8, {positionAxes: FrameTask.AXIS_X | FrameTask.AXIS_Y, orientation: FrameOrientation.Free})),
      KinematicState(model, [0.2, 0.3, 0.1]));
    final pose = KinematicSnapshot.of(solution.state).framePose(tip);
    check(solution.converged() && near(pose.x, 1.2, 1e-7) && near(pose.y, 0.9, 1e-7), "a position-only task converges");
    check(solution.rank == 2 && solution.freeDofs == 1, "the unconstrained orientation shows up as one free DOF");

    // A spatial wrist: align the tool's Z with a target Z and ignore roll about it.
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final bodies = [base];
    final axes = [
      Vec3(0, 0, 1),
      Vec3(0, 1, 0),
      Vec3(0, 1, 0),
      Vec3(1, 0, 0),
      Vec3(0, 1, 0),
      Vec3(1, 0, 0)
    ];
    for (i in 0...6) {
      final body = builder.addBody('w$i');
      builder.addJoint('w$i',
        JointKind.Revolute,
        bodies[i],
        body,
        Transform3.fromTranslation(i == 1 ? 0.0 : 0.3, 0.0, i == 0 ? 0.4 : 0.0),
        Transform3.identity(), {axis: axes[i]});
      bodies.push(body);
    }
    final tool = builder.addFrame("tool", bodies[6], Transform3.fromTranslation(0.1, 0.0, 0.0));
    final arm = builder.build();
    final goal = KinematicSnapshot.of(KinematicState(arm, [0.4, -0.3, 0.6, 0.2, -0.5, 1.1])).framePose(tool);
    final rolled = goal.compose(Transform3.axisAngle(0.0, 0.0, 1.0, 1.3));
    final aligned = LevenbergMarquardt.solve(KinematicProblem(arm).add(FrameTask.atFrame(arm,
      tool,
      rolled,
      1e-8,
      1e-8, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Axis(0, 0, 1)})),
      KinematicState(arm, [0.3, -0.2, 0.5, 0.0, -0.4, 0.2]));
    final reached = KinematicSnapshot.of(aligned.state).framePose(tool);
    final z = reached.transformVector(0, 0, 1);
    final goalZ = rolled.transformVector(0, 0, 1);
    check(aligned.converged() && near(z.x * goalZ.x + z.y * goalZ.y + z.z * goalZ.z, 1.0, 1e-12),
      "an axis task aligns the tool Z");
    check(aligned.freeDofs == 1, "roll about the aligned axis is left free");
  }

  static function testPostureResolvesRedundancy():Void {
    final model = planarArm([1.0, 0.8, 0.5]);
    final tip = model.frameIndex("tip");
    final target = Transform3(1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    function solveNear(posture:Array<Float>):Array<Float> {
      final problem = KinematicProblem(model).add(FrameTask.atFrame(model,
        tip,
        target,
        1e-6,
        1e-6,
        {positionAxes: FrameTask.AXIS_X | FrameTask.AXIS_Y, orientation: FrameOrientation.Free})).add(PostureTask(model,
        posture,
        1e-3));
      final solution = DampedLeastSquares.solve(problem, KinematicState(model, posture), {
        maxIterations: 500,
        damping: 0.01
      });
      check(solution.converged(), "a soft posture task does not block convergence");
      return solution.state.q;
    }
    final elbowUp = solveNear([0.2, 1.2, 0.8]);
    final elbowDown = solveNear([1.4, -1.2, -0.3]);
    check(elbowUp[1] > 0.0 && elbowDown[1] < 0.0, "the posture preference picks the elbow branch");
  }

  static function testClosureJacobiansMatchFiniteDifferences():Void {
    final rng = Rng(3);
    for (kind in [ClosureKind.Fixed, ClosureKind.Revolute, ClosureKind.Prismatic]) {
      final builder = KinematicModelBuilder();
      final root = builder.addBody("root");
      final left = builder.addBody("left");
      final leftTip = builder.addBody("left_tip");
      final right = builder.addBody("right");
      builder.addJoint("l1",
        JointKind.Revolute,
        root,
        left,
        randomTransform(rng),
        randomTransform(rng), {axis: Vec3(0, 0, 1)});
      builder.addJoint("l2",
        JointKind.Prismatic,
        left,
        leftTip,
        randomTransform(rng),
        randomTransform(rng), {axis: Vec3(1, 0, 0)});
      builder.addJoint("r1",
        JointKind.Revolute,
        root,
        right,
        randomTransform(rng),
        randomTransform(rng), {axis: Vec3(0, 1, 0)});
      final a = builder.addFrame("a", leftTip, randomTransform(rng));
      final b = builder.addFrame("b", right, randomTransform(rng));
      builder.addClosure("loop", kind, a, b, Vec3(0.2, -0.4, 1.0));
      final model = builder.build();
      final task = ClosureTask(model, 0, 1.0, 1.0);
      final rows = task.rowCount();
      final n = model.dofCount();
      final q = [rng.signed(), rng.signed(), rng.signed()];
      final residual = [for (_ in 0...rows) 0.0];
      final jacobian = [for (_ in 0...rows * n) 0.0];
      final snapshot = KinematicSnapshot(model);
      final state = KinematicState(model, q);
      final layout = JacobianLayout.all(model);
      snapshot.evaluate(state);
      task.evaluate(state, snapshot, layout, residual, jacobian, 0);
      final plus = residual.copy();
      final minus = residual.copy();
      final scratch = jacobian.copy();
      // Rows whose Jacobian is exact away from closure: all six for Fixed, the three position rows for Revolute.
      final exactRows = if (kind == ClosureKind.Fixed) 6 else if (kind == ClosureKind.Revolute) 3 else 0;
      for (dof in 0...n) {
        final eps = 1e-6;
        final qp = q.copy();
        qp[dof] += eps;
        final qm = q.copy();
        qm[dof] -= eps;
        final sp = KinematicState(model, qp);
        final sm = KinematicState(model, qm);
        snapshot.evaluate(sp);
        task.evaluate(sp, snapshot, layout, plus, scratch, 0);
        snapshot.evaluate(sm);
        task.evaluate(sm, snapshot, layout, minus, scratch, 0);
        for (row in 0...exactRows) {
          check(near(-(plus[row] - minus[row]) / (2 * eps), jacobian[row * n + dof], 1e-6),
            'closure ${kind} row $row DOF $dof Jacobian matches central differences');
        }
      }
    }
  }

  /**
   * Crank-rocker four-bar: ground pivots 2 apart, crank 1, coupler 2.2, rocker 1.5.
   * The crank is driven; coupler and rocker angles are solved.
   */
  static function fourBar(?rockerLower:Float, ?rockerUpper:Float):KinematicModel {
    final builder = KinematicModelBuilder();
    final ground = builder.addBody("ground");
    final crank = builder.addBody("crank");
    final coupler = builder.addBody("coupler");
    final rocker = builder.addBody("rocker");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("crank", JointKind.Revolute, ground, crank, Transform3.identity(), Transform3.identity(),
      {axis: z});
    builder.addJoint("coupler",
      JointKind.Revolute,
      crank,
      coupler,
      Transform3.fromTranslation(1.0, 0.0, 0.0),
      Transform3.identity(), {axis: z});
    builder.addJoint("rocker",
      JointKind.Revolute,
      ground,
      rocker,
      Transform3.fromTranslation(2.0, 0.0, 0.0),
      Transform3.identity(), {axis: z, lower: rockerLower, upper: rockerUpper});
    final couplerEnd = builder.addFrame("coupler_end", coupler, Transform3.fromTranslation(2.2, 0.0, 0.0));
    final rockerEnd = builder.addFrame("rocker_end", rocker, Transform3.fromTranslation(1.5, 0.0, 0.0));
    builder.addClosure("pin", ClosureKind.Revolute, couplerEnd, rockerEnd, z);
    return builder.build();
  }

  static function testFourBarClosure():Void {
    final model = fourBar();
    function solve(target:KinematicModel, crank:Float, seed:Array<Float>) {
      final problem = KinematicProblem(target).setActiveDofs([target.dofIndex("coupler"),
        target.dofIndex("rocker")]).add(ClosureTask(target,
        0,
        1e-9,
        1e-9));
      return LevenbergMarquardt.solve(problem, KinematicState(target, [crank, seed[0], seed[1]]));
    }
    final closed = solve(model, 0.6, [0.2, 1.4]);
    check(closed.converged() && closed.freeDofs == 0 && closed.state.q[0] == 0.6,
      "the four-bar closes with the crank held at its seed");
    final snapshot = KinematicSnapshot.of(closed.state);
    final a = snapshot.framePose(model.frameIndex("coupler_end"));
    final b = snapshot.framePose(model.frameIndex("rocker_end"));
    check(near(a.x, b.x, 1e-8) && near(a.y, b.y, 1e-8), "the coupler and rocker ends meet");

    // A 5.0 coupler cannot close: the residual stops at a stationary configuration.
    final builder = KinematicModelBuilder();
    final ground = builder.addBody("ground");
    final link = builder.addBody("link");
    final z = Vec3(0.0, 0.0, 1.0);
    builder.addJoint("swing", JointKind.Revolute, ground, link, Transform3.identity(), Transform3.identity(),
      {axis: z});
    final end = builder.addFrame("end", link, Transform3.fromTranslation(1.0, 0.0, 0.0));
    final anchor = builder.addFrame("anchor", ground, Transform3.fromTranslation(5.0, 0.0, 0.0));
    builder.addClosure("pin", ClosureKind.Revolute, end, anchor, z);
    final impossible = builder.build();
    final conflicting =
      LevenbergMarquardt.solve(KinematicProblem(impossible).add(ClosureTask(impossible, 0, 1e-9, 1e-9)),
      KinematicState(impossible, [0.3]));
    check(conflicting.status == KinematicStatus.Conflicting && conflicting.unsatisfied()[0] == "pin",
      "an unclosable loop reports Conflicting and names the closure");

    // Limit the rocker below the angle it needs.
    final limited = fourBar(1.8, 2.0);
    final blocked = solve(limited, 0.6, [0.2, 1.9]);
    final needs = closed.state.q[2];
    check(needs < 1.8, 'fixture sanity: the closed rocker angle $needs is below the limit');
    check(blocked.status == KinematicStatus.LimitBlocked && blocked.limitHits.contains(limited.dofIndex("rocker")),
      "a limit in the way reports LimitBlocked and the limited DOF");
  }

  /** Torso yaw, then two 3-joint planar-ish arms offset ±0.3 along Y, with hand frames. */
  static function dualArm():KinematicModel {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final torso = builder.addBody("torso");
    final z = Vec3(0, 0, 1);
    final y = Vec3(0, 1, 0);
    builder.addJoint("torso",
      JointKind.Revolute,
      base,
      torso,
      Transform3.fromTranslation(0, 0, 1.0),
      Transform3.identity(), {axis: z, lower: -1.5, upper: 1.5});
    for (side in ["left", "right"]) {
      var previous = torso;
      final offsets = [
        Transform3.fromTranslation(0, side == "left" ? 0.3 : -0.3, 0.2),
        Transform3.fromTranslation(0.3, 0, 0),
        Transform3.fromTranslation(0.25, 0, 0)
      ];
      final axes = [z, y, y];
      for (i in 0...3) {
        final body = builder.addBody('${side}_$i');
        builder.addJoint('${side}_$i',
          JointKind.Revolute,
          previous,
          body,
          offsets[i],
          Transform3.identity(), {axis: axes[i], lower: -2.5, upper: 2.5});
        previous = body;
      }
      builder.addFrame('${side}_hand', previous, Transform3.fromTranslation(0.2, 0, 0));
    }
    return builder.build();
  }

  static function testDualArmTargets():Void {
    final model = dualArm();
    final truth = KinematicState(model, [0.2, 0.4, -0.5, 0.9, -0.3, 0.6, -0.8]);
    final snapshot = KinematicSnapshot.of(truth);
    final left = model.frameIndex("left_hand");
    final right = model.frameIndex("right_hand");
    final leftGoal = snapshot.framePose(left);
    final rightGoal = snapshot.framePose(right);
    final position = FrameTask.ALL_AXES;
    final seed = KinematicState(model, [0.1, 0.3, -0.3, 0.7, -0.2, 0.4, -0.6]);

    // Both hands in one solve, torso shared.
    final both = LevenbergMarquardt.solve(KinematicProblem(model).add(FrameTask.atFrame(model,
      left,
      leftGoal,
      1e-8,
      1e-8, {positionAxes: position, orientation: FrameOrientation.Free})).add(FrameTask.atFrame(model,
      right,
      rightGoal,
      1e-8,
      1e-8, {positionAxes: position, orientation: FrameOrientation.Free})),
      seed);
    check(both.converged() && both.tasks[0].satisfied && both.tasks[1].satisfied,
      "one solve reaches both hand targets");

    // The arms alone, torso held: the right arm's solve never touches the left arm or torso.
    final rightOnly = LevenbergMarquardt.solve(KinematicProblem(model).setActiveJoints([
      "right_0",
      "right_1",
      "right_2"
    ]).add(FrameTask.atFrame(model,
      right,
      rightGoal,
      1e-8,
      1e-8, {positionAxes: position, orientation: FrameOrientation.Free})),
      KinematicState(model, [0.2, 0.4, -0.5, 0.9, -0.2, 0.4, -0.6]));
    check(rightOnly.converged() && rightOnly.state.q[0] == 0.2 && rightOnly.state.q[1] == 0.4,
      "an arm solved alone leaves the torso and the other arm at the seed");
    check(rightOnly.freeDofs == 0, "three joints fully used by a position target");
    rejects(() -> KinematicProblem(model).setActiveJoints(["nope"]), "unknown joint IDs are rejected");
  }

  static function testCameraLooksAtPart():Void {
    final model = dualArm();
    final left = model.frameIndex("left_hand");
    final part = Vec3(0.6, 0.8, 0.9);
    // Keep the hand at a height of 1.2 while its X axis looks at the part.
    final hold = FrameTask.atFrame(model,
      left,
      Transform3.fromTranslation(0, 0, 1.2),
      1e-8,
      1e-8, {positionAxes: FrameTask.AXIS_Z, orientation: FrameOrientation.Free});
    final look = LookAtTask.atFrame(model, left, Vec3(1, 0, 0), part, 1e-8);
    final solution = LevenbergMarquardt.solve(KinematicProblem(model).setActiveJoints([
      "torso",
      "left_0",
      "left_1",
      "left_2"
    ]).add(hold).add(look),
      KinematicState(model, [0.1, 0.3, -0.3, 0.7, 0.0, 0.0, 0.0]));
    final pose = KinematicSnapshot.of(solution.state).framePose(left);
    final axis = pose.transformVector(1, 0, 0);
    final lx = part.x - pose.x;
    final ly = part.y - pose.y;
    final lz = part.z - pose.z;
    final distance = Math.sqrt(lx * lx + ly * ly + lz * lz);
    check(solution.converged() && near(pose.z, 1.2, 1e-7), "the hand holds its height");
    check(near((axis.x * lx + axis.y * ly + axis.z * lz) / distance, 1.0, 1e-12),
      "the hand's X axis points at the part");
  }

  static function testLargeAssemblyUsesActiveColumns():Void {
    // A four-bar next to 200 unrelated hinged plates.
    final builder = KinematicModelBuilder();
    final ground = builder.addBody("ground");
    final z = Vec3(0.0, 0.0, 1.0);
    for (i in 0...200) {
      final plate = builder.addBody('plate$i');
      builder.addJoint('plate$i',
        JointKind.Revolute,
        ground,
        plate,
        Transform3.fromTranslation(10.0 + i, 0.0, 0.0),
        Transform3.identity(), {axis: z});
    }
    final crank = builder.addBody("crank");
    final coupler = builder.addBody("coupler");
    final rocker = builder.addBody("rocker");
    builder.addJoint("crank", JointKind.Revolute, ground, crank, Transform3.identity(), Transform3.identity(),
      {axis: z});
    builder.addJoint("coupler",
      JointKind.Revolute,
      crank,
      coupler,
      Transform3.fromTranslation(1.0, 0.0, 0.0),
      Transform3.identity(), {axis: z});
    builder.addJoint("rocker",
      JointKind.Revolute,
      ground,
      rocker,
      Transform3.fromTranslation(2.0, 0.0, 0.0),
      Transform3.identity(), {axis: z});
    final a = builder.addFrame("coupler_end", coupler, Transform3.fromTranslation(2.2, 0.0, 0.0));
    final b = builder.addFrame("rocker_end", rocker, Transform3.fromTranslation(1.5, 0.0, 0.0));
    builder.addClosure("pin", ClosureKind.Revolute, a, b, z);
    final large = builder.build();
    final seed = [for (_ in 0...large.dofCount()) 0.0];
    seed[large.dofIndex("crank")] = 0.6;
    seed[large.dofIndex("coupler")] = 0.2;
    seed[large.dofIndex("rocker")] = 1.4;
    final workspace = SolverWorkspace();
    final solution = LevenbergMarquardt.solve(KinematicProblem(large).setActiveJoints(["coupler",
      "rocker"]).add(ClosureTask(large, 0, 1e-9, 1e-9)),
      KinematicState(large, seed), {
        maxIterations: 100,
        initialDamping: 1e-3,
        rankTolerance: 1e-8,
        translationScale: 1.0,
        workspace: workspace
      });
    check(solution.converged() && solution.freeDofs == 0, "the linkage closes inside a 203-DOF model");
    check(workspace.jacobian.length == 5 * 2,
      'the Jacobian holds 5 rows x 2 active columns (${workspace.jacobian.length})');
    final small = fourBar();
    final reference = LevenbergMarquardt.solve(KinematicProblem(small).setActiveJoints(["coupler",
      "rocker"]).add(ClosureTask(small, 0, 1e-9, 1e-9)),
      KinematicState(small, [0.6, 0.2, 1.4]));
    check(solution.state.q[large.dofIndex("rocker")] == reference.state.q[2]
      && solution.iterations == reference.iterations,
      "unrelated joints do not change the answer");
  }

  static function testNoAllocationPerIteration():Void {
    #if !wasm
    // DLS towards an unreachable point runs its whole budget.
    final arm = planarArm([1.0, 0.8, 0.5]);
    final dlsProblem = KinematicProblem(arm).add(FrameTask.atFrame(arm,
      arm.frameIndex("tip"),
      Transform3.fromTranslation(10.0, 0.0, 0.0),
      1e-9,
      1e-9)).add(PostureTask(arm,
      [0.0, 0.0, 0.0],
      1e-3));
    final seed = KinematicState(arm, [0.2, 0.3, 0.1]);
    final workspace = SolverWorkspace();
    var perIteration = bytesPerIteration(maxIterations -> DampedLeastSquares.solve(dlsProblem,
      seed, {maxIterations: maxIterations, damping: 0.02, rankTolerance: 1e-8, workspace: workspace}).iterations);
    check(perIteration == 0.0, 'DLS allocates nothing per iteration ($perIteration bytes)');

    // LM on a four-bar whose limit stops it short of closing also runs its whole budget.
    final limited = fourBar(1.8, 2.0);
    final lmProblem = KinematicProblem(limited).setActiveJoints(["coupler", "rocker"]).add(ClosureTask(limited,
      0,
      1e-9,
      1e-9));
    final lmSeed = KinematicState(limited, [0.6, 0.2, 1.9]);
    perIteration = bytesPerIteration(maxIterations -> LevenbergMarquardt.solve(lmProblem,
      lmSeed, {
        maxIterations: maxIterations,
        initialDamping: 1e-3,
        rankTolerance: 1e-8,
        translationScale: 1.0,
        workspace: workspace
      }).iterations);
    check(perIteration == 0.0, 'LM allocates nothing per iteration ($perIteration bytes)');
    #end
  }

  #if !wasm
  /**
   * Bytes allocated by a 60-iteration run beyond a 10-iteration run, per extra iteration. HashLink
   * accounts allocation in blocks, so now and then a run is charged a refill (about 2 KB) that has
   * nothing to do with it; the fewest bytes any of several runs allocates is its real cost.
   */
  static function bytesPerIteration(run:(Int) -> Int):Float {
    run(10);
    run(60); // warm up (JIT, lazily sized buffers)
    var shortest = Math.POSITIVE_INFINITY;
    var longest = Math.POSITIVE_INFINITY;
    var shortIterations = 0;
    var longIterations = 0;
    for (_ in 0...6) {
      final before = std.memory.Collector.allocatedBytes().toFloat();
      shortIterations = run(10);
      final middle = std.memory.Collector.allocatedBytes().toFloat();
      longIterations = run(60);
      final after = std.memory.Collector.allocatedBytes().toFloat();
      shortest = Math.min(shortest, middle - before);
      longest = Math.min(longest, after - middle);
    }
    if (longIterations <= shortIterations) throw 'fixture did not run longer ($shortIterations vs $longIterations)';
    return (longest - shortest) / (longIterations - shortIterations);
  }
  #end

  /** A 7-axis arm with alternating Z/Y axes: spherical shoulder at 0.34, elbow 0.4 above, spherical wrist 0.4 above. */
  public static function sevenAxisArm():KinematicModel {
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

  static function testSwivelJacobian():Void {
    final model = sevenAxisArm();
    final origin = Vec3(0, 0, 0);
    // Shoulder at link1's origin, elbow at link3's, wrist at link5's.
    final task = SwivelTask(model, {
      shoulderBody: model.bodyIndex("link1"),
      shoulder: origin,
      elbowBody: model.bodyIndex("link3"),
      elbow: origin,
      wristBody: model.bodyIndex("link5"),
      wrist: origin
    }, 0.0, 1e-9, {reference: Vec3(1, 0, 0)});
    final q = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    final layout = JacobianLayout.all(model);
    final snapshot = KinematicSnapshot.of(KinematicState(model, q));
    final residual = [0.0];
    final jacobian = [for (_ in 0...7) 0.0];
    task.evaluate(KinematicState(model, q), snapshot, layout, residual, jacobian, 0);
    final eps = 1e-6;
    for (dof in 0...7) {
      final qp = q.copy();
      qp[dof] += eps;
      final qm = q.copy();
      qm[dof] -= eps;
      final numeric = (task.angle(KinematicSnapshot.of(KinematicState(model,
        qp))) - task.angle(KinematicSnapshot.of(KinematicState(model,
        qm)))) / (2 * eps);
      check(near(jacobian[dof], numeric, 1e-6),
        'swivel Jacobian column $dof matches central differences (${jacobian[dof]} vs $numeric)');
    }
    // The wrist joints (a4..a6) turn the hand, not the elbow: their columns vanish.
    check(Math.abs(jacobian[4]) < 1e-9 && Math.abs(jacobian[5]) < 1e-9 && Math.abs(jacobian[6]) < 1e-9,
      "joints beyond the wrist point do not change the swivel");
  }

  /** A 3-joint arm and a turntable on one base: the workcell of a robot with a positioner. */
  static function cellWithPositioner():KinematicModel {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final z = Vec3(0, 0, 1);
    final y = Vec3(0, 1, 0);
    final shoulder = builder.addBody("shoulder");
    final upper = builder.addBody("upper");
    final fore = builder.addBody("fore");
    builder.addJoint("a0",
      JointKind.Revolute,
      base,
      shoulder,
      Transform3.fromTranslation(0, 0, 0.4),
      Transform3.identity(), {axis: z, lower: -3, upper: 3});
    builder.addJoint("a1", JointKind.Revolute, shoulder, upper, Transform3.identity(), Transform3.identity(), {
      axis: y,
      lower: -3,
      upper: 3
    });
    builder.addJoint("a2",
      JointKind.Revolute,
      upper,
      fore,
      Transform3.fromTranslation(0.5, 0, 0),
      Transform3.identity(), {axis: y, lower: -3, upper: 3});
    builder.addFrame("tool", fore, Transform3.fromTranslation(0.4, 0, 0));
    final table = builder.addBody("table");
    builder.addJoint("p0",
      JointKind.Revolute,
      base,
      table,
      Transform3.fromTranslation(0.7, 0.2, 0.1),
      Transform3.identity(), {axis: z, lower: -3, upper: 3});
    builder.addFrame("work", table, Transform3.fromTranslation(0.1, 0.05, 0.05));
    return builder.build();
  }

  static function testRelativeFrameTask():Void {
    final model = cellWithPositioner();
    final tool = model.frameIndex("tool");
    final work = model.frameIndex("work");
    final q = [0.3, -0.4, 0.9, 0.5];
    final goal = Transform3(0.02, -0.03, 0.08, 0, 0, 0, 1);
    function task():FrameTask return FrameTask.atFrame(model,
      tool,
      goal,
      1e-9,
      1e-9, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free}).relativeTo(model,
      model.frameBody[work],
      model.frameTransform(work));
    final probe = task();
    final layout = JacobianLayout.all(model);
    final residual = [0.0, 0.0, 0.0];
    final jacobian = [for (_ in 0...12) 0.0];
    probe.evaluate(KinematicState(model, q),
      KinematicSnapshot.of(KinematicState(model, q)),
      layout,
      residual,
      jacobian,
      0);
    // The residual is the world-frame gap to the moving target; its derivative is minus the rows.
    function gap(values:Array<Float>):Array<Float> {
      final r = [0.0, 0.0, 0.0];
      final j = [for (_ in 0...12) 0.0];
      task().evaluate(KinematicState(model, values),
        KinematicSnapshot.of(KinematicState(model, values)),
        layout,
        r,
        j,
        0);
      return r;
    }
    final eps = 1e-6;
    for (dof in 0...4) {
      final qp = q.copy();
      qp[dof] += eps;
      final qm = q.copy();
      qm[dof] -= eps;
      final plus = gap(qp);
      final minus = gap(qm);
      for (row in 0...3) {
        final numeric = -(plus[row] - minus[row]) / (2 * eps);
        check(near(jacobian[row * 4 + dof], numeric, 1e-6),
          'relative frame rows match central differences (row $row, dof $dof: ${jacobian[row * 4 + dof]} vs $numeric)');
      }
    }
    // Solved with both sides free, the tool lands on the workpiece target and the turntable helps.
    final solve = task();
    final problem = KinematicProblem(model).add(solve);
    final solution = DampedLeastSquares.solve(problem, KinematicState(model, q), {maxIterations: 200});
    check(solution.converged(), 'the relative target is reached (${solution.status})');
    final reached = solve.relativePose(KinematicSnapshot.of(solution.state));
    check(Math.abs(reached.x - goal.x) < 1e-8 && Math.abs(reached.y - goal.y) < 1e-8
      && Math.abs(reached.z - goal.z) < 1e-8,
      'the tool sits at the target in the work frame (${reached.x}, ${reached.y}, ${reached.z})');
    check(Math.abs(solution.state.q[3] - q[3]) > 1e-4, "the positioner moves as well as the arm");
  }

  static function testPrioritizedSolver():Void {
    final model = sevenAxisArm();
    final flange = model.frameIndex("flange");
    final reach = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    final goal = KinematicSnapshot.of(KinematicState(model, reach)).framePose(flange);
    final seed = KinematicState(model, [0.25, 0.55, 0.45, -1.15, 0.25, 0.75, 0.15]);
    // The preferred posture is another solution of the same tool pose, at a different swivel: reachable only by
    // moving along the arm's self-motion, which the tool target leaves free.
    final origin = Vec3(0, 0, 0);
    final swivel = SwivelTask(model, {
      shoulderBody: model.bodyIndex("link1"),
      shoulder: origin,
      elbowBody: model.bodyIndex("link3"),
      elbow: origin,
      wristBody: model.bodyIndex("link5"),
      wrist: origin
    }, 0.0, 1e-9, {reference: Vec3(1, 0, 0)});
    swivel.target = swivel.angle(KinematicSnapshot.of(KinematicState(model, reach))) + 0.6;
    final other = DampedLeastSquares.solve(KinematicProblem(model).add(FrameTask.atFrame(model, flange, goal, 1e-10,
      1e-10)).add(swivel),
      KinematicState(model, reach), {maxIterations: 400});
    check(other.converged(), "the same tool pose solves at another swivel");
    final preferred = other.state.q.copy();
    function distance(q:Array<Float>):Float {
      var sum = 0.0;
      for (i in 0...7) sum += Math.pow(q[i] - preferred[i], 2);
      return Math.sqrt(sum);
    }
    function frameError(state:KinematicState):Float {
      final pose = KinematicSnapshot.of(state).framePose(flange);
      return Math.sqrt(Math.pow(pose.x - goal.x, 2) + Math.pow(pose.y - goal.y, 2) + Math.pow(pose.z - goal.z, 2));
    }
    final plain =
      DampedLeastSquares.solve(KinematicProblem(model).add(FrameTask.atFrame(model, flange, goal, 1e-9, 1e-9)),
      seed, {maxIterations: 200});
    final problem = KinematicProblem(model).add(FrameTask.atFrame(model,
      flange, goal, 1e-9, 1e-9)).add(PostureTask(model,
      preferred,
      0.1));
    final solution = PrioritizedSolver.solve(problem, seed, {maxIterations: 400});
    check(solution.converged(), 'the prioritized solve meets the tool target (${solution.status})');
    check(frameError(solution.state) < 1e-9,
      'the posture does not pull the tool off (${frameError(solution.state)} m)');
    check(distance(solution.state.q) < 1e-3 && distance(plain.state.q) > 0.1,
      'the arm slides along its self-motion to the preferred posture (${distance(solution.state.q)}; without it ${distance(plain.state.q)})');
    // A posture beyond a limit: the joint stops on the limit, the tool is still exact.
    final limited = KinematicProblem(model).add(FrameTask.atFrame(model,
      flange, goal, 1e-9, 1e-9)).add(PostureTask(model,
      [1.5, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2],
      0.1));
    limited.setLimits(0, -2.9, 0.4);
    final bounded = PrioritizedSolver.solve(limited, seed, {maxIterations: 400});
    check(bounded.converged() && frameError(bounded.state) < 1e-9,
      'limits and the tool target hold together (${bounded.status})');
    check(bounded.state.q[0] <= 0.4 + 1e-12, 'the joint stays inside its limit (${bounded.state.q[0]})');
  }

  /** A cart (root) carrying a planar 3-link arm on vertical hinges, 1.0 + 0.8 + 0.5 m, with a tool frame. */
  static function mobileArm():KinematicModel {
    final builder = KinematicModelBuilder();
    final cart = builder.addBody("cart");
    var previous = cart;
    final z = Vec3(0, 0, 1);
    var reach = 0.0;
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
    builder.addFrame("tool", previous, Transform3.fromTranslation(reach, 0, 0));
    return builder.build();
  }

  static function testRootJacobianMatchesFiniteDifferences():Void {
    final model = mobileArm();
    final cart = model.bodyIndex("cart");
    final tool = model.frameIndex("tool");
    for (mode in [RootMotion.Planar, RootMotion.Floating]) {
      final problem = KinematicProblem(model).setRootMotion(cart, mode);
      final layout = problem.layout();
      final state = KinematicState(model, [0.4, -0.7, 0.3]);
      state.setRootPose(cart,
        Transform3(0.3, -0.2, 0.1, 0, 0, 0, 1).compose(Transform3.axisAngle(0.6, 0.0, 0.8, 0.7)));
      final snapshot = KinematicSnapshot.of(state);
      final pose = snapshot.framePose(tool);
      final jacobian = [for (_ in 0...6 * layout.width) 0.0];
      snapshot.pointJacobianColumns(model.frameBody[tool], pose.x, pose.y, pose.z, layout, jacobian);
      final eps = 1e-6;
      var worst = 0.0;
      for (column in layout.dofs.length...layout.width) {
        final plus = state.copy();
        final minus = state.copy();
        final nudge = [for (c in 0...layout.width) c == column ? eps : 0.0];
        SolverSupport.applyStep(problem, plus, nudge, 1.0);
        SolverSupport.applyStep(problem, minus, nudge, -1.0);
        final a = KinematicSnapshot.of(minus).framePose(tool);
        final b = KinematicSnapshot.of(plus).framePose(tool);
        final w = logMap(a, b);
        final numeric = [
          (b.x - a.x) / (2 * eps),
          (b.y - a.y) / (2 * eps),
          (b.z - a.z) / (2 * eps),
          w.x / (2 * eps),
          w.y / (2 * eps),
          w.z / (2 * eps)
        ];
        for (row in 0...6) worst = Math.max(worst, Math.abs(jacobian[row * layout.width + column] - numeric[row]));
      }
      check(worst < 1e-6,
        'root columns (${mode == RootMotion.Planar ? "planar" : "floating"}) match central differences ($worst)');
    }
  }

  static function testMobileManipulatorDrivesWhenTheArmCannotReach():Void {
    final model = mobileArm();
    final cart = model.bodyIndex("cart");
    final tool = model.frameIndex("tool");
    final seed = KinematicState(model, [0.3, 0.4, -0.2]);
    final far = Transform3.fromTranslation(5.0, 1.0, 0.5);
    function task() return FrameTask.atFrame(model,
      tool,
      far,
      1e-7,
      1e-7, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free});
    final armOnly = LevenbergMarquardt.solve(KinematicProblem(model).add(task()), seed);
    check(!armOnly.converged(), "a 2.3 m arm cannot reach 5 m on its own");
    final driving = LevenbergMarquardt.solve(KinematicProblem(model).setRootMotion(cart,
      RootMotion.Planar).add(task()),
      seed);
    final reached = KinematicSnapshot.of(driving.state).framePose(tool);
    check(driving.converged() && Math.abs(reached.x - 5.0) < 1e-6 && Math.abs(reached.y - 1.0) < 1e-6,
      "with a planar base the tool reaches it");
    final base = driving.state.rootPose(cart);
    check(Math.abs(base.z) < 1e-12 && Math.abs(base.qx) < 1e-12 && Math.abs(base.qy) < 1e-12,
      "a planar base stays on the floor and upright");
    check(seed.rootPose(cart).x == 0.0, "the seed's root pose is untouched");

    // Within the arm's reach: damping the base keeps it (nearly) still and lets the arm do the work.
    final near = Transform3.fromTranslation(1.6, 0.9, 0.5);
    function baseTravel(damping:Float):Float {
      final problem = KinematicProblem(model).setRootMotion(cart, RootMotion.Planar).add(FrameTask.atFrame(model,
        tool,
        near,
        1e-7,
        1e-7, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free}));
      if (damping > 0.0) problem.add(RootDampingTask(model, cart, damping));
      final solution = DampedLeastSquares.solve(problem, seed, {maxIterations: 400, damping: 0.02});
      check(solution.converged(), 'the near target is reached (base damping $damping)');
      final p = solution.state.rootPose(cart);
      return Math.sqrt(p.x * p.x + p.y * p.y);
    }
    final free = baseTravel(0.0);
    final damped = baseTravel(1.0);
    check(damped < 0.1 * free, 'root damping makes the arm do the work (base moved $damped m vs $free m)');
  }

  static function testFloatingBodyIsPlacedExactly():Void {
    // A free box with three corner frames; targets are those corners under an unknown pose.
    final builder = KinematicModelBuilder();
    final box = builder.addBody("box");
    final corners = [Vec3(0.2, 0.0, 0.0), Vec3(0.0, 0.3, 0.0), Vec3(0.0, 0.0, 0.4)];
    for (i in 0...3) {
      builder.addFrame('corner$i', box,
        Transform3.fromTranslation(corners[i].x, corners[i].y, corners[i].z));
    }
    final model = builder.build();
    final truth = Transform3(1.5, -0.7, 2.0, 0, 0, 0, 1).compose(Transform3.axisAngle(0.0, 0.6, 0.8, 2.5));
    final problem = KinematicProblem(model).setRootMotion(box, RootMotion.Floating);
    for (i in 0...3) {
      final target = truth.compose(Transform3.fromTranslation(corners[i].x, corners[i].y, corners[i].z));
      problem.add(FrameTask.atFrame(model,
        model.frameIndex('corner$i'),
        target,
        1e-10,
        1e-10, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free}));
    }
    final solution = LevenbergMarquardt.solve(problem, KinematicState(model, []), {maxIterations: 200});
    final placed = solution.state.rootPose(box);
    final dot = Math.abs(placed.qx * truth.qx + placed.qy * truth.qy + placed.qz * truth.qz + placed.qw * truth.qw);
    check(solution.converged() && Math.abs(placed.x - truth.x) < 1e-9
      && Math.abs(placed.y - truth.y) < 1e-9 && Math.abs(placed.z - truth.z) < 1e-9 && Math.abs(dot - 1.0) < 1e-12,
      'a floating body is placed exactly from three points under a 2.5 rad rotation (${solution.status})');
    check(solution.rank == 6 && solution.freeDofs == 0, "three non-collinear points fix all six DOFs");
  }

  static function testDampedLeastSquaresChecksItsLastStep():Void {
    final model = planarArm([1.0, 0.7]);
    final tip = model.frameIndex("tip");
    final goal = KinematicSnapshot.of(KinematicState(model, [0.9, -0.4])).framePose(tip);
    final problem = KinematicProblem(model).add(FrameTask.atFrame(model, tip, goal, 1e-8, 1e-8));
    final seed = KinematicState(model, [0.3, 0.2]);
    // How many steps it needs, then exactly that budget: the last step lands inside the tolerance.
    final needed = DampedLeastSquares.solve(problem, seed, {maxIterations: 200, damping: 0.02}).iterations;
    check(needed > 2, 'fixture needs several steps ($needed)');
    final exact = DampedLeastSquares.solve(problem, seed, {maxIterations: needed, damping: 0.02});
    check(exact.status == KinematicStatus.Converged && exact.iterations == needed,
      'a solve whose last step converges reports it (${exact.status} after ${exact.iterations})');
    final short = DampedLeastSquares.solve(problem, seed, {maxIterations: needed - 1, damping: 0.02});
    check(short.status == KinematicStatus.IterationLimit, "one step fewer is still the iteration limit");
  }

  static function testTypedUnitsBoundary():Void {
    // 1. Build a hybrid revolute + prismatic + coupled + fixed mechanism using typed Angle & Length builders.
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final turret = builder.addBody("turret");
    final carriage = builder.addBody("carriage");
    final wrist = builder.addBody("wrist");
    final tool = builder.addBody("tool");
    final zAxis = Vec3(0, 0, 1);
    final xAxis = Vec3(1, 0, 0);

    final jShoulder = builder.addRevoluteJoint("shoulder",
      base,
      turret,
      Transform3.identity(),
      Transform3.identity(),
      zAxis, {lower: -90deg, upper: 90deg, defaultValue: 15deg});
    final jSlide = builder.addPrismaticJoint("slide",
      turret,
      carriage,
      Transform3.fromTranslation(0.2, 0.0, 0.0),
      Transform3.identity(),
      xAxis, {lower: 0mm, upper: 250mm, defaultValue: 50mm});
    final jFollower = builder.addRevoluteJoint("follower",
      carriage,
      wrist,
      Transform3.identity(),
      Transform3.identity(),
      zAxis, {lower: -60deg, upper: 60deg, defaultValue: 0deg});
    final jWeld = builder.addFixedJoint("tool_weld",
      wrist,
      tool,
      Transform3.fromTranslation(0.1, 0.0, 0.0),
      Transform3.identity());
    builder.couple("follower", "shoulder", 0.5, 0.0);

    final baseFrame = builder.addFrame("base_origin", base, Transform3.identity());
    final tipFrame = builder.addFrame("tip", tool, Transform3.identity());
    final cDist = builder.addDistanceClosure("reach_dist", baseFrame, tipFrame, 300mm, 1mm);
    final cAngle = builder.addAngleClosure("align_angle", baseFrame, tipFrame, zAxis, 45deg);
    final model = builder.build();

    check(near(model.closureValue[cDist], 0.3, 1e-12), "distance closure stores 300mm as 0.3m");
    check(model.closureTolerance[cDist] != null && near(model.closureTolerance[cDist], 0.001, 1e-12),
      "distance closure tolerance stores 1mm as 0.001m");
    check(near(model.closureValue[cAngle], Math.PI * 0.25, 1e-12), "angle closure stores 45deg as pi/4 rad");

    // 2. Typed model limit & default accessors (including mismatch rejection).
    final dShoulder = model.dofIndex("shoulder");
    final dSlide = model.dofIndex("slide");
    check(model.dofIsAngular(dShoulder) && !model.dofIsLinear(dShoulder), "shoulder DOF is angular");
    check(model.dofIsLinear(dSlide) && !model.dofIsAngular(dSlide), "slide DOF is linear");

    final loShoulder = model.jointLowerAngle(jShoulder).unwrap();
    final hiShoulder = model.jointUpperAngle(jShoulder).unwrap();
    check(loShoulder != null && loShoulder.approxEqual(-90deg, 1e-9rad), "shoulder lower limit is -90deg");
    check(hiShoulder != null && hiShoulder.approxEqual(90deg, 1e-9rad), "shoulder upper limit is 90deg");
    final dofLoShoulder = model.dofLowerAngle(dShoulder).unwrap();
    final dofHiShoulder = model.dofUpperAngle(dShoulder).unwrap();
    check(dofLoShoulder != null && dofLoShoulder.approxEqual(-90deg, 1e-9rad), "shoulder DOF lower limit is -90deg");
    check(dofHiShoulder != null && dofHiShoulder.approxEqual(90deg, 1e-9rad), "shoulder DOF upper limit is 90deg");

    final loSlide = model.jointLowerLength(jSlide).unwrap();
    final hiSlide = model.jointUpperLength(jSlide).unwrap();
    check(loSlide != null && loSlide.approxEqual(0mm, 1um), "slide lower limit is 0mm");
    check(hiSlide != null && hiSlide.approxEqual(250mm, 1um), "slide upper limit is 250mm");
    final dofLoSlide = model.dofLowerLength(dSlide).unwrap();
    final dofHiSlide = model.dofUpperLength(dSlide).unwrap();
    check(dofLoSlide != null && dofLoSlide.approxEqual(0mm, 1um), "slide DOF lower limit is 0mm");
    check(dofHiSlide != null && dofHiSlide.approxEqual(250mm, 1um), "slide DOF upper limit is 250mm");

    check(model.jointLowerAngle(jSlide).isErr(), "jointLowerAngle rejects prismatic joint");
    check(model.jointLowerLength(jShoulder).isErr(), "jointLowerLength rejects revolute joint");
    check(model.jointDefaultValue(jWeld).isErr(), "jointDefaultValue rejects fixed joint");
    check(model.dofLowerLength(dShoulder).isErr(), "dofLowerLength rejects revolute DOF");
    check(model.dofUpperAngle(dSlide).isErr(), "dofUpperAngle rejects prismatic DOF");

    switch model.jointDefaultValue(jShoulder).unwrap() {
      case Revolute(a):
        check(a.approxEqual(15deg, 1e-9rad), "shoulder default is 15deg");
      case Prismatic(_):
        check(false, "shoulder default must be Revolute");
    }
    switch model.jointDefaultValue(jSlide).unwrap() {
      case Prismatic(travel):
        check(travel.approxEqual(50mm, 1um), "slide default is 50mm");
      case Revolute(_):
        check(false, "slide default must be Prismatic");
    }

    // 3. KinematicState typed setters, getters, and mismatch checks.
    final state = KinematicState(model);
    check(state.angle("shoulder").unwrap().approxEqual(15deg, 1e-9rad), "state starts at 15deg");
    check(state.length("slide").unwrap().approxEqual(50mm, 1um), "state starts at 50mm");

    check(state.setAngle("slide", 45deg).isErr(), "setAngle rejects prismatic joint");
    check(state.setLength("shoulder", 100mm).isErr(), "setLength rejects revolute joint");
    check(state.setAngle("follower", 10deg).isErr(), "setAngle rejects coupled follower joint");
    check(state.setAngle("tool_weld", 10deg).isErr(), "setAngle rejects fixed joint");
    check(state.setLength("missing", 10mm).isErr(), "setLength rejects unknown joint");
    check(state.angle("slide").isErr(), "angle() rejects prismatic joint");
    check(state.length("shoulder").isErr(), "length() rejects revolute joint");
    check(state.setJointValue("slide", Revolute(30deg)).isErr(), "setJointValue rejects dimension mismatch");
    check(state.setJointValue("shoulder", Prismatic(30mm)).isErr(), "setJointValue rejects dimension mismatch");

    state.setAngle("shoulder", 90deg).unwrap();
    state.setLength("slide", 250mm).unwrap();
    check(state.angle("shoulder").unwrap().approxEqual(90deg, 1e-9rad), "shoulder updated to 90deg");
    check(state.length("slide").unwrap().approxEqual(250mm, 1um), "slide updated to 250mm");

    // 4. KinematicSnapshot typed readouts (including coupled follower at 0.5 * 90deg = 45deg).
    final snapshot = KinematicSnapshot.of(state);
    check(snapshot.jointAngle(jShoulder).unwrap().approxEqual(90deg, 1e-9rad), "snapshot shoulder is 90deg");
    check(snapshot.jointAngle(jFollower).unwrap().approxEqual(45deg, 1e-9rad), "snapshot coupled follower is 45deg");
    check(snapshot.jointLength(jSlide).unwrap().approxEqual(250mm, 1um), "snapshot slide is 250mm");
    check(snapshot.jointAngle(jSlide).isErr(), "snapshot.jointAngle rejects prismatic joint");
    check(snapshot.jointLength(jShoulder).isErr(), "snapshot.jointLength rejects revolute joint");
    check(snapshot.jointQuantity(jWeld).isErr(), "snapshot.jointQuantity rejects fixed joint");
    switch snapshot.jointQuantity(jFollower).unwrap() {
      case Revolute(a):
        check(a.approxEqual(45deg, 1e-9rad), "snapshot jointQuantity on coupled follower is 45deg");
      case Prismatic(_):
        check(false, "follower jointQuantity must be Revolute");
    }

    // 5. Typed IK problem limits, FrameTask tolerances, TaskResult errors, and StepLimits.boundsForTime.
    final goalState = KinematicState(model);
    goalState.setJointValue("shoulder", Revolute(60deg)).unwrap();
    goalState.setJointValue("slide", Prismatic(150mm)).unwrap();
    final goalPose = KinematicSnapshot.of(goalState).framePose(tipFrame);

    final problem = KinematicProblem(model);
    problem.setAngleLimits("shoulder", -80deg, 80deg).unwrap();
    problem.setLengthLimits("slide", 10mm, 240mm).unwrap();
    check(problem.setAngleLimits("slide", -10deg, 10deg).isErr(), "setAngleLimits rejects prismatic joint");
    check(problem.setLengthLimits("shoulder", 0mm, 100mm).isErr(), "setLengthLimits rejects revolute joint");

    final task = FrameTask.atFrameWithTolerances(model,
      tipFrame,
      goalPose,
      0.5mm,
      0.2deg, {positionAxes: FrameTask.ALL_AXES, orientation: FrameOrientation.Free});
    problem.add(task);

    final seed = KinematicState(model);
    seed.setAngle("shoulder", 10deg).unwrap();
    seed.setLength("slide", 40mm).unwrap();
    final solution = DampedLeastSquares.solve(problem, seed, {maxIterations: 200, damping: 0.02});
    check(solution.converged(), "typed IK problem converges");
    check(task.positionErrorLength() <= 0.5mm, "FrameTask positionErrorLength within 0.5mm");
    check(task.orientationErrorAngle() <= 0.2deg, "FrameTask orientationErrorAngle within 0.2deg");
    check(solution.tasks.length == 1 && solution.tasks[0].positionErrorLength() <= 0.5mm,
      "TaskResult positionErrorLength within 0.5mm");
    check(solution.tasks[0].orientationErrorAngle() <= 0.2deg,
      "TaskResult orientationErrorAngle within 0.2deg");
    check(solution.state.angle("shoulder").unwrap().approxEqual(60deg, 1deg),
      "IK solved shoulder near 60deg");
    check(solution.state.length("slide").unwrap().approxEqual(150mm, 2mm),
      "IK solved slide near 150mm");

    // StepLimits.boundsForTime with typed Time literal (10ms).
    final limits = StepLimits.ofVelocity([1.0, 0.5]);
    final lower = [0.0, 0.0];
    final upper = [0.0, 0.0];
    limits.boundsForTime(problem, seed, 10ms, lower, upper);
    check(near(upper[0], 0.01, 1e-12) && near(lower[0], -0.01, 1e-12), "10ms revolute velocity bound is +/-0.01 rad");
    check(near(upper[1], 0.005, 1e-12) && near(lower[1], -0.005, 1e-12), "10ms prismatic velocity bound is +/-5mm");
  }

  // -- helpers ---------------------------------------------------------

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

  /** Rotation vector of `to · from⁻¹`, in world coordinates. */
  static function logMap(from:Transform3, to:Transform3):Vec3 {
    final delta = to.compose(Transform3(0, 0, 0, -from.qx, -from.qy, -from.qz, from.qw));
    var x = delta.qx;
    var y = delta.qy;
    var z = delta.qz;
    var w = delta.qw;
    if (w < 0.0) {
      x = -x;
      y = -y;
      z = -z;
      w = -w;
    }
    final s = Math.sqrt(x * x + y * y + z * z);
    if (s < 1e-15) return Vec3(2 * x, 2 * y, 2 * z);
    final angle = 2.0 * Math.atan2(s, w);
    return Vec3(x / s * angle, y / s * angle, z / s * angle);
  }

  static function near(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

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

/** Deterministic linear congruential generator. */
private class Rng {
  var state:Int;

  public function new(seed:Int) state = seed;

  /** A value in [-1, 1). */
  public function signed():Float {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    return state / 2147483647.0 * 2.0 - 1.0;
  }
}
