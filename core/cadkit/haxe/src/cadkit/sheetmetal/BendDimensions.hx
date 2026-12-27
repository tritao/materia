package cadkit.sheetmetal;

import materialkit.sheetmetal.SheetDiagnosis;

/** Bend dimensions in millimetres and radians, measured from the concave surface for either sign. */
class BendDimensions {
  public static function validate(thickness:Float, radius:Float, angle:Float):Void {
    if (!Math.isFinite(thickness) || thickness <= 0) {
      throw new SheetDiagnosis("sheet.invalid-thickness",
        "Thickness must be finite and positive");
    }
    if (!Math.isFinite(radius) || radius < 0) {
      throw new SheetDiagnosis("sheet.invalid-radius",
        "Inner radius must be finite and nonnegative");
    }
    if (!Math.isFinite(angle) || Math.abs(angle) >= 2 * Math.PI) {
      throw new SheetDiagnosis("sheet.invalid-angle",
        "Bend angle must be finite and below one full turn");
    }
  }

  /** `BA = |θ|·(R + K(R/T)·T)`, the neutral length of every bend whatever made its radius (SM-D3). */
  public static function allowance(material:SheetMaterial, radius:Float, angle:Float):Float {
    validate(material.thickness, radius, angle);
    return Math.abs(angle) * (radius + material.neutralOffset(radius));
  }

  public static function outsideSetback(thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    sharpAngle(angle);
    return (radius + thickness) * Math.tan(Math.abs(angle) / 2);
  }

  public static function insideSetback(thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    sharpAngle(angle);
    return radius * Math.tan(Math.abs(angle) / 2);
  }

  public static function deduction(material:SheetMaterial, radius:Float, angle:Float):Float {
    return 2 * outsideSetback(material.thickness, radius, angle) - allowance(material, radius, angle);
  }

  public static function leg(dimension:Float, spec:LengthSpec, thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    if (!Math.isFinite(dimension)) {
      throw new SheetDiagnosis("sheet.invalid-flange-length",
        "Flange dimension must be finite");
    }
    var offset = switch (spec) {
      case Leg:
        0.0;
      case OuterSharp:
        outsideSetback(thickness, radius, angle);
      case InnerSharp:
        insideSetback(thickness, radius, angle);
      case Tangential:
        Math.abs(angle) > Math.PI / 2 ? radius + thickness : outsideSetback(thickness, radius, angle);
    };
    var result = dimension - offset;
    if (result <= 0) {
      throw new SheetDiagnosis("sheet.invalid-flange-length",
        "The drawing dimension leaves no straight flange");
    }
    return result;
  }

  static function sharpAngle(angle:Float):Void {
    if (Math.abs(angle) > 179 * Math.PI / 180) {
      throw new SheetDiagnosis("sheet.sharp-length-angle",
        "Sharp dimensions are undefined above 179 degrees");
    }
  }
}
