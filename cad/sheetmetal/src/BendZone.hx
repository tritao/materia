package materia.cad.sheetmetal;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;

/** Evaluated bend strip. Its neutral length is fixed; its intermediate radius is derived from angle. */
class BendZone {
  public final innerRadius:Null<Float>;
  public final neutralRadius:Null<Float>;
  final sideRadius:Float;

  public function new(public final id:Int,
      public final frame:Location,
      public final angle:Float,
      public final allowance:Float,
      public final width:Float,
      public final thickness:Float,
      neutralOffset:Float) {
    if (angle == 0) {
      neutralRadius = null;
      innerRadius = null;
      sideRadius = 0;
    } else {
      final q = allowance / Math.abs(angle);
      neutralRadius = q;
      innerRadius = q - neutralOffset;
      sideRadius = q + (angle > 0 ? -neutralOffset : thickness - neutralOffset);
    }
  }

  public function curvedInnerRadius():Float {
    final radius = innerRadius;
    if (radius == null) {
      throw SheetDiagnosis("sheet.flat-bend-radius",
        "A flat strip has no finite inner radius",
        ["bend:" + id]);
    }
    return radius;
  }
  public function curvedNeutralRadius():Float {
    final radius = neutralRadius;
    if (radius == null) {
      throw SheetDiagnosis("sheet.flat-bend-radius",
        "A flat strip has no finite neutral radius",
        ["bend:" + id]);
    }
    return radius;
  }

  /** Strip point: fraction along the arc, distance along the bend edge, depth from side A. */
  public function point(fraction:Float, along:Float = 0, depth:Float = 0):Vector {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1 || !Math.isFinite(along) || along < 0
      || along > width || !Math.isFinite(depth) || depth < 0
      || depth > thickness) {
      throw SheetDiagnosis("sheet.invalid-bend-point",
        "Strip coordinates lie outside the bend",
        ["bend:" + id]);
    }
    if (angle == 0) return frame.plane.toWorld(Vector(allowance * fraction, along, -depth));
    final sign = angle > 0 ? 1.0 : -1.0;
    final a = Math.abs(angle) * fraction;
    final r = sideRadius + sign * depth;
    // 1-cos(a) loses precision near flat; this equivalent expression has the correct limit.
    final oneMinusCos = 2 * Math.sin(a / 2) * Math.sin(a / 2);
    return frame.plane.toWorld(Vector(r * Math.sin(a), along, sign * r * oneMinusCos - depth));
  }

  /** Child attachment plane at the strip's far edge. */
  public function endFrame():Location {
    final x = Vector(Math.cos(angle), 0, Math.sin(angle));
    final z = Vector(-Math.sin(angle), 0, Math.cos(angle));
    return Location(Plane(point(1), frame.direction(x), frame.direction(z)));
  }

  public function axis():Vector {
    if (angle == 0) {
      throw SheetDiagnosis("sheet.flat-bend-axis",
        "A flat strip has no finite cylinder axis",
        ["bend:" + id]);
    }
    return frame.plane.toWorld(Vector(0, 0, angle > 0 ? sideRadius : -sideRadius));
  }
}
