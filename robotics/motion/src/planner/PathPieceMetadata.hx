package materia.motion.planner;

import materia.motion.path.ArcSegment;
import materia.motion.path.CircularSegment;
import materia.motion.path.PoseArc;
import materia.motion.path.PoseGeometry;
import materia.motion.path.PosePath;

/** Immutable authored piece identity and its circular angular rate per metre. */
class PathPieceMetadata {
  /** Zero for non-circular pieces; the native closure residual still bounds every path term. */
  public final angularRate:Float;
  public function new(public final id:Int, angularRate:Float = 0.0) {
    if (id <= 0 || !Math.isFinite(angularRate)
      || angularRate < 0) {
      throw "Path piece metadata needs a positive identity and finite nonnegative angular rate";
    }
    this.angularRate = angularRate;
  }
  public static function of(path:PosePath, distances:Array<Float>):Array<Null<PathPieceMetadata>> {
    final pieces:Array<PathPieceMetadata> = [];
    for (index in 0...path.primitives.length) {
      final primitive = path.primitives[index];
      var rate = 0.0;
      if ((primitive is PoseArc)) rate = 1 / primitive.radius;
      else if ((primitive is PoseGeometry)) {
        final geometry = primitive.geometry;
        switch geometry {
          case arc is ArcSegment:
            rate = 1 / arc.radius;
          case circular is CircularSegment:
            rate = Math.abs(circular.sweepAngle) / circular.length();
          case _:
        }
      }
      pieces.push(PathPieceMetadata(index + 1, rate));
    }
    return [for (span in 0...distances.length - 1) pieces[path.indexAt((distances[span] + distances[span + 1]) * 0.5)]];
  }
}
