package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.ExtrudeExtent;
import materia.cad.ir.PartFeatureSemantics.ExtrudeOperationMode;
import materia.cad.ir.PartFeatureSemantics.PartBooleanOp;
import materia.cad.ir.PartFeatureSemantics.ResolvedSplitPlane;
import materia.cad.ir.PartFeatureSemantics.SolidOperationMode;
import materia.cad.ir.PartFeatureSemantics.SplitKeepSide;
import materia.cad.ir.PartFeatureSemantics.SplitPlaneInput;
import materia.cad.ir.PartFeatureSemantics.ThroughAllBounds;
import materia.cad.ir.PartFeatureSemantics.ThroughAllMargins;
import materia.cad.ir.PartFeatureSemantics.ThroughAllRay;
import materia.cad.ir.PartFeatureSemantics.ThroughAllSpan;
import std.collections.ReadonlyArray;

/**
 * Boolean, extrude, through-all, combine and split semantics. `PartFeatureSemantics` is the public entry point and
 * documents each function.
 */
internal class PartOperationSemantics {
  public static function parseBooleanOp(raw:String, allowAliases:Bool = false):Result<PartBooleanOp, String> {
    final norm = raw.trim().toLowerCase();
    return switch norm {
      case "fuse": Ok(Fuse);
      case "cut": Ok(Cut);
      case "common": Ok(Common);
      case "union", "add" if (allowAliases): Ok(Fuse);
      case "subtract" if (allowAliases): Ok(Cut);
      case "intersect" if (allowAliases): Ok(Common);
      case other: Err('Unknown boolean operation "$other" (expected fuse, cut, or common)');
    };
  }

  public static function booleanOpToken(op:PartBooleanOp):String return switch op {
    case Fuse: "fuse";
    case Cut: "cut";
    case Common: "common";
  };

  public static function parseSolidOperationMode(raw:String,
      allowAliases:Bool = false):Result<SolidOperationMode, String> {
    final norm = raw.trim().toLowerCase();
    return switch norm {
      case "new": Ok(NewSolid);
      case "none", "body" if (allowAliases): Ok(NewSolid);
      default:
        switch parseBooleanOp(norm, allowAliases) {
          case Ok(op): Ok(Combine(op));
          case Err(_): Err('Unknown operation "$norm" (expected new, fuse, cut, or common)');
        }
    };
  }

  public static function parseExtrudeOperation(raw:String):Result<ExtrudeOperationMode, String> {
    return switch raw.trim().toLowerCase() {
      case "new": Ok(ExtrudeNew);
      case "pad": Ok(ExtrudePad);
      case "pocket": Ok(ExtrudePocket);
      case "cut": Ok(ExtrudeCut);
      case "fuse": Ok(ExtrudeFuse);
      case "common": Ok(ExtrudeCommon);
      case other: Err('Unknown extrusion operation "$other" (expected new, pad, pocket, cut, fuse, or common)');
    };
  }

  public static function resolveExtrudeOperation(rawOperation:String, hasExplicitOperation:Bool,
      rawMode:Null<String>):Result<ExtrudeOperationMode, String> {
    final opParsed = try parseExtrudeOperation(rawOperation);
    if (rawMode == null || rawMode.trim() == "") return Ok(opParsed);
    final modeParsed = try parseExtrudeOperation(rawMode);
    if (hasExplicitOperation && opParsed != modeParsed) {
      return Err('extrude conflicting operation "$rawOperation" and mode "$rawMode"');
    }
    return Ok(modeParsed);
  }

  public static function resolveExtrudeExtent(amountOpt:Null<Float>, distanceOpt:Null<Float>,
      throughAll:Bool):Result<ExtrudeExtent, String> {
    if (amountOpt != null && distanceOpt != null && Math.abs(amountOpt - distanceOpt) > 1e-6) {
      return Err("extrude cannot specify conflicting amount and distance");
    }
    final dist = amountOpt ?? distanceOpt;
    if (throughAll) {
      if (dist != null && (!Math.isFinite(dist) || dist <= 0.0)) {
        return Err("extrude distance/amount must be finite and positive when provided");
      }
      return Ok(ThroughAllExtent);
    }
    if (dist == null || !Math.isFinite(dist) || dist <= 0.0) {
      return Err("extrude requires a finite positive amount/distance when through_all is false");
    }
    return Ok(FixedExtent(dist));
  }

  public static function computeThroughAllSpan(bounds:ThroughAllBounds, ray:ThroughAllRay, symmetric:Bool,
      ?margins:ThroughAllMargins):Result<ThroughAllSpan, String> {
    final backMargin = margins?.backMargin ?? 0.25;
    final exitMargin = margins?.exitMargin ?? 0.5;
    final len = Math.sqrt(ray.dx * ray.dx + ray.dy * ray.dy + ray.dz * ray.dz);
    if (!Math.isFinite(len) || len <= 1e-12) {
      return Err("through_all direction must be finite and nonzero");
    }
    final ux = ray.dx / len;
    final uy = ray.dy / len;
    final uz = ray.dz / len;
    final xs = [bounds.minX, bounds.maxX];
    final ys = [bounds.minY, bounds.maxY];
    final zs = [bounds.minZ, bounds.maxZ];
    var dMin = 0.0;
    var dMax = 0.0;
    var init = false;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final d = (x - ray.ox) * ux + (y - ray.oy) * uy + (z - ray.oz) * uz;
          if (!Math.isFinite(d)) return Err("through_all target bounds are non-finite");
          if (!init) {
            dMin = d;
            dMax = d;
            init = true;
          } else {
            if (d < dMin) dMin = d;
            if (d > dMax) dMax = d;
          }
        }
      }
    }
    final span = Math.max(1.0, dMax - dMin);
    final effBack = Math.max(backMargin, 1e-4 * span);
    final effExit = Math.max(exitMargin, 0.01 * span);
    if (symmetric) {
      final startOffset = Math.min(0.0, dMin) - effExit;
      final endOffset = Math.max(0.0, dMax) + effExit;
      return Ok(ThroughAllSpan(startOffset, endOffset, effExit, effExit));
    }
    if (dMax <= 1e-6) {
      return Err("through_all extrusion direction misses target solid bounds");
    }
    final startOffset = -effBack;
    final endOffset = dMax + effExit;
    if (!(endOffset > startOffset + 1e-6)) {
      return Err("through_all span is degenerate");
    }
    return Ok(ThroughAllSpan(startOffset, endOffset, effBack, effExit));
  }

  public static function parseSplitKeepSide(raw:String):Result<SplitKeepSide, String> {
    return switch raw.trim().toLowerCase() {
      case "positive", "pos", "+": Ok(KeepPositive);
      case "negative", "neg", "-": Ok(KeepNegative);
      case other: Err('Unknown split keep side "$other" (expected positive or negative)');
    };
  }

  public static function resolveCombineTools(target:String,
      rawTools:ReadonlyArray<String>):Result<Array<String>, String> {
    if (target.trim() == "") return Err("combine requires a target body");
    if (rawTools.length == 0) return Err("combine requires at least one tool body");
    final tools:Array<String> = [];
    for (raw in rawTools) {
      final name = raw.trim();
      if (name == "") return Err("combine tool body names must not be empty");
      if (name == target.trim()) return Err('combine cannot use body "$name" as both target and tool');
      if (tools.contains(name)) return Err('combine lists tool body "$name" twice');
      tools.push(name);
    }
    return Ok(tools);
  }

  public static function splitKeepsBoth(raw:String):Bool return raw.trim().toLowerCase() == "both";

  public static function splitKeepSideToken(side:SplitKeepSide):String return switch side {
    case KeepPositive: "positive";
    case KeepNegative: "negative";
  };

  public static function resolveSplitPlane(input:SplitPlaneInput):Result<ResolvedSplitPlane, String> {
    final offset = input.offset;
    final datum = input.datum;
    final hasDatumPlane = datum != null;
    final hasExplicitOrigin = input.hasExplicitOrigin ?? false;
    final hasExplicitNormal = input.hasExplicitNormal ?? false;
    final explicitKeepNegative = input.explicitKeepNegative;
    if (!Math.isFinite(offset)) return Err("split offset must be finite");
    if (hasDatumPlane && (hasExplicitOrigin || hasExplicitNormal)) {
      return Err("split cannot combine plane reference with explicit origin or normal");
    }
    final side = if (explicitKeepNegative != null) {
      explicitKeepNegative ? KeepNegative : KeepPositive;
    } else {
      try parseSplitKeepSide(input.rawKeep);
    };
    final nxRaw = datum != null ? datum.nx : (input.rawNx ?? 0.0);
    final nyRaw = datum != null ? datum.ny : (input.rawNy ?? 0.0);
    final nzRaw = datum != null ? datum.nz : (input.rawNz ?? 1.0);
    if (!Math.isFinite(nxRaw) || !Math.isFinite(nyRaw) || !Math.isFinite(nzRaw)) {
      return Err("split plane normal must be finite");
    }
    final nLen = Math.sqrt(nxRaw * nxRaw + nyRaw * nyRaw + nzRaw * nzRaw);
    if (!Math.isFinite(nLen) || nLen <= 1e-12) {
      return Err("split plane normal must be nonzero");
    }
    final nx = nxRaw / nLen;
    final ny = nyRaw / nLen;
    final nz = nzRaw / nLen;

    final baseOx = if (datum != null) datum.ox else if (hasExplicitOrigin)(input.rawOx ?? 0.0) else 0.0;
    final baseOy = if (datum != null) datum.oy else if (hasExplicitOrigin)(input.rawOy ?? 0.0) else 0.0;
    final baseOz = if (datum != null) datum.oz else if (hasExplicitOrigin)(input.rawOz ?? 0.0) else 0.0;
    if (!Math.isFinite(baseOx) || !Math.isFinite(baseOy) || !Math.isFinite(baseOz)) {
      return Err("split plane origin must be finite");
    }
    final ox = baseOx + nx * offset;
    final oy = baseOy + ny * offset;
    final oz = baseOz + nz * offset;
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) {
      return Err("split plane coordinates overflow finite bounds");
    }
    return Ok(ResolvedSplitPlane(ox, oy, oz, nx, ny, nz, side == KeepNegative));
  }
}
