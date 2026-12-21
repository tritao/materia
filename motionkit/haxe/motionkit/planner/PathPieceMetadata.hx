package motionkit.planner;

import motionkit.path.ArcSegment;
import motionkit.path.CircularSegment;
import motionkit.path.PoseArc;
import motionkit.path.PoseGeometry;
import motionkit.path.PosePath;

/** Immutable authored piece identity and its circular angular rate per metre. */
class PathPieceMetadata {
  public final id:Int;
  /** Zero for non-circular pieces; the native closure residual still bounds every path term. */
  public final angularRate:Float;
  public function new(id:Int, angularRate:Float = 0.0) {
    if (id <= 0 || !Math.isFinite(angularRate)
      || angularRate < 0) throw "Path piece metadata needs a positive identity and finite nonnegative angular rate";
    this.id = id;
    this.angularRate = angularRate;
  }
  public static function of(path:PosePath, distances:Array<Float>):Array<Null<PathPieceMetadata>> {
    var pieces:Array<PathPieceMetadata> = [];
    for (index in 0...path.primitives.length) {
      var primitive = path.primitives[index];
      var rate = 0.0;
      if (Std.isOfType(primitive, PoseArc)) rate = 1 / (cast primitive:PoseArc).radius;
      else if (Std.isOfType(primitive, PoseGeometry)) {
        var geometry = (cast primitive:PoseGeometry).geometry;
        switch geometry.kind() {
          case Arc:
            rate = 1 / (cast geometry:ArcSegment).radius;
          case Circular:
            var circular:CircularSegment = cast geometry;
            rate = Math.abs(circular.sweepAngle) / circular.length();
          case Line, Blend:
        }
      }
      pieces.push(new PathPieceMetadata(index + 1, rate));
    }
    return [for (span in 0...distances.length - 1) pieces[path.indexAt((distances[span] + distances[span + 1]) * 0.5)]];
  }
}
