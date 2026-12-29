import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.kinematics.WireKinematics;
import materia.spatial.Transform3;

/** The hot-wire cutter's closed-form kinematics (FC2): exact round trips, its affine map and its refusals. */
class WireKinematicsTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw 'Wire kinematics: $message';

  static function near(a:Float, b:Float, tolerance:Float, message:String):Void
    check(Math.abs(a - b) <= tolerance, '$message: $a against $b');

  /** The foam cutter's geometry in metres: towers 1.55 m apart, stations on a 1 m block's faces. */
  static function solver(?wireLength:Float):WireKinematics
    return WireKinematics({plane: -0.775, x0: -1.0, z0: 0.46}, {plane: 0.775, x0: -1.0, z0: 0.46}, -0.5, 0.5,
      wireLength ?? 1.545, 0.06, "springSlot0");

  public static function run():Void {
    WireSetKinematicsTests.run();
    final wire = solver();
    final tolerance = IkTolerance(1e-9, 1e-9);
    var seed = 12345;
    function random():Float {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x7fffffff;
    }
    // FK after IK over random lines (each side somewhere in its travel, a modest taper), to 1e-9 m.
    for (_ in 0...200) {
      final q = [0.2 + 1.6 * random(), 0.1 + 0.9 * random(), 0.2 + 1.6 * random(), 0.1 + 0.9 * random()];
      q[2] = q[0] + 0.1 * (random() - 0.5);
      q[3] = q[1] + 0.1 * (random() - 0.5);
      final pose = wire.forward(q);
      final back = wire.solvePose(pose, [0.0, 0, 0, 0], tolerance);
      if (back == null) throw 'Wire kinematics: a line the machine reaches has a solution: $q';
      for (j in 0...4) near(back[j], q[j], 1e-9, 'joint $j after FK and IK');
      // The affine map gives the same joints from the stations' points.
      final points = wire.stations(pose, 1e-9);
      if (points == null) throw "Wire kinematics: a reachable line crosses both stations";
      final map = wire.affineMap();
      if (map == null) throw "Wire kinematics: the wire's joints are affine in the stations";
      final coordinates = points.a.concat(points.b);
      for (j in 0...4) {
        var value = map.offsets[j];
        for (c in 0...6) value += map.columns[c][j] * coordinates[c];
        near(value, q[j], 1e-9, 'joint $j from the affine map');
      }
    }
    // The differential agrees with a finite difference of the inverse.
    final q = [1.0, 0.4, 1.05, 0.38];
    final twist = Twist6(0.01, 0, -0.02, 0.003, 0, 0.004);
    final rates = wire.solveDifferential(q, twist);
    if (rates == null) throw "Wire kinematics: a wire across the towers has joint rates";
    final pose = wire.forward(q);
    final h = 1e-6;
    final moved = Transform3(pose.x + twist.linearX * h, pose.y, pose.z + twist.linearZ * h,
      pose.qx, pose.qy, pose.qz, pose.qw);
    // Turn the pose by the angular velocity over h: q' = q + h/2 (0, w) q.
    final wx = twist.angularX * h / 2;
    final wy = twist.angularY * h / 2;
    final wz = twist.angularZ * h / 2;
    final turned = Transform3(moved.x, moved.y, moved.z,
      moved.qx + (wx * moved.qw + wy * moved.qz - wz * moved.qy),
      moved.qy + (wy * moved.qw + wz * moved.qx - wx * moved.qz),
      moved.qz + (wz * moved.qw + wx * moved.qy - wy * moved.qx),
      moved.qw - (wx * moved.qx + wy * moved.qy + wz * moved.qz));
    final after = wire.solvePose(turned, q, IkTolerance(1e-6, 1e-6));
    if (after == null) throw "Wire kinematics: a slightly moved line still has a solution";
    for (j in 0...4) near(rates[j], (after[j] - q[j]) / h, 1e-4, 'joint $j rate');

    // A line tapered past the spring's stroke has no solution, and a path through it names the spring.
    final tapered = wire.forward([1.0, 0.2, 1.0, 0.2]);
    check(wire.solvePose(tapered, q, tolerance) != null, "a straight wire is within the stroke");
    final over = wire.forward([0.3, 0.2, 1.8, 0.9]);
    check(wire.solvePose(over, q, tolerance) == null, "a line tapered past the spring's stroke has no solution");
    var message = "";
    try wire.solvePath(PathRequest([0.0, 1.0], [tapered, over], q, tolerance, [1.0, 1, 1, 1], [1.0, 1, 1, 1],
      {maxCandidates: 1}))
    catch (error:Exception) message = '$error';
    check(message.contains("springSlot0") && message.contains("sample 1"),
      'the diagnostic names the spring and the sample: $message');
    // A wire longer than the guides' distance would hang slack: no solution either.
    check(solver(1.7).solvePose(tapered, q, tolerance) == null,
      "a wire longer than the guides' distance would go slack");
    for (scale in [0.001, 1.0, 1000.0]) {
      final straight = WireKinematics({plane: -0.1 * scale, x0: 0.0, z0: 0.0},
        {plane: 0.5 * scale, x0: 0.0, z0: 0.0}, 0, 0.4 * scale, (0.4 + 0.2) * scale, 0.05 * scale);
      check(straight.springProblem([0.0, 0, 0, 0]) == null, "equivalent span arithmetic does not invent slack");
      check(straight.linearSpanProblem([0.0, 0, 0, 0], [0.1 * scale, 0.1 * scale, 0.1 * scale, 0.1 * scale]) == null,
        "a translated straight span retains taut endpoints and interior");
      final slack = WireKinematics(straight.left, straight.right, 0, 0.4 * scale, (0.6 + 1e-9) * scale, 0.05 * scale);
      check(slack.springProblem([0.0, 0, 0, 0]) != null, "numeric slack allowance does not admit a real length excess");
      final full = WireKinematics({plane: 0.0, x0: 0.0, z0: 0.0},
        {plane: (0.1 + 0.2) * scale, x0: 0.0, z0: 0.0}, 0, 0.2 * scale, 0.1 * scale, 0.2 * scale);
      check(full.springProblem([0.0, 0, 0, 0]) == null, "equivalent endpoint arithmetic does not exceed full stroke");
      final overStretch = WireKinematics(full.left, full.right, 0, 0.2 * scale, (0.1 - 1e-9) * scale, 0.2 * scale);
      check(overStretch.springProblem([0.0, 0, 0, 0]) != null,
        "numeric stroke allowance does not admit real overextension");
    }
    check(wire.springProblem([Math.NaN, 0, 0, 0]) != null, "spring checks reject nonfinite joint coordinates");

    // A line parallel to the towers (its tool Z across, never reaching them) has no solution.
    final parallel = Transform3(-0.5, -0.5, 0.6, 0, Math.sqrt(0.5), 0, Math.sqrt(0.5));
    check(wire.solvePose(parallel, q, tolerance) == null, "a line parallel to the towers has no solution");
    println("Wire kinematics tests passed");
  }
}
