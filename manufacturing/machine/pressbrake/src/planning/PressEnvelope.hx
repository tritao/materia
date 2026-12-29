package materia.machine.pressbrake.planning;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;

/** Plain-number axis-aligned envelope in the press frame, in mm. */
class PressEnvelope {
  public function new(public final minX:Float, public final minY:Float, public final minZ:Float,
      public final maxX:Float, public final maxY:Float, public final maxZ:Float) {
    for (value in [minX,
      minY, minZ, maxX, maxY, maxZ]) {
      if (!Math.isFinite(value)) throw "Press envelope must be finite";
    }
    if (!(maxX > minX && maxY > minY && maxZ > minZ)) throw "Press envelope needs positive extents";
  }
  /** Read a borrowed part; the caller retains ownership. */
  public static function of(part:Part, pose:AssemblyFrame):PressEnvelope {
    final bounds = part.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (x in [low.get_x(),
      high.get_x()]) {
      for (y in [low.get_y(), high.get_y()]) {
        for (z in [low.get_z(), high.get_z()]) {
          final point = AssemblyFrames.transformPoint(pose, x, y, z);
          minX = Math.min(minX, point.x);
          minY = Math.min(minY, point.y);
          minZ = Math.min(minZ, point.z);
          maxX = Math.max(maxX, point.x);
          maxY = Math.max(maxY, point.y);
          maxZ = Math.max(maxZ, point.z);
        }
      }
    }
    return PressEnvelope(minX, minY, minZ, maxX, maxY, maxZ);
  }
}
