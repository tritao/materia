package materia.process;

import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;

/** Preserves authored primitive geometry when restarting inside a path. */
class ProcessPathSlice {
  public static function from(path:PosePath, startDistance:Float):PosePath {
    if (path == null || !Math.isFinite(startDistance) || startDistance < 0.0
      || startDistance >= path.length()) {
      throw "Process path restart distance lies outside the path";
    }
    final pieces:Array<PosePrimitive> = [];
    var offset = 0.0;
    for (primitive in path.primitives) {
      final end = offset + primitive.length();
      if (end > startDistance + 1e-12) {
        final localStart = Math.max(0.0, startDistance - offset);
        pieces.push(materia.motion.path.PoseSlice(primitive, localStart, primitive.length()));
      }
      offset = end;
    }
    return PosePath(path.frameId, pieces);
  }
}
