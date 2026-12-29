package tests;

import materia.robot.spatial.FrameTransform3;
import materia.robot.spatial.FrameTree3;
import materia.robot.spatial.SpatialOps;
import materia.robot.spatial.Twist3;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** M1 acceptance tests for materia.robot.spatial: Vec3, Quat, Transform3, FrameTree3. */
class SpatialTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testVec3Basics();
    testQuatRoundTrips();
    testQuatSlerp();
    testTransformInverseIdentity();
    testCompositionAssociativity();
    testPose2Bridge();
    testAdjointConsistency();
    testFrameTree3TwoBranches();
    println('RobotKit spatial tests passed ($assertions assertions)');
    return assertions;
  }

  static function testVec3Basics():Void {
    final a = Vec3(1.0, 2.0, 3.0);
    final b = Vec3(4.0, -1.0, 0.5);
    final cross = a.cross(b);
    check(approx(cross.x, 2.0 * 0.5 - 3.0 * -1.0, 1e-9) && approx(cross.y, 3.0 * 4.0 - 1.0 * 0.5, 1e-9)
      && approx(cross.z,
      1.0 * -1.0 - 2.0 * 4.0,
      1e-9),
      "Vec3 cross product matches the determinant formula");
    check(approx(a.dot(a), a.norm() * a.norm(), 1e-9), "Vec3 dot with itself equals squared norm");
    final unit = a.normalized();
    check(approx(unit.norm(), 1.0, 1e-9), "Vec3 normalized has unit length");
    throws(() -> Vec3.zero().normalized(), "Vec3 normalization rejects a zero vector");
  }

  static function testQuatRoundTrips():Void {
    final axis = Vec3(0.0, 0.0, 1.0);
    final q = Quat.fromAxisAngle(axis, Math.PI * 0.5);
    final rotated = q.rotate(Vec3(1.0, 0.0, 0.0));
    check(approxVec(rotated, Vec3(0.0, 1.0, 0.0), 1e-9), "90 degree yaw quaternion rotates +X into +Y");

    final samples = [[0.2, -0.4, 0.1], [0.0, 0.0, 0.0], [1.1, 0.3, -0.7], [-0.5, 1.2, 0.6], [0.05, -0.02, 1.4]];
    for (sample in samples) {
      final original = Quat.fromRollPitchYaw(sample[0], sample[1], sample[2]);
      final matrix = original.toColumnMajorMatrix();
      final fromMatrix = Quat.fromColumnMajorMatrix(matrix);
      check(original.angularDistance(fromMatrix) < 1e-6, "Quat -> rotation matrix -> Quat preserves the rotation");

      final rpy = original.toRollPitchYaw();
      final rebuilt = Quat.fromRollPitchYaw(rpy.roll, rpy.pitch, rpy.yaw);
      check(original.angularDistance(rebuilt) < 1e-6, "Quat -> roll/pitch/yaw -> Quat preserves the rotation");
    }

    final identity = Quat.identity();
    check(approx(identity.angularDistance(identity), 0.0, 1e-12),
      "Identity quaternion has zero angular distance from itself");
  }

  static function testQuatSlerp():Void {
    final start = Quat.identity();
    final end = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI * 0.5);
    final mid = start.slerp(end, 0.5);
    final expected = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI * 0.25);
    check(mid.angularDistance(expected) < 1e-6, "Slerp halfway matches a half-angle quaternion");
    check(start.slerp(end, 0.0).angularDistance(start) < 1e-9, "Slerp at t=0 returns the start");
    check(start.slerp(end, 1.0).angularDistance(end) < 1e-9, "Slerp at t=1 returns the end");
  }

  static function testTransformInverseIdentity():Void {
    final samples = sampleTransforms();
    for (t in samples) {
      final roundTrip = t.compose(t.inverse());
      check(approxVec(roundTrip.translation(),
        Vec3.zero(), 1e-9) && roundTrip.rotation().angularDistance(Quat.identity()) < 1e-9,
        "Transform3 composed with its inverse is the identity");
      final otherWay = t.inverse().compose(t);
      check(approxVec(otherWay.translation(), Vec3.zero(), 1e-9)
        && otherWay.rotation().angularDistance(Quat.identity()) < 1e-9,
        "Transform3 inverse composed with the transform is the identity");
    }
  }

  static function testCompositionAssociativity():Void {
    final samples = sampleTransforms();
    final a = samples[0];
    final b = samples[1];
    final c = samples[2];
    final left = a.compose(b).compose(c);
    final right = a.compose(b.compose(c));
    check(approxVec(left.translation(), right.translation(), 1e-9)
      && left.rotation().angularDistance(right.rotation()) < 1e-9,
      "Transform3 composition is associative");
  }

  static function testPose2Bridge():Void {
    final poses = [Pose2(1.5, -2.25, 0.4), Pose2(0.0, 0.0, 0.0), Pose2(-3.1, 4.0, Math.PI * 0.9)];
    for (pose in poses) {
      final t = SpatialOps.fromPose2(pose, 0.6);
      check(approx(t.translation().z, 0.6, 1e-12), "fromPose2 places the transform at the requested height");
      final back = SpatialOps.toPose2(t);
      check(approx(back.x, pose.x, 1e-9) && approx(back.y, pose.y, 1e-9) && approx(Pose2.wrapAngle(back.yaw - pose.yaw),
        0.0,
        1e-9),
        "Transform3 <-> Pose2 round-trips position and yaw");
    }
  }

  // this = a_T_b (fixed rigid offset). A body twist V_b integrated in b, then
  // reinterpreted in a via a_T_b, should match V_a = a_T_b.transformTwist(V_b)
  // integrated directly in a, to first order in dt. See ARCHITECTURE.md.
  static function testAdjointConsistency():Void {
    final offset = Transform3.from(Vec3(0.3, -0.1, 0.2), Quat.fromRollPitchYaw(0.1, 0.2, -0.3));
    final twistB = Twist3(Vec3(0.5, -0.2, 0.1), Vec3(0.1, 0.4, -0.3));
    final twistA = SpatialOps.transformTwist(offset, twistB);

    final worldTB0 = Transform3.from(Vec3(2.0, 1.0, 0.5), Quat.fromRollPitchYaw(-0.2, 0.05, 0.4));
    final worldTA0 = worldTB0.compose(offset.inverse());

    final dt = 1e-6;
    final worldTBDt = SpatialOps.integrate(worldTB0, twistB, dt);
    final worldTADirect = worldTBDt.compose(offset.inverse());
    final worldTAViaTwistA = SpatialOps.integrate(worldTA0, twistA, dt);

    final tolerance = 1e-9;
    check(approxVec(worldTADirect.translation(), worldTAViaTwistA.translation(), tolerance),
      "Adjoint-transformed twist integrates to the same translation as transforming then integrating");
    check(worldTADirect.rotation().angularDistance(worldTAViaTwistA.rotation()) < tolerance,
      "Adjoint-transformed twist integrates to the same rotation as transforming then integrating");
  }

  static function testFrameTree3TwoBranches():Void {
    final tree = FrameTree3();
    tree.add(FrameTransform3("project", "building", Transform3.from(Vec3(1.0, 0.0, 0.0), Quat.identity())));
    tree.add(FrameTransform3("building", "storey", Transform3.from(Vec3(0.0, 1.0, 0.0), Quat.identity())));
    tree.add(FrameTransform3("storey", "room", Transform3.from(Vec3(0.0, 0.0, 1.0), Quat.identity())));
    tree.add(FrameTransform3("room",
      "wall",
      Transform3.from(Vec3(2.0, 0.0, 0.0), Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI * 0.5))));

    final projectTMap = Transform3.from(Vec3(5.0, 5.0, 0.0),
      Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI * 0.5));
    tree.add(FrameTransform3("project", "map", projectTMap));
    tree.add(FrameTransform3("map", "base", Transform3.from(Vec3(0.0, 0.0, 0.5), Quat.identity())));
    tree.add(FrameTransform3("base", "arm_base", Transform3.from(Vec3(0.0, 0.0, 0.3), Quat.identity())));
    tree.add(FrameTransform3("arm_base",
      "flange",
      Transform3.from(Vec3(0.5, 0.0, 0.0), Quat.fromAxisAngle(Vec3(0, 1, 0), 0.3))));
    tree.add(FrameTransform3("flange", "tcp", Transform3.from(Vec3(0.0, 0.0, 0.1), Quat.identity())));

    check(tree.count() == 9, "Frame tree retains every registered edge");

    // Independently hand-compose the same two chains as a reference, exercising
    // the tree's cross-branch traversal against known-good Transform3 math.
    final projectTWall = Transform3.from(Vec3(1, 0, 0), Quat.identity()).compose(Transform3.from(Vec3(0, 1, 0),
      Quat.identity())).compose(Transform3.from(Vec3(0, 0, 1),
      Quat.identity())).compose(Transform3.from(Vec3(2, 0, 0),
      Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI * 0.5)));
    final projectTTcp = projectTMap.compose(Transform3.from(Vec3(0, 0, 0.5),
      Quat.identity())).compose(Transform3.from(Vec3(0, 0, 0.3),
      Quat.identity())).compose(Transform3.from(Vec3(0.5, 0, 0),
      Quat.fromAxisAngle(Vec3(0, 1, 0), 0.3))).compose(Transform3.from(Vec3(0, 0, 0.1),
      Quat.identity()));
    final expectedWallTTcp = projectTWall.inverse().compose(projectTTcp);

    final wallTTcp = tree.lookup("wall", "tcp");
    check(approxVec(wallTTcp.translation(),
      expectedWallTTcp.translation(), 1e-9) && wallTTcp.rotation().angularDistance(expectedWallTTcp.rotation()) < 1e-9,
      "FrameTree3 crosses the registration edge from the robot branch to the BIM branch");

    final tcpTWall = tree.lookup("tcp", "wall");
    final roundTrip = wallTTcp.compose(tcpTWall);
    check(approxVec(roundTrip.translation(), Vec3.zero(), 1e-9)
      && roundTrip.rotation().angularDistance(Quat.identity()) < 1e-9,
      "FrameTree3 lookups in opposite directions are inverses");

    throws(() -> tree.lookup("wall", "nowhere"), "FrameTree3 rejects an unknown frame");
    throws(() -> tree.add(FrameTransform3("tcp", "wall", Transform3.identity())),
      "FrameTree3 rejects an edge that would create a cycle");
  }

  static function sampleTransforms():Array<Transform3> {
    return [
      Transform3.from(Vec3(1.0, 2.0, -0.5), Quat.fromRollPitchYaw(0.3, -0.1, 0.7)),
      Transform3.from(Vec3(-2.0, 0.4, 1.1), Quat.fromRollPitchYaw(-0.6, 0.2, -0.4)),
      Transform3.from(Vec3(0.2, -0.3, 0.05), Quat.fromRollPitchYaw(0.05, 0.9, 1.2)),
      Transform3.from(Vec3.zero(), Quat.identity())
    ];
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function approxVec(a:Vec3, b:Vec3, tolerance:Float):Bool return approx(a.x, b.x, tolerance) && approx(a.y,
    b.y,
    tolerance) && approx(a.z,
    b.z,
    tolerance);

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }

  static function throws(action:() -> Void, message:String):Void {
    var didThrow = false;
    try action() catch (_:Exception) didThrow = true;
    check(didThrow, message);
  }
}
