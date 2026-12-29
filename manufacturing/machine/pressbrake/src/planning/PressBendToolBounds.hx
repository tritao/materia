package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendZone;
import materia.machine.pressbrake.ToolContactPrism;

/** Exact coordinate extrema can certify separation even when extrusion axes differ. */
class PressBendToolBounds {
  public static function separated(zone:BendZone, placement:Location, tool:ToolContactPrism):Bool {
    for (axis in 0...3) {
      final stock = projection(zone, placement, axis);
      var low = axis == 0 ? tool.start : Math.POSITIVE_INFINITY;
      var high = axis == 0 ? tool.end : Math.NEGATIVE_INFINITY;
      if (axis != 0) {
        for (loop in tool.section.loops()) {
          for (segment in loop) {
            for (point in segment.extrema()) {
              final value = axis == 1 ? point.x : point.y;
              low = Math.min(low, value);
              high = Math.max(high, value);
            }
          }
        }
      }
      if (stock[1] <= low + 1e-8 || high <= stock[0] + 1e-8) return true;
    }
    return false;
  }
  /** Radial and extrusion coordinates are affine; extrema lie at their endpoints. */
  public static function projection(zone:BendZone, placement:Location, axis:Int):Array<Float> {
    return projectionAlong(zone,
      placement,
      if (axis == 0) Vector(1, 0, 0) else if (axis == 1) Vector(0, 1, 0) else Vector(0, 0, 1));
  }
  public static function projectionAlong(zone:BendZone, placement:Location, axis:Vector):Array<Float> {
    final fractions = [0.0, 1.0];
    final angle = Math.abs(zone.angle);
    if (angle > 0) {
      final frame = placement.compose(zone.frame);
      final x = frame.direction(Vector(1, 0, 0)).dot(axis);
      final z = frame.direction(Vector(0, 0, 1)).dot(axis) * (zone.angle > 0 ? 1 : -1);
      var event = Math.atan2(-x, z);
      while (event < 0) event += Math.PI;
      while (event <= angle) {
        fractions.push(event / angle);
        event += Math.PI;
      }
    }
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (fraction in fractions) {
      for (along in [0.0, zone.width]) {
        for (depth in [0.0, zone.thickness]) {
          final value = placement.plane.toWorld(zone.point(fraction, along, depth)).dot(axis);
          low = Math.min(low, value);
          high = Math.max(high, value);
        }
      }
    }
    return [low, high];
  }
}
