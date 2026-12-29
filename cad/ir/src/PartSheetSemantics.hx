package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.ResolvedSheetBendKinematics;
import materia.cad.ir.PartFeatureSemantics.ResolvedSheetJogGeometry;
import materia.cad.ir.PartFeatureSemantics.SheetFlangePosition;
import materia.cad.ir.PartFeatureSemantics.SheetLengthSpec;
import materia.cad.ir.PartFeatureSemantics.SheetReliefKind;
import materia.cad.ir.PartFeatureSemantics.SheetSideKind;

/**
 * Sheet-metal flange, bend allowance and bend kinematics semantics. `PartFeatureSemantics` is the public entry point
 * and documents each function.
 */
internal class PartSheetSemantics {
  public static function parseSheetLengthSpec(raw:String):Result<SheetLengthSpec, String> {
    return switch raw.trim().toLowerCase() {
      case "leg": Ok(SheetLeg);
      case "outer-sharp", "outer_sharp": Ok(SheetOuterSharp);
      case "inner-sharp", "inner_sharp": Ok(SheetInnerSharp);
      case "tangential": Ok(SheetTangential);
      case other: Err('Unknown sheet length_spec "$other"');
    };
  }

  public static function parseSheetFlangePosition(raw:String):Result<SheetFlangePosition, String> {
    return switch raw.trim().toLowerCase() {
      case "material-inside", "material_inside": Ok(SheetMaterialInside);
      case "material-outside", "material_outside": Ok(SheetMaterialOutside);
      case "bend-outside", "bend_outside": Ok(SheetBendOutside);
      case "offset": Ok(SheetOffset);
      case other: Err('Unknown sheet flange position "$other"');
    };
  }

  public static function parseSheetSide(raw:String):Result<SheetSideKind, String> {
    return switch raw.trim().toUpperCase() {
      case "A": Ok(SheetSideA);
      case "B": Ok(SheetSideB);
      case other: Err('Unknown sheet side "$other" (expected A or B)');
    };
  }

  public static function parseSheetReliefKind(raw:String):Result<SheetReliefKind, String> {
    return switch raw.trim().toLowerCase() {
      case "none", "": Ok(SheetReliefNone);
      case "rectangular", "rect", "square": Ok(SheetReliefRectangular);
      case "circular", "round": Ok(SheetReliefCircular);
      case "obround": Ok(SheetReliefObround);
      case other: Err('Unknown sheet bend relief "$other" (expected none, rectangular, circular, or obround)');
    };
  }

  public static function validateSheetBendParams(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Bool, String> {
    if (!Math.isFinite(thickness) || thickness <= 0.0) {
      return Err("Thickness must be finite and positive");
    }
    if (!Math.isFinite(innerRadius) || innerRadius < 0.0) {
      return Err("Inner radius must be finite and nonnegative");
    }
    if (!Math.isFinite(angleRad) || Math.abs(angleRad) >= 2.0 * Math.PI) {
      return Err("Bend angle must be finite and below one full turn");
    }
    return Ok(true);
  }

  static function interpolateKTable(ratio:Float, ratios:Array<Float>, ks:Array<Float>):Float {
    if (ratio <= ratios[0]) return ks[0];
    final last = ratios.length - 1;
    if (ratio >= ratios[last]) return ks[last];
    for (i in 0...last) {
      if (ratio >= ratios[i] && ratio <= ratios[i + 1]) {
        final t = (ratio - ratios[i]) / (ratios[i + 1] - ratios[i]);
        return ks[i] + t * (ks[i + 1] - ks[i]);
      }
    }
    return ks[last];
  }

  public static function sheetMaterialKFactor(materialId:String, innerRadius:Float, thickness:Float,
      explicitKFactor:Null<Float>):Result<Float, String> {
    if (!Math.isFinite(thickness) || thickness <= 0.0 || !Math.isFinite(innerRadius) || innerRadius < 0.0) {
      return Err("sheet K-factor requires positive thickness and non-negative inner radius");
    }
    if (explicitKFactor != null) {
      if (!Math.isFinite(explicitKFactor) || explicitKFactor <= 0.0 || explicitKFactor > 0.5) {
        return Err("sheet k_factor must be finite and in (0, 0.5]");
      }
      return Ok(explicitKFactor);
    }
    final ratio = innerRadius / thickness;
    return switch materialId.trim().toLowerCase() {
      case "mild-steel":
        Ok(interpolateKTable(ratio, [0.0, 1.0, 3.0], [0.30, 0.38, 0.45]));
      case "aluminium-5052-h32":
        Ok(interpolateKTable(ratio, [0.0, 1.0, 3.0], [0.33, 0.40, 0.45]));
      default:
        Ok(0.44);
    };
  }

  public static function sheetDefaultBendRadius(materialId:String, thickness:Float,
      flangeRadius:Null<Float>, baseBendRadius:Null<Float>):Result<Float, String> {
    if (!Math.isFinite(thickness) || thickness <= 0.0) {
      return Err("sheet thickness must be finite and positive");
    }
    final r = flangeRadius ?? baseBendRadius ?? switch materialId.trim().toLowerCase() {
      case "mild-steel", "aluminium-5052-h32": thickness;
      default: thickness;
    };
    if (!Math.isFinite(r) || r < 0.0) {
      return Err("sheet bend radius must be finite and nonnegative");
    }
    return Ok(r);
  }

  public static function sheetBendAllowance(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (!Math.isFinite(kFactor) || kFactor < 0.0 || kFactor > 1.0) {
      return Err("K-factor must be finite and in [0, 1]");
    }
    return Ok(Math.abs(angleRad) * (innerRadius + kFactor * thickness));
  }

  public static function sheetOutsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (Math.abs(angleRad) > 179.0 * Math.PI / 180.0) {
      return Err("Sharp dimensions are undefined above 179 degrees");
    }
    return Ok((innerRadius + thickness) * Math.tan(Math.abs(angleRad) * 0.5));
  }

  public static function sheetInsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (Math.abs(angleRad) > 179.0 * Math.PI / 180.0) {
      return Err("Sharp dimensions are undefined above 179 degrees");
    }
    return Ok(innerRadius * Math.tan(Math.abs(angleRad) * 0.5));
  }

  public static function sheetBendDeduction(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String> {
    final ossb = try sheetOutsideSetback(thickness, innerRadius, angleRad);
    final ba = try sheetBendAllowance(thickness, innerRadius, angleRad, kFactor);
    return Ok(2.0 * ossb - ba);
  }

  public static function sheetBendAllowanceFromDeduction(thickness:Float, innerRadius:Float, angleRad:Float,
      bendDeduction:Float):Result<Float, String> {
    if (!Math.isFinite(bendDeduction) || bendDeduction < 0.0) {
      return Err("sheet bend_deduction must be finite and nonnegative");
    }
    final ossb = try sheetOutsideSetback(thickness, innerRadius, angleRad);
    final ba = 2.0 * ossb - bendDeduction;
    if (!Math.isFinite(ba) || ba <= 0.0) {
      return Err('sheet bend_deduction ($bendDeduction) leaves non-positive bend allowance ($ba)');
    }
    return Ok(ba);
  }

  public static function resolveSheetBendAllowance(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float, bendDeductionOpt:Null<Float>):Result<{
        allowance:Float,
        outsideSetback:Float,
        insideSetback:Float,
        deduction:Float
      }, String> {
    final ossb = try sheetOutsideSetback(thickness, innerRadius, angleRad);
    final issb = try sheetInsideSetback(thickness, innerRadius, angleRad);
    if (bendDeductionOpt != null) {
      final ba = try sheetBendAllowanceFromDeduction(thickness, innerRadius, angleRad, bendDeductionOpt);
      return Ok({
        allowance: ba,
        outsideSetback: ossb,
        insideSetback: issb,
        deduction: bendDeductionOpt
      });
    }
    final ba = try sheetBendAllowance(thickness, innerRadius, angleRad, kFactor);
    return Ok({
      allowance: ba,
      outsideSetback: ossb,
      insideSetback: issb,
      deduction: 2.0 * ossb - ba
    });
  }

  public static function computeSheetJogGeometry(offset:Float, angleRad:Float, innerRadius:Float,
      thickness:Float, kFactor:Float, bendDeductionOpt:Null<Float> = null):Result<ResolvedSheetJogGeometry, String> {
    if (!Math.isFinite(offset) || offset <= 1e-6) {
      return Err("sheet jog offset must be finite and positive");
    }
    final absAngle = Math.abs(angleRad);
    if (!Math.isFinite(absAngle) || absAngle <= 1e-4 || absAngle > Math.PI * 0.5 + 1e-6) {
      return Err("sheet jog angle must be finite and in (0, 90] degrees");
    }
    try validateSheetBendParams(thickness, innerRadius, absAngle);
    final effRadius = innerRadius + thickness * 0.5;
    final bendRise = 2.0 * effRadius * (1.0 - Math.cos(absAngle));
    final sinA = Math.sin(absAngle);
    final riserLeg = (offset - bendRise) / sinA;
    if (!Math.isFinite(riserLeg) || riserLeg <= 0.1) {
      return Err('sheet jog offset ($offset) is too small for thickness ($thickness) and bend radius ($innerRadius)');
    }
    final bendMetrics = try resolveSheetBendAllowance(thickness, innerRadius, absAngle, kFactor, bendDeductionOpt);
    final flatRiserSpan = riserLeg + 2.0 * bendMetrics.allowance;
    return Ok(ResolvedSheetJogGeometry(offset, absAngle, innerRadius, riserLeg, bendMetrics.allowance,
      bendMetrics.deduction, flatRiserSpan));
  }

  public static function sheetFlangeLeg(dimension:Float, spec:SheetLengthSpec, thickness:Float,
      innerRadius:Float, angleRad:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (!Math.isFinite(dimension)) return Err("Flange dimension must be finite");
    final offset = switch spec {
      case SheetLeg: 0.0;
      case SheetOuterSharp: try sheetOutsideSetback(thickness, innerRadius, angleRad);
      case SheetInnerSharp: try sheetInsideSetback(thickness, innerRadius, angleRad);
      case SheetTangential:
        Math.abs(angleRad) > Math.PI * 0.5
          ? (innerRadius + thickness)
          : try sheetOutsideSetback(thickness, innerRadius, angleRad);
    };
    final result = dimension - offset;
    if (result <= 0.0) return Err("The drawing dimension leaves no straight flange");
    return Ok(result);
  }

  public static function sheetFlangePositionShift(position:SheetFlangePosition, thickness:Float,
      innerRadius:Float, angleRad:Float, offset:Float):Result<Float, String> {
    if (!Math.isFinite(offset)) return Err("Flange offset must be finite");
    return switch position {
      case SheetMaterialInside: Ok(-(try sheetOutsideSetback(thickness, innerRadius, angleRad)));
      case SheetMaterialOutside: Ok(-(try sheetInsideSetback(thickness, innerRadius, angleRad)));
      case SheetBendOutside: Ok(0.0);
      case SheetOffset: Ok(offset);
    };
  }

  public static function computeSheetBendKinematics(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<ResolvedSheetBendKinematics, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (Math.abs(angleRad) <= 1e-12) return Err("A bend requires a nonzero bend angle");
    final ba = try sheetBendAllowance(thickness, innerRadius, angleRad, kFactor);
    final ossb = Math.abs(angleRad) <= 179.0 * Math.PI / 180.0
      ? (innerRadius + thickness) * Math.tan(Math.abs(angleRad) * 0.5)
      : 0.0;
    final issb = Math.abs(angleRad) <= 179.0 * Math.PI / 180.0
      ? innerRadius * Math.tan(Math.abs(angleRad) * 0.5)
      : 0.0;
    final bd = Math.abs(angleRad) <= 179.0 * Math.PI / 180.0 ? (2.0 * ossb - ba) : 0.0;
    final neutralOffset = kFactor * thickness;
    final neutralRadius = innerRadius + neutralOffset;
    final sign = angleRad > 0.0 ? 1.0 : -1.0;
    final sideRadius = angleRad > 0.0 ? innerRadius : (innerRadius + thickness);
    final bendAxisLocalZ = angleRad > 0.0 ? sideRadius : -sideRadius;
    final absA = Math.abs(angleRad);
    final oneMinusCos = 2.0 * Math.sin(absA * 0.5) * Math.sin(absA * 0.5);
    final endLocalX = sideRadius * Math.sin(absA);
    final endLocalZ = sign * sideRadius * oneMinusCos;
    final endXAxisX = Math.cos(angleRad);
    final endXAxisZ = Math.sin(angleRad);
    final endZAxisX = -Math.sin(angleRad);
    final endZAxisZ = Math.cos(angleRad);
    return Ok(ResolvedSheetBendKinematics(thickness, innerRadius, angleRad, kFactor, neutralOffset,
      neutralRadius, ba, ossb, issb, bd, sideRadius, bendAxisLocalZ, endLocalX, endLocalZ, endXAxisX,
      endXAxisZ, endZAxisX, endZAxisZ));
  }
}
