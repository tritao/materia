package motionkit.kinematics;

import motionkit.kinematics.AffineJointMap.AffineCoordinates;
import motionkit.path.OrientationPolicy;
import spatialkit.Transform3;

/** One side of a hot-wire machine: where its wire guide's plane lies and where its two axes put the guide. */
typedef WireTower = {
  /** The tower's plane, y = `plane` (metres): the wire pivots where it crosses it. */
  var plane:Float;
  /** The guide's x and z with the tower's two axes at zero, metres. */
  var x0:Float;
  var z0:Float;
}

/**
 * Closed-form kinematics of a four-axis hot-wire cutter (FC-D2). Joints [x, y, u, v], metres: the left tower's guide is
 * at (x0 + x, plane, z0 + y), the right's at (x0 + u, plane, z0 + v), and the wire is the straight line through them. A
 * pose is that line where it crosses station A (y = `stationA`, a foam face): its position is the crossing and its tool
 * Z points along the wire towards station B. The inverse intersects the target line with both towers' planes:
 * `P = A + (y_t - wA) / (wB - wA) (B - A)`, so the joints are affine in the stations' points (`affineMap`).
 *
 * The wire is held taut by a spring (`springId`) whose extension is the distance between the guides less the wire's
 * length (hot): a pose that would slacken the wire or stretch the spring past `springStroke` has no solution.
 */
class WireKinematics implements RuledKinematics {
  public final left:WireTower;
  public final right:WireTower;
  public final stationA:Float;
  public final stationB:Float;
  public final wireLength:Float;
  public final springStroke:Float;
  public final springId:String;
  var map:Null<AffineJointMap> = null;

  public function new(left:WireTower,
      right:WireTower,
      stationA:Float,
      stationB:Float,
      wireLength:Float,
      springStroke:Float,
      springId:String = "spring") {
    for (value in [
      left.plane, left.x0, left.z0, right.plane, right.x0, right.z0, stationA, stationB, wireLength, springStroke
    ]) {
      if (!Math.isFinite(value)) throw "Wire kinematics needs finite geometry";
    }
    if (left.plane == right.plane
      || stationA == stationB) {
      throw "Wire kinematics needs two tower planes and two stations apart";
    }
    if (!(wireLength > 0) || !(springStroke > 0)) throw "Wire kinematics needs a wire length and a spring stroke";
    this.left = left;
    this.right = right;
    this.stationA = stationA;
    this.stationB = stationB;
    this.wireLength = wireLength;
    this.springStroke = springStroke;
    this.springId = springId;
  }

  public function jointCount():Int return 4;

  /** Immutable: a planner's thread may share it. */
  public function fork():KinematicsSolver return this;

  /** Where the line through the stations' points `a` and `b` crosses the plane y = `plane`. */
  function crossing(a:Array<Float>, b:Array<Float>, plane:Float, spanStart:Float, spanEnd:Float):Array<Float> {
    var share = (plane - spanStart) / (spanEnd - spanStart);
    return [for (i in 0...3) a[i] + share * (b[i] - a[i])];
  }

  /** The two guides' points for joints `q`. */
  public function guides(q:Array<Float>):{left:Array<Float>, right:Array<Float>} {
    requireJoints(q);
    return {
      left: [left.x0 + q[0], left.plane, left.z0 + q[1]],
      right: [right.x0 + q[2], right.plane, right.z0 + q[3]]
    };
  }

  /** The spring's extension for joints `q`, metres: the guides' distance less the wire's length. */
  public function springExtension(q:Array<Float>):Float {
    var at = guides(q);
    var dx = at.right[0] - at.left[0], dy = at.right[1] - at.left[1], dz = at.right[2] - at.left[2];
    return Math.sqrt(dx * dx + dy * dy + dz * dz) - wireLength;
  }

  /**
   * Null when `q` keeps the wire taut within the spring's stroke, else why not, naming the spring (the joint a planner
   * reports).
   */
  public function springProblem(q:Array<Float>):Null<String> {
    var extension = springExtension(q);
    if (!Math.isFinite(extension)) return 'Spring $springId has nonfinite guide separation';
    // Equivalent span arithmetic and FK/IK cancellation can put an exact
    // endpoint a few ULPs beyond zero or full stroke. Bound only that numeric
    // error, using all terms that construct guide coordinates, in metres.
    var scale = Math.max(wireLength, springStroke);
    for (value in [left.plane, left.x0, left.z0, right.plane, right.x0, right.z0].concat(q)) {
      scale = Math.max(scale,
        Math.abs(value));
    }
    var roundoff = 64 * 2.220446049250313e-16 * scale;
    if (extension < -roundoff) return 'Spring $springId would let the wire go slack (${extension * 1000} mm short)';
    if (extension > springStroke + roundoff)
      return 'Spring $springId would stretch ${extension * 1000} mm, past its ${springStroke * 1000} mm stroke';
    return null;
  }

  public function forward(q:Array<Float>):Transform3 {
    var at = guides(q);
    var a = crossing(at.left, at.right, stationA, left.plane, right.plane);
    var b = crossing(at.left, at.right, stationB, left.plane, right.plane);
    return lineAt(a, [b[0] - a[0], b[1] - a[1], b[2] - a[2]]);
  }

  public function stationPoints(q:Array<Float>):Array<Float> {
    var at = guides(q);
    return crossing(at.left, at.right, stationA, left.plane, right.plane)
      .concat(crossing(at.left, at.right, stationB, left.plane, right.plane));
  }

  public function ruledProblem(q:Array<Float>):Null<String> return springProblem(q);

  public function linearSpanProblem(start:Array<Float>, end:Array<Float>):Null<String> {
    var first = guides(start), last = guides(end);
    for (q in [start, end]) {
      var problem = springProblem(q);
      if (problem != null) return problem;
    }
    var d = [for (i in 0...3) first.right[i] - first.left[i]];
    var change = [for (i in 0...3) last.right[i] - last.left[i] - d[i]], dot = 0.0, squared = 0.0;
    for (i in 0...3) {
      dot += d[i] * change[i];
      squared += change[i] * change[i];
    }
    if (squared == 0) return null;
    var fraction = Math.max(0.0, Math.min(1.0, -dot / squared));
    return springProblem([for (i in 0...4) start[i] + fraction * (end[i] - start[i])]);
  }

  /** The pose at point `a` with its tool Z along `direction`: the shortest turn from +Z. */
  static function lineAt(a:Array<Float>, direction:Array<Float>):Transform3 {
    var length = Math.sqrt(direction[0] * direction[0] + direction[1] * direction[1] + direction[2] * direction[2]);
    var dx = direction[0] / length, dy = direction[1] / length, dz = direction[2] / length;
    // q = (1 + z.d, z x d) normalised; z x d = (-dy, dx, 0). The wire never points down -Z (it runs across the towers).
    var w = 1 + dz, qx = -dy, qy = dx, norm = Math.sqrt(w * w + qx * qx + qy * qy);
    return new Transform3(a[0], a[1], a[2], qx / norm, qy / norm, 0, w / norm);
  }

  /** A pose's tool Z, the wire's direction. */
  static function toolZ(pose:Transform3):Array<Float> return [
    2 * (pose.qx * pose.qz + pose.qw * pose.qy),
    2 * (pose.qy * pose.qz - pose.qw * pose.qx),
    1 - 2 * (pose.qx * pose.qx + pose.qy * pose.qy)
  ];

  /**
   * The stations' points of the line `target` names (its position on station A, its tool Z along the wire), or null when
   * that line runs parallel to the stations (it never reaches the towers) or its position is not on station A.
   */
  public function stations(target:Transform3, tolerance:Float):Null<{a:Array<Float>, b:Array<Float>}> {
    var d = toolZ(target);
    if (Math.abs(target.y - stationA) > tolerance || Math.abs(d[1]) < 1e-9) return null;
    var a = [target.x, stationA, target.z], scale = (stationB - stationA) / d[1];
    return {a: a, b: [a[0] + scale * d[0], stationB, a[2] + scale * d[2]]};
  }

  /** The joints that put the wire through `a` (on station A) and `b` (on station B). */
  public function jointsThrough(a:Array<Float>, b:Array<Float>):Array<Float> {
    var l = crossing(a, b, left.plane, stationA, stationB), r = crossing(a, b, right.plane, stationA, stationB);
    return [l[0] - left.x0, l[2] - left.z0, r[0] - right.x0, r[2] - right.z0];
  }

  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    if (tolerance == null) throw "Wire IK needs a pose and a tolerance";
    var points = stations(target, tolerance.position);
    if (points == null) return null;
    var q = jointsThrough(points.a, points.b);
    return springProblem(q) == null ? q : null;
  }

  /** One solution or none: the wire's line fixes all four axes. */
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    var q = solvePose(target, [0.0, 0, 0, 0], tolerance, freedom);
    return q == null || maxCount < 1 ? [] : [q];
  }

  /**
   * The joint rates for `twist` at `q`: station A's point moves with the linear velocity, the wire's direction turns
   * with the angular one, and B follows along the turned direction; the joints are affine in the two points.
   */
  public function solveDifferential(q:Array<Float>,
      twist:Twist6, ?redundancyRate:Array<Float>, ?freedom:OrientationPolicy):Null<Array<Float>> {
    var pose = forward(q);
    var d = toolZ(pose);
    if (Math.abs(d[1]) < 1e-9) return null;
    var w = [twist.angularX, twist.angularY, twist.angularZ];
    var dd = [w[1] * d[2] - w[2] * d[1], w[2] * d[0] - w[0] * d[2], w[0] * d[1] - w[1] * d[0]];
    var span = stationB - stationA;
    // B = A + span * d / d_y, so B' = A' + span * (d' d_y - d d'_y) / d_y^2.
    var va = [twist.linearX, 0.0, twist.linearZ];
    var vb = [for (i in 0...3) va[i] + span * (dd[i] * d[1] - d[i] * dd[1]) / (d[1] * d[1])];
    var columns = ruledMap().columns, rates = [0.0, 0, 0, 0];
    var coordinates = [va[0], va[1], va[2], vb[0], vb[1], vb[2]];
    for (c in 0...6) {
      for (j in 0...4) rates[j] += columns[c][j] * coordinates[c];
    }
    return rates;
  }

  /** Each sample's joints, or the spring's or the geometry's diagnostic for the first that has none. */
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> {
    var result:Array<Null<Array<Float>>> = [];
    for (index in 0...request.poses.length) {
      var points = stations(request.poses[index], request.tolerance.position);
      if (points == null) throw 'Wire path sample $index: the wire runs parallel to the towers or leaves station A';
      var q = jointsThrough(points.a, points.b);
      var problem = springProblem(q);
      if (problem != null) throw 'Wire path sample $index: $problem';
      result.push(q);
    }
    return result;
  }

  /**
   * The joints as an affine map of the stations' points (A's x, y, z, then B's): each guide is
   * `(1 - s) A + s B` with s its plane's share between the stations, exactly.
   */
  public function affineMap():Null<AffineJointMap> return ruledMap();

  function ruledMap():AffineJointMap {
    var built = map;
    if (built != null) return built;
    var sl = (left.plane - stationA) / (stationB - stationA), sr = (right.plane - stationA) / (stationB - stationA);
    var columns = [for (_ in 0...6) [0.0, 0, 0, 0]];
    columns[0][0] = 1 - sl;
    columns[3][0] = sl;
    columns[2][1] = 1 - sl;
    columns[5][1] = sl;
    columns[0][2] = 1 - sr;
    columns[3][2] = sr;
    columns[2][3] = 1 - sr;
    columns[5][3] = sr;
    var made = new AffineJointMap([-left.x0, -left.z0, -right.x0, -right.z0], columns, null, null, RuledStations);
    map = made;
    return made;
  }

  function requireJoints(q:Array<Float>):Void
    if (q == null || q.length != 4) throw "Wire kinematics has four joints: x, y, u, v";
}
