package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;

/** Hem dimensions derive one circular bend and one straight return, without hidden clearance gaps. */
class HemGeometry {
  public static function derive(type:HemType,
      length:Float, gap:Float, thickness:Float, radius:Null<Float>):HemDimensions {
    BendDimensions.validate(thickness, 0, 0);
    if (!Math.isFinite(length) || length <= 0 || !Math.isFinite(gap)
      || gap < 0) {
      throw SheetDiagnosis("sheet.invalid-hem",
        "Hem length must be positive and its gap nonnegative");
    }
    if (type == Closed) {
      if (gap != 0 || radius != null) {
        throw SheetDiagnosis("sheet.invalid-hem",
          "A closed hem derives zero gap and zero inner radius");
      }
      return HemDimensions(Math.PI, 0);
    }
    if (type == Open) {
      if (gap <= 0 || radius != null) {
        throw SheetDiagnosis("sheet.invalid-hem",
          "An open hem derives its radius from a positive gap");
      }
      return HemDimensions(Math.PI, gap / 2);
    }
    if (radius == null || !Math.isFinite(radius) || radius <= 0
      || gap >= 2 * radius) {
      throw SheetDiagnosis("sheet.invalid-hem",
        "A teardrop hem needs a positive bulb radius and a tip gap below its diameter");
    }
    final magnitude = Math.sqrt(radius * radius + length * length);
    final angle = 2 * Math.PI - Math.acos((radius - gap) / magnitude) - Math.atan2(length, radius);
    if (gap - thickness * Math.cos(angle) < -1e-9) {
      throw SheetDiagnosis("sheet.hem-clearance",
        "The return tip would penetrate the parent surface");
    }
    return HemDimensions(angle, radius);
  }
}

struct HemDimensions implements Hashable {
  public function new(public final angle:Float, public final radius:Float) {}
}
