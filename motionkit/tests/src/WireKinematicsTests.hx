import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.PathRequest;
import motionkit.kinematics.Twist6;
import motionkit.kinematics.WireKinematics;
import spatialkit.Transform3;

/** The hot-wire cutter's closed-form kinematics (FC2): exact round trips, its affine map and its refusals. */
class WireKinematicsTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw 'Wire kinematics: $message';

  static function near(a:Float, b:Float, tolerance:Float, message:String):Void
    check(Math.abs(a - b) <= tolerance, '$message: $a against $b');

  /** The foam cutter's geometry in metres: towers 1.55 m apart, stations on a 1 m block's faces. */
  static function solver(?wireLength:Float):WireKinematics
    return new WireKinematics({plane: -0.775, x0: -1.0, z0: 0.46}, {plane: 0.775, x0: -1.0, z0: 0.46}, -0.5, 0.5,
      wireLength == null ? 1.545 : wireLength, 0.06, "springSlot0");

  public static function run():Void {
    WireSetKinematicsTests.run();
    var wire = solver();
    var tolerance = new IkTolerance(1e-9, 1e-9);
    var seed = 12345;
    function random():Float {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x7fffffff;
    }
    // FK after IK over random lines (each side somewhere in its travel, a modest taper), to 1e-9 m.
    for (_ in 0...200) {
      var q = [0.2 + 1.6 * random(), 0.1 + 0.9 * random(), 0.2 + 1.6 * random(), 0.1 + 0.9 * random()];
      q[2] = q[0] + 0.1 * (random() - 0.5);
      q[3] = q[1] + 0.1 * (random() - 0.5);
      var pose = wire.forward(q);
      var back = wire.solvePose(pose, [0.0, 0, 0, 0], tolerance);
      if (back == null) throw 'Wire kinematics: a line the machine reaches has a solution: $q';
      for (j in 0...4) near(back[j], q[j], 1e-9, 'joint $j after FK and IK');
      // The affine map gives the same joints from the stations' points.
      var points = wire.stations(pose, 1e-9);
      if (points == null) throw "Wire kinematics: a reachable line crosses both stations";
      var map = wire.affineMap();
      if (map == null) throw "Wire kinematics: the wire's joints are affine in the stations";
      var coordinates = points.a.concat(points.b);
      for (j in 0...4) {
        var value = map.offsets[j];
        for (c in 0...6) value += map.columns[c][j] * coordinates[c];
        near(value, q[j], 1e-9, 'joint $j from the affine map');
      }
    }
    // The differential agrees with a finite difference of the inverse.
    var q = [1.0, 0.4, 1.05, 0.38];
    var twist = new Twist6(0.01, 0, -0.02, 0.003, 0, 0.004);
    var rates = wire.solveDifferential(q, twist);
    if (rates == null) throw "Wire kinematics: a wire across the towers has joint rates";
    var pose = wire.forward(q), h = 1e-6;
    var moved = new Transform3(pose.x + twist.linearX * h, pose.y, pose.z + twist.linearZ * h,
      pose.qx, pose.qy, pose.qz, pose.qw);
    // Turn the pose by the angular velocity over h: q' = q + h/2 (0, w) q.
    var wx = twist.angularX * h / 2, wy = twist.angularY * h / 2, wz = twist.angularZ * h / 2;
    var turned = new Transform3(moved.x, moved.y, moved.z,
      moved.qx + (wx * moved.qw + wy * moved.qz - wz * moved.qy),
      moved.qy + (wy * moved.qw + wz * moved.qx - wx * moved.qz),
      moved.qz + (wz * moved.qw + wx * moved.qy - wy * moved.qx),
      moved.qw - (wx * moved.qx + wy * moved.qy + wz * moved.qz));
    var after = wire.solvePose(turned, q, new IkTolerance(1e-6, 1e-6));
    if (after == null) throw "Wire kinematics: a slightly moved line still has a solution";
    for (j in 0...4) near(rates[j], (after[j] - q[j]) / h, 1e-4, 'joint $j rate');

    // A line tapered past the spring's stroke has no solution, and a path through it names the spring.
    var tapered = wire.forward([1.0, 0.2, 1.0, 0.2]);
    check(wire.solvePose(tapered, q, tolerance) != null, "a straight wire is within the stroke");
    var over = wire.forward([0.3, 0.2, 1.8, 0.9]);
    check(wire.solvePose(over, q, tolerance) == null, "a line tapered past the spring's stroke has no solution");
    var message = "";
    try wire.solvePath(new PathRequest([0.0, 1.0], [tapered, over], q, tolerance, [1.0, 1, 1, 1], [1.0, 1, 1, 1], 1))
    catch (error:Exception) message = '$error';
    check(message.indexOf("springSlot0") >= 0 && message.indexOf("sample 1") >= 0,
      'the diagnostic names the spring and the sample: $message');
    // A wire longer than the guides' distance would hang slack: no solution either.
    check(solver(1.7).solvePose(tapered, q, tolerance) == null,
      "a wire longer than the guides' distance would go slack");
    for (scale in [0.001, 1.0, 1000.0]) {
      var straight = new WireKinematics({plane: -0.1 * scale, x0: 0.0, z0: 0.0},
        {plane: 0.5 * scale, x0: 0.0, z0: 0.0}, 0, 0.4 * scale, (0.4 + 0.2) * scale, 0.05 * scale);
      check(straight.springProblem([0.0, 0, 0, 0]) == null, "equivalent span arithmetic does not invent slack");
      check(straight.linearSpanProblem([0.0, 0, 0, 0], [0.1 * scale, 0.1 * scale, 0.1 * scale, 0.1 * scale]) == null,
        "a translated straight span retains taut endpoints and interior");
      var slack = new WireKinematics(straight.left, straight.right, 0, 0.4 * scale, (0.6 + 1e-9) * scale, 0.05 * scale);
      check(slack.springProblem([0.0, 0, 0, 0]) != null, "numeric slack allowance does not admit a real length excess");
      var full = new WireKinematics({plane: 0.0, x0: 0.0, z0: 0.0},
        {plane: (0.1 + 0.2) * scale, x0: 0.0, z0: 0.0}, 0, 0.2 * scale, 0.1 * scale, 0.2 * scale);
      check(full.springProblem([0.0, 0, 0, 0]) == null, "equivalent endpoint arithmetic does not exceed full stroke");
      var overStretch = new WireKinematics(full.left, full.right, 0, 0.2 * scale, (0.1 - 1e-9) * scale, 0.2 * scale);
      check(overStretch.springProblem([0.0, 0, 0, 0]) != null,
        "numeric stroke allowance does not admit real overextension");
    }
    check(wire.springProblem([Math.NaN, 0, 0, 0]) != null, "spring checks reject nonfinite joint coordinates");

    // A line parallel to the towers (its tool Z across, never reaching them) has no solution.
    var parallel = new Transform3(-0.5, -0.5, 0.6, 0, Math.sqrt(0.5), 0, Math.sqrt(0.5));
    check(wire.solvePose(parallel, q, tolerance) == null, "a line parallel to the towers has no solution");
    println("Wire kinematics tests passed");
  }
}
