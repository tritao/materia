package materia.cad.sheetmetal;

import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.SheetLengthSpec;
import materia.material.sheetmetal.SheetDiagnosis;

/** Bend dimensions in millimetres and radians, measured from the concave surface for either sign. */
class BendDimensions {
  public static function validate(thickness:Float, radius:Float, angle:Float):Void {
    if (!Math.isFinite(thickness) || thickness <= 0) {
      throw SheetDiagnosis("sheet.invalid-thickness",
        "Thickness must be finite and positive");
    }
    if (!Math.isFinite(radius) || radius < 0) {
      throw SheetDiagnosis("sheet.invalid-radius",
        "Inner radius must be finite and nonnegative");
    }
    if (!Math.isFinite(angle) || Math.abs(angle) >= 2 * Math.PI) {
      throw SheetDiagnosis("sheet.invalid-angle",
        "Bend angle must be finite and below one full turn");
    }
  }

  /** `BA = |θ|·(R + K(R/T)·T)`, the neutral length of every bend whatever made its radius (SM-D3). */
  public static function allowance(material:SheetMaterial, radius:Float, angle:Float):Float {
    validate(material.thickness, radius, angle);
    final k = material.neutralOffset(radius) / material.thickness;
    return switch PartFeatureSemantics.sheetBendAllowance(material.thickness, radius, angle, k) {
      case Ok(v): v;
      case Err(msg): throw SheetDiagnosis("sheet.invalid-angle", msg);
    };
  }

  public static function outsideSetback(thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    sharpAngle(angle);
    return switch PartFeatureSemantics.sheetOutsideSetback(thickness, radius, angle) {
      case Ok(v): v;
      case Err(msg): throw SheetDiagnosis("sheet.sharp-length-angle", msg);
    };
  }

  public static function insideSetback(thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    sharpAngle(angle);
    return switch PartFeatureSemantics.sheetInsideSetback(thickness, radius, angle) {
      case Ok(v): v;
      case Err(msg): throw SheetDiagnosis("sheet.sharp-length-angle", msg);
    };
  }

  public static function deduction(material:SheetMaterial, radius:Float, angle:Float):Float {
    validate(material.thickness, radius, angle);
    sharpAngle(angle);
    final k = material.neutralOffset(radius) / material.thickness;
    return switch PartFeatureSemantics.sheetBendDeduction(material.thickness, radius, angle, k) {
      case Ok(v): v;
      case Err(msg): throw SheetDiagnosis("sheet.sharp-length-angle", msg);
    };
  }

  public static function leg(dimension:Float, spec:LengthSpec, thickness:Float, radius:Float, angle:Float):Float {
    validate(thickness, radius, angle);
    if (!Math.isFinite(dimension)) {
      throw SheetDiagnosis("sheet.invalid-flange-length",
        "Flange dimension must be finite");
    }
    if (spec != LengthSpec.Leg) sharpAngle(angle);
    final semSpec = switch spec {
      case Leg: SheetLengthSpec.SheetLeg;
      case OuterSharp: SheetLengthSpec.SheetOuterSharp;
      case InnerSharp: SheetLengthSpec.SheetInnerSharp;
      case Tangential: SheetLengthSpec.SheetTangential;
    };
    return switch PartFeatureSemantics.sheetFlangeLeg(dimension, semSpec, thickness, radius, angle) {
      case Ok(v): v;
      case Err(msg): throw SheetDiagnosis("sheet.invalid-flange-length", msg);
    };
  }

  static function sharpAngle(angle:Float):Void {
    if (Math.abs(angle) > 179 * Math.PI / 180) {
      throw SheetDiagnosis("sheet.sharp-length-angle",
        "Sharp dimensions are undefined above 179 degrees");
    }
  }
}
