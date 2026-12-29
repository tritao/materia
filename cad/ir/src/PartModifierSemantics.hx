package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.EdgePosition;
import materia.cad.ir.PartFeatureSemantics.EdgeSelectorKind;
import materia.cad.ir.PartFeatureSemantics.ResolvedRibSpec;
import materia.cad.ir.PartFeatureSemantics.ResolvedShellThickness;
import materia.cad.ir.PartFeatureSemantics.RibSide;
import materia.cad.ir.PartFeatureSemantics.ShellFaceDirection;

/**
 * Rib, shell, draft, fillet and chamfer semantics. `PartFeatureSemantics` is the public entry point and documents
 * each function.
 */
internal class PartModifierSemantics {
  public static function parseRibSide(raw:Null<String>):Result<RibSide, String> {
    if (raw == null || raw.trim() == "") return Ok(Midplane);
    return switch raw.trim().toLowerCase() {
      case "midplane", "both", "symmetric", "center", "centre": Ok(Midplane);
      case "positive", "left", "+z", "plus": Ok(Positive);
      case "negative", "right", "-z", "minus": Ok(Negative);
      case other: Err('Unknown rib side "$other" (expected midplane, positive/left, or negative/right)');
    };
  }

  public static function flipRibSide(side:RibSide):RibSide return switch side {
    case Midplane: Midplane;
    case Positive: Negative;
    case Negative: Positive;
  };

  public static function ribSideToken(side:RibSide):String return switch side {
    case Midplane: "midplane";
    case Positive: "positive";
    case Negative: "negative";
  };

  public static function validateRibSectionRefs(hasPath:Bool, hasProfile:Bool,
      hasSource:Bool):Result<Bool, String> {
    if (hasPath && hasProfile) return Err("rib cannot specify both path and profile");
    if (!hasPath && !hasProfile && !hasSource) return Err("rib requires path, profile, or source");
    return Ok(true);
  }

  public static function resolveRibSpec(openWeb:Bool, thickness:Null<Float>, depth:Null<Float>, draftDeg:Float,
      rawSide:Null<String>, reversed:Bool = false, allowSignedDepth:Bool = false):Result<ResolvedRibSpec, String> {
    if (thickness == null || !Math.isFinite(thickness) || thickness <= 1e-9) {
      return Err("rib thickness must be finite and positive");
    }
    if (!isValidDraftAngleDeg(draftDeg)) {
      return Err('rib draft angle must be finite and in (-85, 85) degrees (got $draftDeg)');
    }
    final parsedSide = try parseRibSide(rawSide);
    if (openWeb) {
      if (depth == null || !Math.isFinite(depth)) {
        return Err("open-path rib requires finite depth");
      }
      if (!allowSignedDepth && depth <= 1e-12) {
        return Err("open-path rib requires positive depth");
      }
      if (allowSignedDepth && Math.abs(depth) <= 1e-12) {
        return Err("open-path rib requires nonzero depth");
      }
      final signedDepth = reversed ? -depth : depth;
      return Ok(ResolvedRibSpec(true, thickness, signedDepth, draftDeg, parsedSide));
    }
    final effectiveSide = reversed ? flipRibSide(parsedSide) : parsedSide;
    return Ok(ResolvedRibSpec(false, thickness, 0.0, draftDeg, effectiveSide));
  }

  public static function isShellOutward(rawThickness:Float, explicitOutward:Null<Bool>, hasOpenFaces:Bool):Bool {
    if (rawThickness < 0.0) return false;
    if (explicitOutward != null) return explicitOutward;
    return !hasOpenFaces;
  }

  public static function signedShellThickness(rawThickness:Float, explicitOutward:Null<Bool>,
      hasOpenFaces:Bool):Float {
    final mag = Math.abs(rawThickness);
    return isShellOutward(rawThickness, explicitOutward, hasOpenFaces) ? mag : -mag;
  }

  public static function resolveShellThickness(rawThickness:Null<Float>, explicitOutward:Null<Bool>,
      hasOpenFaces:Bool):Result<ResolvedShellThickness, String> {
    if (rawThickness == null || !Math.isFinite(rawThickness) || Math.abs(rawThickness) <= 1e-9) {
      return Err("shell thickness must be finite and nonzero");
    }
    final outward = isShellOutward(rawThickness, explicitOutward, hasOpenFaces);
    final mag = Math.abs(rawThickness);
    final signed = outward ? mag : -mag;
    return Ok(ResolvedShellThickness(mag, signed, outward));
  }

  public static function parseShellFaceToken(raw:String,
      allowEmpty:Bool = false):Result<ShellFaceDirection, String> {
    final norm = raw.trim().toLowerCase();
    return switch norm {
      case "" if (allowEmpty): Ok(Closed);
      case "none", "closed": Ok(Closed);
      case "top", "+z": Ok(AxisMax);
      case "bottom", "-z": Ok(AxisMin);
      case "top_bottom", "top-bottom", "ends": Ok(AxisEnds);
      case "right", "+x": Ok(XMax);
      case "left", "-x": Ok(XMin);
      case "back", "+y": Ok(YMax);
      case "front", "-y": Ok(YMin);
      case other: Err('Unsupported shell open_faces selector "$other"');
    };
  }

  public static function isValidShellFaceToken(raw:String):Bool return parseShellFaceToken(raw, false).isOk();

  public static function resolveShellOpenFaces(tokens:Array<String>):Result<ShellFaceDirection, String> {
    final normalized = [for (tok in tokens) tok.trim().toLowerCase()];
    if (normalized.length == 2
      && (((normalized[0] == "top" || normalized[0] == "+z") && (normalized[1] == "bottom" || normalized[1] == "-z"))
      || ((normalized[0] == "bottom" || normalized[0] == "-z") && (normalized[1] == "top" || normalized[1] == "+z")))) {
      return Ok(AxisEnds);
    }
    if (normalized.length != 1) {
      return Err('Unsupported shell open_faces combination: [${tokens.join(", ")}]');
    }
    return parseShellFaceToken(normalized[0], false);
  }

  public static function isValidDraftAngleDeg(angleDeg:Float):Bool
    return Math.isFinite(angleDeg) && Math.abs(angleDeg) < PartFeatureSemantics.MAX_DRAFT_ANGLE_DEG;

  public static function validateDraftAngleDeg(angleDeg:Float,
      requireNonZero:Bool = true):Result<Float, String> {
    if (!isValidDraftAngleDeg(angleDeg)) {
      return Err('draft angle must be finite and in (-85, 85) degrees (got $angleDeg)');
    }
    if (requireNonZero && Math.abs(angleDeg) <= 1e-6) {
      return Err("draft angle must be nonzero");
    }
    return Ok(angleDeg);
  }

  public static function validateDraftAngleRad(angleRad:Float,
      requireNonZero:Bool = true):Result<Float, String> {
    final deg = angleRad * (180.0 / Math.PI);
    try validateDraftAngleDeg(deg, requireNonZero);
    return Ok(angleRad);
  }

  public static function validateFinishAmount(kind:String, amount:Null<Float>):Result<Float, String> {
    if (amount == null || !Math.isFinite(amount) || !(amount > 0.0)) {
      return Err('$kind requires a finite positive ${kind == "fillet" ? "radius" : "distance"}');
    }
    return Ok(amount);
  }

  public static function parseEdgePosition(position:String):Result<EdgePosition, String> {
    return switch position.trim().toLowerCase() {
      case "all": Ok(PosAll);
      case "min": Ok(PosMin);
      case "max": Ok(PosMax);
      case "ends": Ok(PosEnds);
      case other: Err('Unsupported edge_position "$other"');
    };
  }

  public static function edgePositionSelectors(position:String):Result<Array<String>, String> {
    return switch parseEdgePosition(position) {
      case Ok(PosAll): Ok(["all"]);
      case Ok(PosMax): Ok(["top"]);
      case Ok(PosMin): Ok(["bottom"]);
      case Ok(PosEnds): Ok(["top", "bottom"]);
      case Err(reason): Err(reason);
    };
  }

  public static function parseEdgeSelectorToken(raw:String,
      allowEmpty:Bool = false):Result<EdgeSelectorKind, String> {
    return switch raw.trim().toLowerCase() {
      case "" if (allowEmpty): Ok(SelectAll);
      case "all": Ok(SelectAll);
      case "top": Ok(SelectTop);
      case "bottom": Ok(SelectBottom);
      case "vertical": Ok(SelectVertical);
      case "top_bottom", "top-bottom", "ends": Ok(SelectEnds);
      case other: Err('Unknown edge selector "$other" (expected all, top, bottom, vertical, or top_bottom)');
    };
  }

  public static function edgeSelectorToken(kind:EdgeSelectorKind):String return switch kind {
    case SelectAll: "all";
    case SelectTop: "top";
    case SelectBottom: "bottom";
    case SelectVertical: "vertical";
    case SelectEnds: "ends";
  };

  public static function isValidEdgeSelectorToken(raw:String):Bool return parseEdgeSelectorToken(raw, false).isOk();

  public static function normalizeEdgeSelectorTokens(tokens:Array<String>,
      allowEmpty:Bool = false):Result<Array<EdgeSelectorKind>, String> {
    final out:Array<EdgeSelectorKind> = [];
    for (tok in tokens) {
      out.push(try parseEdgeSelectorToken(tok, allowEmpty));
    }
    return Ok(out);
  }
}
