package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.AxisAlign;
import materia.cad.ir.PartFeatureSemantics.ImportSpecInput;
import materia.cad.ir.PartFeatureSemantics.MirrorMode;
import materia.cad.ir.PartFeatureSemantics.PlanePreset;
import materia.cad.ir.PartFeatureSemantics.PlanePresetBasis;
import materia.cad.ir.PartFeatureSemantics.ResolvedImportSpec;

/**
 * Block alignment, workplane, pattern, mirror and import-frame semantics. `PartFeatureSemantics` is the public entry
 * point and documents each function.
 */
internal class PartPlacementSemantics {
  public static function parseMirrorMode(raw:String):Result<MirrorMode, String> {
    return switch raw.trim().toLowerCase() {
      case "copy", "mirror": Ok(MirrorCopy);
      case "both": Ok(MirrorBoth);
      case "fuse", "join": Ok(MirrorFuse);
      case other: Err('Unsupported mirror mode "$other" (expected copy, both, or fuse)');
    };
  }

  public static function mirrorModeToken(mode:MirrorMode):String return switch mode {
    case MirrorCopy: "copy";
    case MirrorBoth: "both";
    case MirrorFuse: "fuse";
  };

  public static function mirrorKeepOriginal(mode:String):Result<Bool, String> {
    return switch parseMirrorMode(mode) {
      case Ok(MirrorCopy): Ok(false);
      case Ok(MirrorBoth | MirrorFuse): Ok(true);
      case Err(reason): Err(reason);
    };
  }

  public static function resolveMirrorKeepOriginal(mode:Null<String>,
      explicitKeepOriginal:Null<Bool> = null):Result<Bool, String> {
    if (explicitKeepOriginal != null) return Ok(explicitKeepOriginal);
    if (mode == null) return Ok(false);
    return mirrorKeepOriginal(mode);
  }

  public static function parseAxisAlign(raw:String):Result<AxisAlign, String> {
    return switch raw.trim().toLowerCase() {
      case "min": Ok(AlignMin);
      case "centre", "center": Ok(AlignCentre);
      case "max": Ok(AlignMax);
      case other: Err('unknown block alignment: $other');
    };
  }

  public static function axisAlignToken(align:AxisAlign):String return switch align {
    case AlignMin: "min";
    case AlignCentre: "centre";
    case AlignMax: "max";
  };

  public static function axisAlignStart(size:Float, align:AxisAlign):Float return switch align {
    case AlignMin: 0.0;
    case AlignCentre: -size * 0.5;
    case AlignMax: -size;
  };

  public static function resolveAxisAlignStart(size:Float, raw:String):Result<Float, String> {
    final align = try parseAxisAlign(raw);
    return Ok(axisAlignStart(size, align));
  }

  public static function parsePlanePreset(raw:String):Result<PlanePreset, String> {
    return switch raw.trim().toUpperCase() {
      case "XY": Ok(PlaneXY);
      case "XZ": Ok(PlaneXZ);
      case "YZ": Ok(PlaneYZ);
      case "YX": Ok(PlaneYX);
      case "ZX": Ok(PlaneZX);
      case "ZY": Ok(PlaneZY);
      case other: Err('Unsupported plane "$other" (expected XY, XZ, YZ, YX, ZX, or ZY)');
    };
  }

  public static function planePresetBasis(preset:PlanePreset):PlanePresetBasis return switch preset {
    case PlaneXY: PlanePresetBasis(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0);
    case PlaneXZ: PlanePresetBasis(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);
    case PlaneYZ: PlanePresetBasis(0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);
    case PlaneYX: PlanePresetBasis(0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, -1.0);
    case PlaneZX: PlanePresetBasis(0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0);
    case PlaneZY: PlanePresetBasis(0.0, 0.0, 1.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0);
  };

  public static function resolvePlaneBasis(raw:String):Result<PlanePresetBasis, String> {
    final preset = try parsePlanePreset(raw);
    return Ok(planePresetBasis(preset));
  }

  public static function validatePatternCount(rawCount:Null<Float>, minCount:Int = 2):Result<Int, String> {
    if (rawCount == null || !Math.isFinite(rawCount) || Math.floor(rawCount) != rawCount
      || rawCount < minCount || rawCount > PartFeatureSemantics.MAX_PATTERN_INSTANCES) {
      return Err('pattern count must be an integer in [$minCount, ${PartFeatureSemantics.MAX_PATTERN_INSTANCES}]');
    }
    return Ok(rawCount.toInt());
  }

  public static function validateCircularPatternSpanDeg(spanDeg:Float):Result<Float, String> {
    if (!Math.isFinite(spanDeg) || Math.abs(spanDeg) <= 1e-6 || Math.abs(spanDeg) > 360.0 + 1e-6) {
      return Err("Choose a nonzero span up to 360°");
    }
    if (spanDeg > 360.0) return Ok(360.0);
    if (spanDeg < -360.0) return Ok(-360.0);
    return Ok(spanDeg);
  }

  public static function validateCircularPatternSpanRad(spanRad:Float):Result<Float, String> {
    final deg = try validateCircularPatternSpanDeg(spanRad * (180.0 / Math.PI));
    return Ok(deg * (Math.PI / 180.0));
  }

  public static function validateCircularPatternRadius(radius:Null<Float>):Result<Float, String> {
    if (radius == null || !Math.isFinite(radius) || radius < 0.0) {
      return Err("circular pattern radius must be finite and >= 0");
    }
    return Ok(radius);
  }

  public static function defaultPatternRadial(axisX:Float, _axisY:Float,
      _axisZ:Float):{x:Float, y:Float, z:Float} {
    return Math.abs(axisX) > 0.999 ? {x: 0.0, y: 1.0, z: 0.0} : {x: 1.0, y: 0.0, z: 0.0};
  }

  public static function normalizeImportFormat(raw:Null<String>):Result<String, String> {
    final token = (raw ?? "step").trim().toLowerCase();
    return switch token {
      case "step", "stp": Ok("step");
      case "brep": Ok("brep");
      case "stl": Ok("stl");
      default: Err('unsupported import format "$raw" (expected "step", "stp", "brep", or "stl")');
    };
  }

  public static function isHexSha256(digest:String):Bool {
    final s = digest.trim().toLowerCase();
    final bytes = std.bytes.Bytes.ofString(s);
    if (bytes.length != 64) return false;
    for (i in 0...64) {
      final c = bytes.get(i);
      final isDigit = c >= 48 && c <= 57;
      final isHex = c >= 97 && c <= 102;
      if (!isDigit && !isHex) return false;
    }
    return true;
  }

  public static function resolveImportSpec(input:ImportSpecInput):Result<ResolvedImportSpec, String> {
    final asset = input.asset;
    final sha256 = input.sha256;
    final format = input.format;
    final origin = input.origin;
    final axis = input.axis;
    final xAxis = input.xAxis;
    final scale = input.scale;
    final solid = input.solid;
    final requireFullSha256 = input.requireFullSha256 ?? false;
    final trimmedAsset = asset.trim();
    if (trimmedAsset == "") return Err("import requires a non-empty asset path");
    final trimmedSha = sha256.trim().toLowerCase();
    if (trimmedSha == "") return Err("import requires a non-empty sha256 digest");
    if (requireFullSha256 && !isHexSha256(trimmedSha)) {
      return Err('import requires a 64-char hex sha256 digest (got "$sha256")');
    }
    final normFmt = try normalizeImportFormat(format);
    if (!Math.isFinite(scale) || scale <= 1e-12) {
      return Err('import scale must be finite and positive (got $scale)');
    }
    if (solid < -1) {
      return Err('import solid index must be >= -1 (got $solid)');
    }

    var ox = 0.0;
    var oy = 0.0;
    var oz = 0.0;
    if (origin != null) {
      if (origin.length != 3 || !Math.isFinite(origin[0]) || !Math.isFinite(origin[1])
        || !Math.isFinite(origin[2])) {
        return Err("import origin requires 3 finite components");
      }
      ox = origin[0];
      oy = origin[1];
      oz = origin[2];
    }

    var zx = 0.0;
    var zy = 0.0;
    var zz = 1.0;
    final hasAxis = axis != null;
    if (axis != null) {
      if (axis.length != 3 || !Math.isFinite(axis[0]) || !Math.isFinite(axis[1]) || !Math.isFinite(axis[2])) {
        return Err("import axis requires 3 finite components");
      }
      final len = Math.sqrt(axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2]);
      if (len <= 1e-12) return Err("import axis must not be zero");
      zx = axis[0] / len;
      zy = axis[1] / len;
      zz = axis[2] / len;
    }

    var xx = 1.0;
    var xy = 0.0;
    var xz = 0.0;
    final hasXAxis = xAxis != null;
    if (xAxis != null) {
      if (xAxis.length != 3 || !Math.isFinite(xAxis[0]) || !Math.isFinite(xAxis[1]) || !Math.isFinite(xAxis[2])) {
        return Err("import x_axis requires 3 finite components");
      }
      final len = Math.sqrt(xAxis[0] * xAxis[0] + xAxis[1] * xAxis[1] + xAxis[2] * xAxis[2]);
      if (len <= 1e-12) return Err("import x_axis must not be zero");
      final ux = xAxis[0] / len;
      final uy = xAxis[1] / len;
      final uz = xAxis[2] / len;
      final dot = ux * zx + uy * zy + uz * zz;
      final px = ux - zx * dot;
      final py = uy - zy * dot;
      final pz = uz - zz * dot;
      final pLen = Math.sqrt(px * px + py * py + pz * pz);
      if (pLen <= 1e-6) return Err("import x_axis must not be parallel to axis");
      xx = px / pLen;
      xy = py / pLen;
      xz = pz / pLen;
    } else if (hasAxis) {
      final hx = Math.abs(zz) < 0.9 ? 0.0 : 1.0;
      final hz = Math.abs(zz) < 0.9 ? 1.0 : 0.0;
      final dot = hx * zx + hz * zz;
      final px = hx - zx * dot;
      final py = -zy * dot;
      final pz = hz - zz * dot;
      final pLen = Math.sqrt(px * px + py * py + pz * pz);
      xx = px / pLen;
      xy = py / pLen;
      xz = pz / pLen;
    }

    final yx = zy * xz - zz * xy;
    final yy = zz * xx - zx * xz;
    final yz = zx * xy - zy * xx;
    return Ok({
      asset: trimmedAsset,
      sha256: trimmedSha,
      format: normFmt,
      ox: ox,
      oy: oy,
      oz: oz,
      xx: xx,
      xy: xy,
      xz: xz,
      yx: yx,
      yy: yy,
      yz: yz,
      zx: zx,
      zy: zy,
      zz: zz,
      hasCustomFrame: hasAxis || hasXAxis,
      scale: scale,
      solid: solid
    });
  }
}
