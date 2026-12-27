package componentkit;

/**
 * Canonical face-removal selector resolved from `.part.hxon` `shell.open_faces`.
 * Shared between `componentkit.FeatureGraphLowerer` (Manifold / FeatureGraph IR)
 * and `cadkit.parametric.DocumentHxonCompiler` (OCCT `ShellFeature`) so both backends
 * interpret shell selectors identically.
 */
enum ShellFaceDirection {
  Closed;
  AxisMax;
  AxisMin;
  AxisEnds;
  XMax;
  XMin;
  YMax;
  YMin;
}

/**
 * Single-source `.part.hxon` feature semantics shared across Layer-0 `FeatureGraphLowerer`
 * and Layer-3 `DocumentHxonCompiler` to prevent OCCT ↔ Manifold behavioral drift.
 */
class PartFeatureSemantics {
  /**
   * Resolve `shell` outward/inward direction from raw thickness, optional explicit `outward` flag,
   * and whether `open_faces` was authored.
   *
   * Convention:
   * - Negative `rawThickness` always shells inward (`false`).
   * - Otherwise explicit `outward` wins when present.
   * - Otherwise `open_faces` defaults to inward (`false`, matching hollow-box authoring).
   * - Otherwise positive thickness with no `open_faces` shells outward (`true`).
   */
  public static function isShellOutward(rawThickness:Float, explicitOutward:Null<Bool>, hasOpenFaces:Bool):Bool {
    if (rawThickness < 0.0) return false;
    if (explicitOutward != null) return explicitOutward;
    return !hasOpenFaces;
  }

  /** Signed thickness in model units for OCCT `MakeThickSolidByJoin` (negative = inward, positive = outward). */
  public static function signedShellThickness(rawThickness:Float, explicitOutward:Null<Bool>,
      hasOpenFaces:Bool):Float {
    final mag = Math.abs(rawThickness);
    return isShellOutward(rawThickness, explicitOutward, hasOpenFaces) ? mag : -mag;
  }

  /** Validate whether a single `shell.open_faces` token is a recognized selector. */
  public static function isValidShellFaceToken(raw:String):Bool return switch raw.trim().toLowerCase() {
    case "none", "closed", "top", "bottom", "front", "back", "left", "right", "top_bottom", "top-bottom", "ends":
      true;
    default:
      false;
  };

  /**
   * Resolve a `.part.hxon` `shell.open_faces` token list to a canonical `ShellFaceDirection`.
   */
  public static function resolveShellOpenFaces(tokens:Array<String>):Result<ShellFaceDirection, String> {
    final normalized = [for (tok in tokens) tok.trim().toLowerCase()];
    if (normalized.length == 2
      && ((normalized[0] == "top" && normalized[1] == "bottom")
        || (normalized[0] == "bottom" && normalized[1] == "top"))) {
      return Ok(AxisEnds);
    }
    if (normalized.length != 1) {
      return Err('Unsupported shell open_faces combination: [${tokens.join(", ")}]');
    }
    return switch normalized[0] {
      case "none", "closed": Ok(Closed);
      case "top": Ok(AxisMax);
      case "bottom": Ok(AxisMin);
      case "top_bottom", "top-bottom", "ends": Ok(AxisEnds);
      case "right": Ok(XMax);
      case "left": Ok(XMin);
      case "back": Ok(YMax);
      case "front": Ok(YMin);
      case other: Err('Unsupported shell open_faces selector "$other"');
    };
  }

  /** Resolve `.part.hxon` `mirror.mode` (`"copy"` -> false, `"both"` / `"fuse"` -> true). */
  public static function mirrorKeepOriginal(mode:String):Result<Bool, String> return switch mode {
    case "copy": Ok(false);
    case "both", "fuse": Ok(true);
    case other: Err('Unsupported mirror mode "$other" (expected copy, both, or fuse)');
  };

  /** True when a draft angle in degrees is finite and within the safe geometric range (< 85°). */
  public static function isValidDraftAngleDeg(angleDeg:Float):Bool
    return Math.isFinite(angleDeg) && Math.abs(angleDeg) < 85.0;

  /** Map `.part.hxon` `edge_position` (`all`, `max`, `min`, `ends`) to FeatureGraph edge selector tokens. */
  public static function edgePositionSelectors(position:String):Result<Array<String>, String> return switch position {
    case "all": Ok(["all"]);
    case "max": Ok(["top"]);
    case "min": Ok(["bottom"]);
    case "ends": Ok(["top", "bottom"]);
    case other: Err('Unsupported edge_position "$other"');
  };

  /** Validate a single FeatureGraph fillet/chamfer edge selector token. */
  public static function isValidEdgeSelectorToken(raw:String):Bool return switch raw.trim().toLowerCase() {
    case "all", "top", "bottom", "vertical", "top_bottom", "top-bottom", "ends": true;
    default: false;
  };
}
