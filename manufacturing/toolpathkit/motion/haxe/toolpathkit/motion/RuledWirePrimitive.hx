package toolpathkit.motion;

import motionkit.path.OrientationPolicy;
import motionkit.path.PoseDerivatives;
import motionkit.path.PoseWaypoint;
import motionkit.path.RuledPathPrimitive;
import spatialkit.Transform3;
import spatialkit.Vec3;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;
import toolpathkit.setup.WireFrame;

/** Retains exact paired curves and their physical station coordinates.
    Common distance measures the faster face; this primitive never blends
    one face independently of the other. */
class RuledWirePrimitive implements RuledPathPrimitive {
  public final geometry:PathGeometry;
  public final frame:WireFrame;
  public final origin:Vec3;
  public final feed:Float;
  public final processContext:Null<WireMotionContext>;
  final positionTolerance:Float;
  final orientationTolerance:Float;
  final spanLength:Float;

  public function new(geometry:PathGeometry, frame:WireFrame, origin:Vec3, feed:Float,
      positionTolerance:Float, orientationTolerance:Float, ?processContext:WireMotionContext) {
    if (frame == null) throw "Wire primitive needs a frame and work origin";
    for (value in [origin.x, origin.y, origin.z, feed, positionTolerance, orientationTolerance])
      if (!Math.isFinite(value)) throw "Wire primitive needs finite coordinates, feed and tolerances";
    if (feed <= 0 || positionTolerance < 0 || orientationTolerance < 0)
      throw "Wire primitive needs positive feed and nonnegative tolerances";
    spanLength = RuledGeometry.length(geometry);
    var start = RuledGeometry.pointsAt(geometry, 0), end = RuledGeometry.pointsAt(geometry, spanLength);
    for (p in [start.a, end.a])
      if (Math.abs(p.z - frame.stationA) > 1e-12) throw "Wire side A is outside its station";
    for (p in [start.b, end.b])
      if (Math.abs(p.z - frame.stationB) > 1e-12) throw "Wire side B is outside its station";
    this.geometry = geometry;
    this.frame = frame;
    this.origin = origin;
    this.feed = feed;
    this.positionTolerance = positionTolerance;
    this.orientationTolerance = orientationTolerance;
    this.processContext = processContext;
  }

  public function length():Float return spanLength;
  public function speedLimit():Float return feed;
  public function orientationPolicy():OrientationPolicy return FreeAboutTool;
  public function stationsLinear():Bool return switch geometry {
    case Ruled(Line(_, _), Line(_, _)): true;
    case _: false;
  };
  public function startWaypoint():PoseWaypoint return waypointAt(0);
  public function endWaypoint():PoseWaypoint return waypointAt(spanLength);

  public function stationCoordinatesAt(distance:Float):Array<Float> {
    var pair = frame.pointsAt(geometry, distance);
    return [
      pair.a.x + origin.x, pair.a.y + origin.y, pair.a.z + origin.z,
      pair.b.x + origin.x, pair.b.y + origin.y, pair.b.z + origin.z
    ];
  }

  public function stationRatesAt(distance:Float):Array<Float> {
    var pair = RuledGeometry.ratesAt(geometry, distance);
    return vector(pair.a).concat(vector(pair.b));
  }

  public function stationSecondAt(distance:Float):Array<Float> {
    var pair = RuledGeometry.curvatureAt(geometry, distance);
    return vector(pair.a).concat(vector(pair.b));
  }

  function vector(point:Vec3):Array<Float> {
    var p = frame.vector(point);
    return [p.x, p.y, p.z];
  }

  public function waypointAt(distance:Float):PoseWaypoint {
    var p = stationCoordinatesAt(distance), w = unit([p[3] - p[0], p[4] - p[1], p[5] - p[2]]);
    var qw = 1 + w[2], qx = -w[1], qy = w[0], norm = Math.sqrt(qw * qw + qx * qx + qy * qy);
    var pose = norm == 0 ? new Transform3(p[0], p[1], p[2], 1, 0, 0, 0) : new Transform3(p[0],
      p[1],
      p[2],
      qx / norm,
      qy / norm,
      0,
      qw / norm);
    return new PoseWaypoint(pose, positionTolerance, orientationTolerance);
  }

  public function derivativesAt(distance:Float):PoseDerivatives {
    var p = stationCoordinatesAt(distance), first = stationRatesAt(distance), second = stationSecondAt(distance);
    var d = [for (i in 0...3) p[i + 3] - p[i]], d1 = [for (i in 0...3) first[i + 3] - first[i]];
    var d2 = [for (i in 0...3) second[i + 3] - second[i]], size = Math.sqrt(dot(d, d)), w = unit(d);
    var lengthRate = dot(w, d1), w1 = [for (i in 0...3)(d1[i] - w[i] * lengthRate) / size];
    var lengthSecond = dot(w1, d1) + dot(w, d2);
    var w2 = [for (i in 0...3)(d2[i] - w[i] * lengthSecond - 2 * w1[i] * lengthRate) / size];
    return new PoseDerivatives(first.slice(0, 3), cross(w, w1), second.slice(0, 3), cross(w, w2));
  }

  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function unit(a:Array<Float>):Array<Float> {
    var size = Math.sqrt(dot(a, a));
    if (!(size > 0) || !Math.isFinite(size)) throw "Wire stations must be finite and distinct";
    return [for (v in a) v / size];
  }

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}
