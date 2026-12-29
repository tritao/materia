package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.WallOutline;
import materia.machine.pressbrake.ToolContactPrism;
import materia.spatial.Vec2;

/** Exact support intervals certify clearance; failure to separate is not a collision verdict. */
class PressBendToolSeparation {
  public static function clear(zone:BendZone, placement:Location, tool:ToolContactPrism):Bool {
    if (PressBendToolBounds.separated(zone, placement, tool)) return true;
    final frame = placement.compose(zone.frame);
    final end = placement.compose(zone.endFrame());
    final axes = [
      Vector(1, 0, 0),
      Vector(0, 1, 0),
      Vector(0, 0, 1),
      frame.direction(Vector(1, 0, 0)),
      frame.direction(Vector(0, 0, 1)),
      end.direction(Vector(1, 0, 0)),
      end.direction(Vector(0, 0, 1))
    ];
    var lowY = Math.POSITIVE_INFINITY;
    var highY = Math.NEGATIVE_INFINITY;
    var lowZ = Math.POSITIVE_INFINITY;
    var highZ = Math.NEGATIVE_INFINITY;
    for (loop in tool.section.loops()) {
      for (segment in loop) {
        for (p in segment.extrema()) {
          lowY = Math.min(lowY, p.x);
          highY = Math.max(highY, p.x);
          lowZ = Math.min(lowZ, p.y);
          highZ = Math.max(highZ, p.y);
        }
      }
    }
    final middle = (lowY + highY) / 2;
    for (interval in [[lowY, middle], [middle, highY]]) {
      final clip = WallOutline.polygon([
        Vec2(interval[0], lowZ - 1),
        Vec2(interval[1], lowZ - 1),
        Vec2(interval[1], highZ + 1),
        Vec2(interval[0], highZ + 1)
      ]);
      for (section in OutlineBoolean.intersection(tool.section, clip, "tool-support-interval")) {
        var separated = false;
        for (axis in axes) {
          final stock = PressBendToolBounds.projectionAlong(zone, placement, axis);
          final cap = project(section, axis);
          final first = axis.x * tool.start;
          final last = axis.x * tool.end;
          final low = cap[0] + Math.min(first, last);
          final high = cap[1] + Math.max(first, last);
          if (stock[1] <= low + 1e-8 || high <= stock[0] + 1e-8) {
            separated = true;
            break;
          }
        }
        if (!separated) return false;
      }
    }
    return true;
  }
  static function project(section:WallOutline, axis:Vector):Array<Float> {
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (loop in section.loops()) {
      for (segment in loop) {
        final points = [segment.start, segment.end];
        if (!segment.isLine()) {
          final center = segment.arcCenter();
          final angle = Math.atan2(axis.z, axis.y);
          for (a in [angle, angle + Math.PI]) {
            final point = Vec2(center.x + segment.radius * Math.cos(a), center.y + segment.radius * Math.sin(a));
            if (segment.fractionAt(point) <= 1 + 1e-12) points.push(point);
          }
        }
        for (point in points) {
          final value = axis.y * point.x + axis.z * point.y;
          low = Math.min(low, value);
          high = Math.max(high, value);
        }
      }
    }
    return [low, high];
  }
}
