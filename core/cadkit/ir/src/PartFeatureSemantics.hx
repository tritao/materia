package cadkit.ir;

import std.collections.ReadonlyArray;

/**
 * Canonical face-removal selector resolved from `.part.hxon` `shell.open_faces`.
 * Shared between `cadkit.ir.FeatureGraphLowerer` (Manifold / FeatureGraph IR),
 * `cadkit.ir.FeatureGraphProgram`, and `cadkit.parametric.DocumentHxonCompiler` (OCCT `ShellFeature`)
 * so all backends interpret shell selectors identically.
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

/** Resolved shell thickness magnitude, signed OCCT thickness, and outward direction. */
struct ResolvedShellThickness {
  public final thickness:Float;
  public final signedThickness:Float;
  public final outward:Bool;
}

/** Canonical CSG boolean operation kind shared across `.part.hxon` and FeatureGraph ops. */
enum PartBooleanOp {
  Fuse;
  Cut;
  Common;
}

/** Canonical solid-output operation mode for features that create a new solid or combine with a target. */
enum SolidOperationMode {
  NewSolid;
  Combine(op:PartBooleanOp);
}

/** Canonical `.part.hxon` `extrude.operation` / `extrude.mode`. */
enum ExtrudeOperationMode {
  ExtrudeNew;
  ExtrudePad;
  ExtrudePocket;
  ExtrudeCut;
  ExtrudeFuse;
  ExtrudeCommon;
}

/** Resolved extrusion end-condition extent (`amount`/`distance` vs `through_all`). */
enum ExtrudeExtent {
  FixedExtent(distance:Float);
  ThroughAllExtent;
}

/** Conservative start/end offsets along an extrusion or hole axis to pierce a target AABB cleanly. */
struct ThroughAllSpan {
  public final startOffset:Float;
  public final endOffset:Float;
  public final backMargin:Float;
  public final exitMargin:Float;
}

/** Canonical half-space side retained by `split` (`(P - origin) · normal >= 0` vs `<= 0`). */
enum SplitKeepSide {
  KeepPositive;
  KeepNegative;
}

/** Complete validated split/trim datum plane and kept half-space specification. */
struct ResolvedSplitPlane {
  public final ox:Float;
  public final oy:Float;
  public final oz:Float;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
  public final keepNegative:Bool;
}

/** Complete validated bolt-circle hole pattern specification. */
struct ResolvedBoltCircle {
  public final radius:Float;
  public final count:Int;
  public final startAngleDeg:Float;
  public final spanAngleDeg:Float;
}

/** Resolved helical coil dimensions with consistent `(turns, pitch, height)` and positive radii. */
struct ResolvedHelixDims {
  public final radius:Float;
  public final endRadius:Float;
  public final turns:Float;
  public final pitch:Float;
  public final height:Float;
}

/** Resolved helical cross-section source (referenced sketch/profile or circular wire radius). */
enum HelixCrossSection {
  ProfileSection;
  WireSection(radius:Float);
}

/** Raw inputs for resolving a `.part.hxon` `helix` feature specification. */
typedef HelixSpecInput = {
  radius:Null<Float>,
  ?endRadius:Float,
  ?pitch:Float,
  ?height:Float,
  ?turns:Float,
  hasProfile:Bool,
  ?wireRadius:Float,
  ?wireDiameter:Float,
  startAngleDeg:Float,
  ?explicitLeftHanded:Bool,
  ?handedness:String,
  ?segmentsPerTurn:Float,
  operation:String,
  hasTarget:Bool,
  ?allowOpAliases:Bool
}

/** Raw recess inputs for resolving plain, counterbore, or countersink hole geometry. */
typedef HoleRecessInput = {
  ?style:String,
  ?recessDiameter:Float,
  ?recessDepth:Float,
  ?includedAngleDeg:Float,
  ?cboreRadius:Float,
  ?cboreDiameter:Float,
  ?cboreDepth:Float,
  ?csinkRadius:Float,
  ?csinkDiameter:Float,
  ?csinkAngleDeg:Float
}

/** Raw inputs for resolving an ISO metric external, internal, or cosmetic thread specification. */
typedef ThreadSpecInput = {
  ?majorDiameter:Float,
  ?diameter:Float,
  ?nominalDiameter:Float,
  ?minorDiameter:Float,
  ?pitch:Float,
  ?length:Float,
  internal:Bool,
  ?explicitLeftHanded:Bool,
  ?handedness:String,
  cosmetic:Bool,
  startAngleDeg:Float,
  ?segmentsPerTurn:Float,
  ?starts:Float,
  ?leadInChamfer:Float
}

/** Raw inputs for resolving an external geometry `import` feature specification. */
typedef ImportSpecInput = {
  asset:String,
  sha256:String,
  ?format:String,
  ?origin:Array<Float>,
  ?axis:Array<Float>,
  ?xAxis:Array<Float>,
  scale:Float,
  solid:Int,
  ?requireFullSha256:Bool
}

/** Raw inputs for resolving a 2D stadium/obround `slot` primitive. */
typedef Slot2DInput = {
  ?cx:Float,
  ?cy:Float,
  ?width:Float,
  ?height:Float,
  ?length:Float,
  ?radius:Float,
  ?x1:Float,
  ?y1:Float,
  ?x2:Float,
  ?y2:Float,
  ?centerToCenter:Bool,
  ?angleDeg:Float
}

/** Raw inputs for resolving a regular N-gon `polygon` primitive. */
typedef Polygon2DInput = {
  ?cx:Float,
  ?cy:Float,
  ?sides:Float,
  ?radius:Float,
  ?acrossFlats:Float,
  ?inscribed:Bool,
  ?circumscribed:Bool,
  ?angleDeg:Float
}

/** Raw inputs for resolving a 2D `ellipse` primitive. */
typedef Ellipse2DInput = {
  ?cx:Float,
  ?cy:Float,
  ?rx:Float,
  ?ry:Float,
  ?majorRadius:Float,
  ?minorRadius:Float,
  ?width:Float,
  ?height:Float,
  ?angleDeg:Float
}

/** Raw inputs for resolving a `block "sketch"` / `block "cutout"` 2D primitive. */
typedef SketchPrimitiveInput = {
  profile:String,
  ?cx:Float,
  ?cy:Float,
  ?width:Float,
  ?height:Float,
  ?length:Float,
  ?radius:Float,
  ?diameter:Float,
  ?x1:Float,
  ?y1:Float,
  ?x2:Float,
  ?y2:Float,
  ?centerToCenter:Bool,
  ?sides:Float,
  ?acrossFlats:Float,
  ?inscribed:Bool,
  ?circumscribed:Bool,
  ?rx:Float,
  ?ry:Float,
  ?majorRadius:Float,
  ?minorRadius:Float,
  ?angleDeg:Float
}

/** Complete validated helix feature specification shared by OCCT and FeatureGraph lowering. */
struct ResolvedHelixSpec {
  public final dims:ResolvedHelixDims;
  public final section:HelixCrossSection;
  public final startAngleDeg:Float;
  public final leftHanded:Bool;
  public final segmentsPerTurn:Int;
  public final operation:SolidOperationMode;
}

/** Canonical thickening/extrusion side for structural `rib` features. */
enum RibSide {
  Midplane;
  Positive;
  Negative;
}

/** Resolved hole recess kind (plain cylindrical bore, stepped counterbore, or conical countersink). */
enum HoleRecess {
  HolePlain;
  HoleCounterbore(radius:Float, depth:Float);
  HoleCountersink(radius:Float, angleDeg:Float, sinkDepth:Float);
}

/** Complete validated parametric 3D or cosmetic thread specification shared across OCCT and FeatureGraph IR. */
struct ResolvedThreadSpec {
  public final majorDiameter:Float;
  public final minorDiameter:Float;
  public final pitch:Float;
  public final length:Float;
  public final turns:Float;
  public final internal:Bool;
  public final leftHanded:Bool;
  public final cosmetic:Bool;
  public final startAngleDeg:Float;
  public final segmentsPerTurn:Int;
  public final starts:Int;
  public final leadInChamfer:Float;
}

/** Complete validated rib feature specification shared by OCCT and FeatureGraph lowering. */
struct ResolvedRibSpec {
  public final openWeb:Bool;
  public final thickness:Float;
  public final signedDepth:Float;
  public final draftDeg:Float;
  public final side:RibSide;
}

/** Canonical selective edge selector token for `fillet` and `chamfer`. */
enum EdgeSelectorKind {
  SelectAll;
  SelectTop;
  SelectBottom;
  SelectVertical;
  SelectEnds;
}

/** Canonical `.part.hxon` `edge_position` predicate. */
enum EdgePosition {
  PosAll;
  PosMin;
  PosMax;
  PosEnds;
}

/** Canonical `.part.hxon` `mirror.mode`. */
enum MirrorMode {
  MirrorCopy;
  MirrorBoth;
  MirrorFuse;
}

/** Canonical per-axis alignment token for `block` primitives. */
enum AxisAlign {
  AlignMin;
  AlignCentre;
  AlignMax;
}

/** Canonical workplane preset identifier. */
enum PlanePreset {
  PlaneXY;
  PlaneXZ;
  PlaneYZ;
  PlaneYX;
  PlaneZX;
  PlaneZY;
}

/** Right-handed orthonormal basis (`x`, `y`, `normal`) for a workplane preset. */
struct PlanePresetBasis {
  public final xx:Float;
  public final xy:Float;
  public final xz:Float;
  public final yx:Float;
  public final yy:Float;
  public final yz:Float;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
}

/**
 * Single-source `.part.hxon` feature semantics shared across Layer-0 `FeatureGraphLowerer` /
 * `FeatureGraphProgram` and Layer-3 `DocumentHxonCompiler` to prevent OCCT ↔ Manifold behavioral drift.
 */
class PartFeatureSemantics {
  public static inline final DEFAULT_HELIX_SEGMENTS_PER_TURN = 24;
  public static inline final MIN_HELIX_SEGMENTS_PER_TURN = 8;
  public static inline final MAX_HELIX_SEGMENTS_PER_TURN = 128;
  public static inline final DEFAULT_COUNTERSINK_ANGLE_DEG = 90.0;
  /** Standard ISO 68-1 / 724 metric 60° minor-diameter reduction factor (`5 * sqrt(3) / 8`). */
  public static inline final ISO_METRIC_MINOR_DIAMETER_FACTOR = 1.0825317547305482;
  public static inline final MAX_DRAFT_ANGLE_DEG = 85.0;
  public static inline final MAX_PATTERN_INSTANCES = 256;

  // ── Boolean & Operation Modes ──────────────────────────────────────────────────────────────

  /** Parse a boolean operation token (`fuse`, `cut`, `common`; plus `union`/`add`/`subtract`/`intersect` when `allowAliases`). */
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

  /** Canonical lowercase token for a `PartBooleanOp`. */
  public static function booleanOpToken(op:PartBooleanOp):String return switch op {
    case Fuse: "fuse";
    case Cut: "cut";
    case Common: "common";
  };

  /** Parse a solid operation mode (`new`, `fuse`, `cut`, `common`; plus aliases when `allowAliases`). */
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

  /** Parse a `.part.hxon` `extrude.operation` or `extrude.mode` token. */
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

  /** Resolve `extrude` operation from optional `operation` and `mode` fields, rejecting contradictions. */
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

  /**
   * Resolve and validate `extrude` end condition from optional `amount`, optional `distance`, and
   * `through_all` boolean.
   */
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

  /**
   * Compute exact conservative start/end offsets along unit `extrudeDir` from `planeOrigin` to
   * cleanly pierce a target solid's AABB `[minX..maxX] x [minY..maxY] x [minZ..maxZ]`.
   *
   * Adds a small back-off before the entry face (`backMargin`) and clearance past the far face
   * (`exitMargin`) so coplanar boolean faces never cause kernel degeneracy.
   */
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

  /**
   * Resolve hole `through_all` boolean + legacy `mode` (`"blind"` / `"through-all"`) + `depth`,
   * preserving full backwards compatibility while rejecting contradictory combinations.
   */
  public static function resolveHoleThroughAll(rawMode:String, hasExplicitMode:Bool, throughAll:Bool,
      hasExplicitThroughAll:Bool, hasExplicitDepth:Bool,
      depthOpt:Null<Float>):Result<{
        throughAll:Bool,
        depth:Float
      }, String> {
    final normMode = rawMode.trim().toLowerCase();
    if (normMode != "blind" && normMode != "through-all") {
      return Err('Unknown hole mode "$normMode" (expected blind or through-all)');
    }
    final isThrough = if (hasExplicitThroughAll) {
      if (throughAll) {
        if (hasExplicitMode && normMode == "blind") {
          return Err('hole cannot specify both through_all = true and mode = "blind"');
        }
        true;
      } else {
        if (hasExplicitMode && normMode == "through-all") {
          return Err('hole cannot specify both through_all = false and mode = "through-all"');
        }
        false;
      }
    } else {
      normMode == "through-all";
    };
    if (isThrough) {
      return Ok({throughAll: true, depth: depthOpt ?? 1.0});
    }
    if (!hasExplicitDepth && hasExplicitThroughAll) {
      return Err("hole with through_all = false requires an explicit positive depth");
    }
    if (depthOpt == null || !Math.isFinite(depthOpt) || depthOpt <= 0.0) {
      return Err("blind hole requires a finite positive depth");
    }
    return Ok({throughAll: false, depth: depthOpt});
  }

  // ── Split / Trim Semantics ─────────────────────────────────────────────────────────────────

  /** Parse a `split.keep` half-space token (`positive` or `negative`). */
  public static function parseSplitKeepSide(raw:String):Result<SplitKeepSide, String> {
    return switch raw.trim().toLowerCase() {
      case "positive", "pos", "+": Ok(KeepPositive);
      case "negative", "neg", "-": Ok(KeepNegative);
      case other: Err('Unknown split keep side "$other" (expected positive or negative)');
    };
  }

  /** The trimmed tool bodies of a combine: at least one, each distinct and none the target itself. */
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

  /** Whether a split's `keep` token asks for both halves, each as its own body. */
  public static function splitKeepsBoth(raw:String):Bool return raw.trim().toLowerCase() == "both";

  /** Canonical lowercase token for a `SplitKeepSide`. */
  public static function splitKeepSideToken(side:SplitKeepSide):String return switch side {
    case KeepPositive: "positive";
    case KeepNegative: "negative";
  };

  /**
   * Resolve and validate a `split` datum plane from either a referenced datum plane `(dpOrigin, dpNormal)`
   * or explicit `(origin, normal)` plus scalar `offset` along the unit normal and `keep` side.
   */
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

  // ── Bolt-Circle Hole Pattern Semantics ─────────────────────────────────────────────────────

  /**
   * Resolve and validate optional bolt-circle pattern fields on a `hole` feature.
   * Returns `Ok(null)` when neither `bolt_circle_diameter` nor `bolt_circle_radius` is authored.
   */
  public static function resolveBoltCircle(bcdOpt:Null<Float>, bcrOpt:Null<Float>, countOpt:Null<Float>,
      startAngleDeg:Float, spanAngleDeg:Float):Result<Null<ResolvedBoltCircle>, String> {
    if (bcdOpt == null && bcrOpt == null) {
      if (countOpt != null) {
        return Err("hole count requires bolt_circle_diameter or bolt_circle_radius");
      }
      return Ok(null);
    }
    if (bcdOpt != null && bcrOpt != null) {
      return Err("hole cannot specify both bolt_circle_diameter and bolt_circle_radius");
    }
    final radius = bcrOpt ?? ((bcdOpt ?? 0.0) * 0.5);
    if (!Math.isFinite(radius) || radius <= 1e-6) {
      return Err("hole bolt-circle radius must be finite and positive");
    }
    final count = try validatePatternCount(countOpt, 1);
    if (!Math.isFinite(startAngleDeg)) {
      return Err("hole start_angle must be finite");
    }
    if (!Math.isFinite(spanAngleDeg) || spanAngleDeg <= 1e-6 || spanAngleDeg > 360.0 + 1e-6) {
      return Err("hole span_angle must be finite and in (0, 360] degrees");
    }
    final clampedSpan = spanAngleDeg > 360.0 ? 360.0 : spanAngleDeg;
    return Ok(ResolvedBoltCircle(radius, count, startAngleDeg, clampedSpan));
  }

  /**
   * Generate deterministic 2D hole center positions `(x, y)` in the hole workplane around
   * `(centerX, centerY)` matching `circularPattern` angular stepping identically:
   * - Full 360° uses `step = 360 / count`.
   * - Partial `< 360°` uses `step = spanAngleDeg / (count - 1)` when `count > 1`.
   */
  public static function boltCircleHoleCenters(centerX:Float, centerY:Float,
      bc:ResolvedBoltCircle):Array<{
        x:Float,
        y:Float
      }> {
    final fullCircle = Math.abs(bc.spanAngleDeg - 360.0) <= 1e-9 || bc.spanAngleDeg >= 360.0;
    final stepDeg = if (bc.count <= 1) 0.0 else if (fullCircle) 360.0 / bc.count else bc.spanAngleDeg / (bc.count - 1);
    final out:Array<{x:Float, y:Float}> = [];
    for (k in 0...bc.count) {
      final rad = (bc.startAngleDeg + stepDeg * k) * (Math.PI / 180.0);
      out.push({
        x: centerX + bc.radius * Math.cos(rad),
        y: centerY + bc.radius * Math.sin(rad)
      });
    }
    return out;
  }

  // ── Helix Semantics ────────────────────────────────────────────────────────────────────────

  /**
   * Resolve helical coil radii and 2-of-3 / 3-of-3 `(turns, pitch, height)` dimensions with
   * strict positivity and `height ≈ turns * pitch` consistency checking.
   */
  public static function resolveHelixDims(radius:Null<Float>, endRadius:Null<Float>, pitch:Null<Float>,
      height:Null<Float>, turns:Null<Float>):Result<ResolvedHelixDims, String> {
    if (radius == null || !Math.isFinite(radius) || radius <= 1e-6) {
      return Err("helix radius must be finite and positive");
    }
    final effEndRadius = endRadius ?? radius;
    if (!Math.isFinite(effEndRadius) || effEndRadius <= 1e-6) {
      return Err("helix end_radius must be finite and positive");
    }

    var resolvedTurns = 0.0;
    var resolvedPitch = 0.0;
    var resolvedHeight = 0.0;
    if (turns != null && pitch != null && height != null) {
      resolvedTurns = turns;
      resolvedPitch = pitch;
      resolvedHeight = height;
      if (!Math.isFinite(resolvedTurns) || !Math.isFinite(resolvedPitch) || !Math.isFinite(resolvedHeight)
        || resolvedTurns <= 1e-6 || resolvedPitch <= 1e-6 || resolvedHeight <= 1e-6) {
        return Err("helix requires strictly positive finite turns, pitch, and height");
      }
      if (Math.abs(resolvedTurns * resolvedPitch - resolvedHeight) > 1e-4 * Math.max(1.0, resolvedHeight)) {
        return Err('helix inconsistent turns ($resolvedTurns) * pitch ($resolvedPitch) != height ($resolvedHeight)');
      }
    } else if (turns != null && pitch != null) {
      resolvedTurns = turns;
      resolvedPitch = pitch;
      resolvedHeight = resolvedTurns * resolvedPitch;
    } else if (height != null && turns != null) {
      resolvedHeight = height;
      resolvedTurns = turns;
      resolvedPitch = resolvedTurns > 1e-12 ? resolvedHeight / resolvedTurns : 0.0;
    } else if (height != null && pitch != null) {
      resolvedHeight = height;
      resolvedPitch = pitch;
      resolvedTurns = resolvedPitch > 1e-12 ? resolvedHeight / resolvedPitch : 0.0;
    } else {
      return Err("helix requires at least two of pitch, height, and turns");
    }

    if (!Math.isFinite(resolvedTurns) || !Math.isFinite(resolvedPitch) || !Math.isFinite(resolvedHeight)
      || resolvedTurns <= 1e-6 || resolvedPitch <= 1e-6 || resolvedHeight <= 1e-6) {
      return Err("helix requires strictly positive finite turns, pitch, and height");
    }
    return Ok(ResolvedHelixDims(radius, effEndRadius, resolvedTurns, resolvedPitch, resolvedHeight));
  }

  /** Validate mutual exclusion and positivity of helix `profile`, `wire_radius`, and `wire_diameter`. */
  public static function resolveHelixCrossSection(hasProfile:Bool, wireRadius:Null<Float>,
      wireDiameter:Null<Float>):Result<HelixCrossSection, String> {
    if (hasProfile) {
      if (wireRadius != null || wireDiameter != null) {
        return Err("helix cannot specify both profile and wire_radius/wire_diameter");
      }
      return Ok(ProfileSection);
    }
    if (wireRadius != null && wireDiameter != null) {
      return Err("helix cannot specify both wire_radius and wire_diameter");
    }
    if (wireRadius != null) {
      if (!Math.isFinite(wireRadius) || wireRadius <= 1e-6) {
        return Err("helix wire_radius must be finite and positive");
      }
      return Ok(WireSection(wireRadius));
    }
    if (wireDiameter != null) {
      final r = wireDiameter * 0.5;
      if (!Math.isFinite(r) || r <= 1e-6) {
        return Err("helix wire_diameter must be finite and positive");
      }
      return Ok(WireSection(r));
    }
    return Err("helix requires profile, wire_radius, or wire_diameter");
  }

  /** Validate and clamp `segments_per_turn` into `[8, 128]` (default `24`). */
  public static function resolveHelixSegmentsPerTurn(raw:Null<Float>):Result<Int, String> {
    if (raw == null) return Ok(DEFAULT_HELIX_SEGMENTS_PER_TURN);
    if (!Math.isFinite(raw) || raw <= 0.0) {
      return Err("helix segments_per_turn must be finite and positive");
    }
    var segs = Math.round(raw);
    if (segs < MIN_HELIX_SEGMENTS_PER_TURN) segs = MIN_HELIX_SEGMENTS_PER_TURN;
    if (segs > MAX_HELIX_SEGMENTS_PER_TURN) segs = MAX_HELIX_SEGMENTS_PER_TURN;
    return Ok(segs);
  }

  /** Resolve helix handedness from explicit `left_handed` bool or `handedness` string (`right`/`left`). */
  public static function resolveHelixLeftHanded(explicitLeftHanded:Null<Bool>,
      handedness:Null<String>):Result<Bool, String> {
    if (explicitLeftHanded != null) return Ok(explicitLeftHanded);
    if (handedness == null) return Ok(false);
    return switch handedness.trim().toLowerCase() {
      case "right", "rh", "right-handed", "right_handed": Ok(false);
      case "left", "lh", "left-handed", "left_handed": Ok(true);
      case other: Err('Unknown helix handedness "$other" (expected right or left)');
    };
  }

  /** Validate helix `operation` and `target` pairing (`new` forbids target; boolean ops require target). */
  public static function resolveHelixOperation(rawOperation:String, hasTarget:Bool,
      allowAliases:Bool = false):Result<SolidOperationMode, String> {
    final op = try parseSolidOperationMode(rawOperation, allowAliases);
    return switch op {
      case NewSolid:
        hasTarget ? Err('helix target requires operation "fuse", "cut", or "common"') : Ok(NewSolid);
      case Combine(boolOp):
        hasTarget ? Ok(Combine(boolOp)) : Err('helix operation "${booleanOpToken(boolOp)}" requires target');
    };
  }

  /** Resolve and validate a complete `.part.hxon` `helix` feature specification. */
  public static function resolveHelixSpec(input:HelixSpecInput):Result<ResolvedHelixSpec, String> {
    final dims = try resolveHelixDims(input.radius, input.endRadius, input.pitch, input.height, input.turns);
    final section = try resolveHelixCrossSection(input.hasProfile, input.wireRadius, input.wireDiameter);
    if (!Math.isFinite(input.startAngleDeg)) return Err("helix start_angle must be finite");
    final leftHanded = try resolveHelixLeftHanded(input.explicitLeftHanded, input.handedness);
    final segs = try resolveHelixSegmentsPerTurn(input.segmentsPerTurn);
    final op = try resolveHelixOperation(input.operation, input.hasTarget, input.allowOpAliases ?? false);
    return Ok(ResolvedHelixSpec(dims, section, input.startAngleDeg, leftHanded, segs, op));
  }

  // ── Rib Semantics ──────────────────────────────────────────────────────────────────────────

  /** Parse a `rib.side` token (`midplane`, `positive`/`left`, `negative`/`right`, plus aliases). */
  public static function parseRibSide(raw:Null<String>):Result<RibSide, String> {
    if (raw == null || raw.trim() == "") return Ok(Midplane);
    return switch raw.trim().toLowerCase() {
      case "midplane", "both", "symmetric", "center", "centre": Ok(Midplane);
      case "positive", "left", "+z", "plus": Ok(Positive);
      case "negative", "right", "-z", "minus": Ok(Negative);
      case other: Err('Unknown rib side "$other" (expected midplane, positive/left, or negative/right)');
    };
  }

  /** Flip one-sided rib direction (`Positive` <-> `Negative`); `Midplane` is invariant. */
  public static function flipRibSide(side:RibSide):RibSide return switch side {
    case Midplane: Midplane;
    case Positive: Negative;
    case Negative: Positive;
  };

  /** Canonical lowercase token for a `RibSide`. */
  public static function ribSideToken(side:RibSide):String return switch side {
    case Midplane: "midplane";
    case Positive: "positive";
    case Negative: "negative";
  };

  /** Validate mutual exclusion and presence of `.part.hxon` rib section references (`path`, `profile`, `source`). */
  public static function validateRibSectionRefs(hasPath:Bool, hasProfile:Bool,
      hasSource:Bool):Result<Bool, String> {
    if (hasPath && hasProfile) return Err("rib cannot specify both path and profile");
    if (!hasPath && !hasProfile && !hasSource) return Err("rib requires path, profile, or source");
    return Ok(true);
  }

  /**
   * Resolve and validate a `rib` specification (open-path web or closed planar gusset).
   *
   * - Open-path webs require positive `depth` (or nonzero when `allowSignedDepth`), negated when `reversed`.
   * - Closed planar gussets set `signedDepth = 0` and flip one-sided `side` when `reversed`.
   */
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

  // ── Shell Semantics ────────────────────────────────────────────────────────────────────────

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

  /** Validate shell thickness and resolve positive magnitude, signed OCCT thickness, and outward flag. */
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

  /** Parse a single `shell.open_faces` selector token into a `ShellFaceDirection`. */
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

  /** Validate whether a single `shell.open_faces` token is a recognized selector. */
  public static function isValidShellFaceToken(raw:String):Bool return parseShellFaceToken(raw, false).isOk();

  /**
   * Resolve a `.part.hxon` `shell.open_faces` token list to a canonical `ShellFaceDirection`.
   */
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

  // ── Mirror Semantics ───────────────────────────────────────────────────────────────────────

  /** Parse a `mirror.mode` token (`copy`/`mirror`, `both`, `fuse`/`join`). */
  public static function parseMirrorMode(raw:String):Result<MirrorMode, String> {
    return switch raw.trim().toLowerCase() {
      case "copy", "mirror": Ok(MirrorCopy);
      case "both": Ok(MirrorBoth);
      case "fuse", "join": Ok(MirrorFuse);
      case other: Err('Unsupported mirror mode "$other" (expected copy, both, or fuse)');
    };
  }

  /** Canonical lowercase token for a `MirrorMode`. */
  public static function mirrorModeToken(mode:MirrorMode):String return switch mode {
    case MirrorCopy: "copy";
    case MirrorBoth: "both";
    case MirrorFuse: "fuse";
  };

  /** Resolve `.part.hxon` `mirror.mode` (`"copy"`/`"mirror"` -> false, `"both"` / `"fuse"` -> true). */
  public static function mirrorKeepOriginal(mode:String):Result<Bool, String> {
    return switch parseMirrorMode(mode) {
      case Ok(MirrorCopy): Ok(false);
      case Ok(MirrorBoth | MirrorFuse): Ok(true);
      case Err(reason): Err(reason);
    };
  }

  /** Resolve mirror `keepOriginal` flag from optional explicit boolean override or `mode` token. */
  public static function resolveMirrorKeepOriginal(mode:Null<String>,
      explicitKeepOriginal:Null<Bool> = null):Result<Bool, String> {
    if (explicitKeepOriginal != null) return Ok(explicitKeepOriginal);
    if (mode == null) return Ok(false);
    return mirrorKeepOriginal(mode);
  }

  // ── Draft Semantics ────────────────────────────────────────────────────────────────────────

  /** True when a draft angle in degrees is finite and within the safe geometric range (< 85°). */
  public static function isValidDraftAngleDeg(angleDeg:Float):Bool
    return Math.isFinite(angleDeg) && Math.abs(angleDeg) < MAX_DRAFT_ANGLE_DEG;

  /** Validate a draft angle in degrees (finite, `< 85°`, and optionally nonzero). */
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

  /** Validate a draft angle in radians (finite, `< 85°`, and optionally nonzero). */
  public static function validateDraftAngleRad(angleRad:Float,
      requireNonZero:Bool = true):Result<Float, String> {
    final deg = angleRad * (180.0 / Math.PI);
    try validateDraftAngleDeg(deg, requireNonZero);
    return Ok(angleRad);
  }

  // ── Fillet & Chamfer Edge Selector Semantics ───────────────────────────────────────────────

  /** Validate a positive finite fillet radius or chamfer distance. */
  public static function validateFinishAmount(kind:String, amount:Null<Float>):Result<Float, String> {
    if (amount == null || !Math.isFinite(amount) || !(amount > 0.0)) {
      return Err('$kind requires a finite positive ${kind == "fillet" ? "radius" : "distance"}');
    }
    return Ok(amount);
  }

  /** Parse a `.part.hxon` `edge_position` predicate (`all`, `min`, `max`, `ends`). */
  public static function parseEdgePosition(position:String):Result<EdgePosition, String> {
    return switch position.trim().toLowerCase() {
      case "all": Ok(PosAll);
      case "min": Ok(PosMin);
      case "max": Ok(PosMax);
      case "ends": Ok(PosEnds);
      case other: Err('Unsupported edge_position "$other"');
    };
  }

  /** Map `.part.hxon` `edge_position` (`all`, `max`, `min`, `ends`) to FeatureGraph edge selector tokens. */
  public static function edgePositionSelectors(position:String):Result<Array<String>, String> {
    return switch parseEdgePosition(position) {
      case Ok(PosAll): Ok(["all"]);
      case Ok(PosMax): Ok(["top"]);
      case Ok(PosMin): Ok(["bottom"]);
      case Ok(PosEnds): Ok(["top", "bottom"]);
      case Err(reason): Err(reason);
    };
  }

  /** Parse a single selective fillet/chamfer edge selector token. */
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

  /** Canonical lowercase token for an `EdgeSelectorKind`. */
  public static function edgeSelectorToken(kind:EdgeSelectorKind):String return switch kind {
    case SelectAll: "all";
    case SelectTop: "top";
    case SelectBottom: "bottom";
    case SelectVertical: "vertical";
    case SelectEnds: "ends";
  };

  /** Validate a single FeatureGraph fillet/chamfer edge selector token. */
  public static function isValidEdgeSelectorToken(raw:String):Bool return parseEdgeSelectorToken(raw, false).isOk();

  /** Validate and normalize a list of fillet/chamfer edge selector tokens. */
  public static function normalizeEdgeSelectorTokens(tokens:Array<String>,
      allowEmpty:Bool = false):Result<Array<EdgeSelectorKind>, String> {
    final out:Array<EdgeSelectorKind> = [];
    for (tok in tokens) {
      out.push(try parseEdgeSelectorToken(tok, allowEmpty));
    }
    return Ok(out);
  }

  // ── Block Alignment, Plane Presets & Pattern Validation ────────────────────────────────────

  /** Parse a block axis alignment token (`min`, `centre`/`center`, `max`). */
  public static function parseAxisAlign(raw:String):Result<AxisAlign, String> {
    return switch raw.trim().toLowerCase() {
      case "min": Ok(AlignMin);
      case "centre", "center": Ok(AlignCentre);
      case "max": Ok(AlignMax);
      case other: Err('unknown block alignment: $other');
    };
  }

  /** Canonical token for an `AxisAlign` (`"min"`, `"centre"`, `"max"`). */
  public static function axisAlignToken(align:AxisAlign):String return switch align {
    case AlignMin: "min";
    case AlignCentre: "centre";
    case AlignMax: "max";
  };

  /** Starting coordinate offset for a block axis of `size` with alignment `align`. */
  public static function axisAlignStart(size:Float, align:AxisAlign):Float return switch align {
    case AlignMin: 0.0;
    case AlignCentre: -size * 0.5;
    case AlignMax: -size;
  };

  /** Parse an alignment token and compute the starting offset for a block axis of `size`. */
  public static function resolveAxisAlignStart(size:Float, raw:String):Result<Float, String> {
    final align = try parseAxisAlign(raw);
    return Ok(axisAlignStart(size, align));
  }

  /** Parse a standard workplane preset (`XY`, `XZ`, `YZ`, `YX`, `ZX`, `ZY`). */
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

  /** Return the right-handed orthonormal `(x, y, normal)` basis for a `PlanePreset`. */
  public static function planePresetBasis(preset:PlanePreset):PlanePresetBasis return switch preset {
    case PlaneXY: PlanePresetBasis(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0);
    case PlaneXZ: PlanePresetBasis(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);
    case PlaneYZ: PlanePresetBasis(0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);
    case PlaneYX: PlanePresetBasis(0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, -1.0);
    case PlaneZX: PlanePresetBasis(0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0);
    case PlaneZY: PlanePresetBasis(0.0, 0.0, 1.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0);
  };

  /** Parse a plane preset token directly into its right-handed orthonormal basis. */
  public static function resolvePlaneBasis(raw:String):Result<PlanePresetBasis, String> {
    final preset = try parsePlanePreset(raw);
    return Ok(planePresetBasis(preset));
  }

  /** Validate a pattern instance count (`[minCount, MAX_PATTERN_INSTANCES]`). */
  public static function validatePatternCount(rawCount:Null<Float>, minCount:Int = 2):Result<Int, String> {
    if (rawCount == null || !Math.isFinite(rawCount) || Math.floor(rawCount) != rawCount
      || rawCount < minCount || rawCount > MAX_PATTERN_INSTANCES) {
      return Err('pattern count must be an integer in [$minCount, $MAX_PATTERN_INSTANCES]');
    }
    return Ok(rawCount.toInt());
  }

  /** Validate a circular pattern span angle in degrees (nonzero, `|span| <= 360°`, clamping minor epsilon overshoot). */
  public static function validateCircularPatternSpanDeg(spanDeg:Float):Result<Float, String> {
    if (!Math.isFinite(spanDeg) || Math.abs(spanDeg) <= 1e-6 || Math.abs(spanDeg) > 360.0 + 1e-6) {
      return Err("Choose a nonzero span up to 360°");
    }
    if (spanDeg > 360.0) return Ok(360.0);
    if (spanDeg < -360.0) return Ok(-360.0);
    return Ok(spanDeg);
  }

  /** Validate a circular pattern span angle in radians (nonzero, `|span| <= 2π`). */
  public static function validateCircularPatternSpanRad(spanRad:Float):Result<Float, String> {
    final deg = try validateCircularPatternSpanDeg(spanRad * (180.0 / Math.PI));
    return Ok(deg * (Math.PI / 180.0));
  }

  /** Validate a circular pattern orbital radius (`>= 0`, finite). */
  public static function validateCircularPatternRadius(radius:Null<Float>):Result<Float, String> {
    if (radius == null || !Math.isFinite(radius) || radius < 0.0) {
      return Err("circular pattern radius must be finite and >= 0");
    }
    return Ok(radius);
  }

  /** Deterministic fallback radial reference direction perpendicular to a unit pattern axis. */
  public static function defaultPatternRadial(axisX:Float, _axisY:Float,
      _axisZ:Float):{x:Float, y:Float, z:Float} {
    return Math.abs(axisX) > 0.999 ? {x: 0.0, y: 1.0, z: 0.0} : {x: 1.0, y: 0.0, z: 0.0};
  }

  // ── Counterbore / Countersink Hole Semantics ───────────────────────────────────────────────

  /**
   * Resolve and validate hole recess parameters from either canonical `.part.hxon` `style` +
   * `recess_*`/`included_angle` fields or explicit `counterbore_*`/`countersink_*` fields.
   *
   * Enforces mutual exclusion of counterbore and countersink, strict `recessRadius > boreRadius`,
   * `0 < cboreDepth < availableDepth`, and `0 < csinkAngle < 180°` with `sinkDepth < availableDepth`.
   */
  public static function resolveHoleRecess(boreRadius:Float, availableDepth:Float,
      input:HoleRecessInput):Result<HoleRecess, String> {
    final rawStyle = input.style;
    final recessDiameter = input.recessDiameter;
    final recessDepth = input.recessDepth;
    final includedAngleDeg = input.includedAngleDeg;
    final cboreRadius = input.cboreRadius;
    final cboreDiameter = input.cboreDiameter;
    final cboreDepth = input.cboreDepth;
    final csinkRadius = input.csinkRadius;
    final csinkDiameter = input.csinkDiameter;
    final csinkAngleDeg = input.csinkAngleDeg;
    if (!Math.isFinite(boreRadius) || boreRadius <= 0.0) {
      return Err("hole bore radius must be finite and positive");
    }
    if (!Math.isFinite(availableDepth) && availableDepth != Math.POSITIVE_INFINITY) {
      return Err("hole depth must be finite and positive");
    }
    if (availableDepth <= 0.0) {
      return Err("hole depth must be positive");
    }
    if (cboreRadius != null && cboreDiameter != null) {
      return Err("hole cannot specify both counterbore_radius and counterbore_diameter");
    }
    if (csinkRadius != null && csinkDiameter != null) {
      return Err("hole cannot specify both countersink_radius and countersink_diameter");
    }
    final hasExplicitCbore = cboreRadius != null || cboreDiameter != null || cboreDepth != null;
    final hasExplicitCsink = csinkRadius != null || csinkDiameter != null || csinkAngleDeg != null;
    if (hasExplicitCbore && hasExplicitCsink) {
      return Err("hole cannot specify both counterbore and countersink");
    }

    final normStyle = (rawStyle ?? "plain").trim().toLowerCase();
    if (normStyle != "plain" && normStyle != "counterbore" && normStyle != "countersink" && normStyle != "tapped") {
      return Err('Unknown hole style "$normStyle" (expected plain, counterbore, countersink, or tapped)');
    }
    if (normStyle == "counterbore" && hasExplicitCsink) {
      return Err("counterbore hole cannot specify countersink fields");
    }
    if (normStyle == "countersink" && hasExplicitCbore) {
      return Err("countersink hole cannot specify counterbore fields");
    }

    final isCbore = normStyle == "counterbore" || hasExplicitCbore;
    final isCsink = normStyle == "countersink" || hasExplicitCsink;

    if (isCbore) {
      final rad = if (cboreRadius != null) cboreRadius
        else if (cboreDiameter != null) cboreDiameter * 0.5
        else if (recessDiameter != null) recessDiameter * 0.5
        else {
          return Err("counterbore hole requires counterbore_radius, counterbore_diameter, or recess_diameter");
        };
      final dep = cboreDepth ?? recessDepth;
      if (dep == null) return Err("counterbore hole requires counterbore_depth or recess_depth");
      if (!Math.isFinite(rad) || rad <= boreRadius) {
        return Err("counterbore radius must exceed bore radius");
      }
      if (!Math.isFinite(dep) || dep <= 0.0) {
        return Err("counterbore depth must be finite and positive");
      }
      if (availableDepth != Math.POSITIVE_INFINITY && dep >= availableDepth - 1e-6) {
        return Err("counterbore depth must be shallower than hole depth");
      }
      return Ok(HoleCounterbore(rad, dep));
    }

    if (isCsink) {
      final rad = if (csinkRadius != null) csinkRadius
        else if (csinkDiameter != null) csinkDiameter * 0.5
        else if (recessDiameter != null) recessDiameter * 0.5
        else {
          return Err("countersink hole requires countersink_radius, countersink_diameter, or recess_diameter");
        };
      final angle = csinkAngleDeg ?? includedAngleDeg ?? DEFAULT_COUNTERSINK_ANGLE_DEG;
      if (!Math.isFinite(rad) || rad <= boreRadius) {
        return Err("countersink radius must exceed bore radius");
      }
      if (!Math.isFinite(angle) || angle <= 0.0 || angle >= 180.0) {
        return Err("countersink angle must be in (0, 180) degrees");
      }
      final tanHalf = Math.tan((angle * 0.5) * (Math.PI / 180.0));
      if (!Math.isFinite(tanHalf) || tanHalf <= 1e-12) {
        return Err("countersink angle is degenerate");
      }
      final sinkDepth = (rad - boreRadius) / tanHalf;
      if (!Math.isFinite(sinkDepth) || sinkDepth <= 0.0) {
        return Err("countersink depth must be finite and positive");
      }
      if (availableDepth != Math.POSITIVE_INFINITY && sinkDepth >= availableDepth - 1e-6) {
        return Err("countersink depth must be shallower than hole depth");
      }
      return Ok(HoleCountersink(rad, angle, sinkDepth));
    }

    return Ok(HolePlain);
  }

  // ── Parametric Thread Semantics ────────────────────────────────────────────────────────────

  /** Default ISO 68-1 / 724 metric 60° minor diameter (`major - 1.08253 * pitch`). */
  public static function defaultIsoMinorDiameter(majorDiameter:Float, pitch:Float):Float
    return majorDiameter - ISO_METRIC_MINOR_DIAMETER_FACTOR * pitch;

  /**
   * Resolve and validate a parametric external or internal 3D (or cosmetic) thread specification.
   *
   * Derives `minor_diameter` from the ISO 60° metric formula when omitted, validates non-self-intersecting
   * 60° groove depth against `pitch`, and clamps `segments_per_turn` into `[8, 128]`.
   */
  public static function resolveThreadSpec(input:ThreadSpecInput):Result<ResolvedThreadSpec, String> {
    final majorDiameterOpt = input.majorDiameter;
    final diameterOpt = input.diameter;
    final nominalDiameterOpt = input.nominalDiameter;
    final minorDiameterOpt = input.minorDiameter;
    final pitch = input.pitch;
    final length = input.length;
    final internal = input.internal;
    final explicitLeftHanded = input.explicitLeftHanded;
    final handedness = input.handedness;
    final cosmetic = input.cosmetic;
    final startAngleDeg = input.startAngleDeg;
    final segmentsPerTurn = input.segmentsPerTurn;
    var resolvedMajor:Null<Float> = null;
    for (cand in [majorDiameterOpt, diameterOpt, nominalDiameterOpt]) {
      if (cand == null) continue;
      if (!Math.isFinite(cand) || cand <= 1e-4) {
        return Err("thread major_diameter must be finite and positive");
      }
      if (resolvedMajor != null && Math.abs(resolvedMajor - cand) > 1e-6) {
        return Err("thread major_diameter, diameter, and nominal_diameter conflict");
      }
      resolvedMajor = cand;
    }
    if (resolvedMajor == null) {
      return Err("thread requires major_diameter, diameter, or nominal_diameter");
    }
    if (pitch == null || !Math.isFinite(pitch) || pitch <= 1e-4) {
      return Err("thread pitch must be finite and positive");
    }
    if (length == null || !Math.isFinite(length) || length <= 1e-4) {
      return Err("thread length must be finite and positive");
    }
    if (!Math.isFinite(startAngleDeg)) {
      return Err("thread start_angle must be finite");
    }

    final minor = minorDiameterOpt ?? defaultIsoMinorDiameter(resolvedMajor, pitch);
    if (!Math.isFinite(minor) || minor <= 1e-4 || minor >= resolvedMajor - 1e-4) {
      return Err('thread minor_diameter ($minor) must be strictly in (0, major_diameter=$resolvedMajor)');
    }
    final radialDepth = (resolvedMajor - minor) * 0.5;
    final idealFlankWidth = 2.0 * radialDepth / Math.sqrt(3.0);
    final maxSurfaceWidth = 0.88 * pitch;
    if (idealFlankWidth >= maxSurfaceWidth - 0.04 * pitch) {
      return Err('thread radial depth ($radialDepth) is too deep for 60° pitch ($pitch)');
    }

    final startsRaw = input.starts ?? 1.0;
    if (!Math.isFinite(startsRaw) || Math.floor(startsRaw) != startsRaw || startsRaw < 1.0 || startsRaw > 8.0) {
      return Err('thread starts must be an integer in [1, 8] (got $startsRaw)');
    }
    final starts = Math.round(startsRaw);
    final leadInChamfer = input.leadInChamfer ?? 0.0;
    if (!Math.isFinite(leadInChamfer) || leadInChamfer < 0.0) {
      return Err("thread lead_in_chamfer must be finite and nonnegative");
    }
    if (leadInChamfer > 0.0 && (leadInChamfer >= length * 0.5 || leadInChamfer >= resolvedMajor * 0.4)) {
      return Err('thread lead_in_chamfer ($leadInChamfer) exceeds safe fraction of length/diameter');
    }

    final leftHanded = try resolveHelixLeftHanded(explicitLeftHanded, handedness);
    final lead = pitch * starts;
    final turns = length / lead;
    final requestedSegs = try resolveHelixSegmentsPerTurn(segmentsPerTurn);
    var effectiveSegs = requestedSegs;
    if (!cosmetic) {
      final maxSteps = 1023;
      if (Math.ceil(turns * effectiveSegs) > maxSteps) {
        if (segmentsPerTurn == null) {
          final autoSegs = Math.floor(maxSteps / turns);
          if (autoSegs < MIN_HELIX_SEGMENTS_PER_TURN) {
            return Err('thread turns ($turns) exceeds maximum swept helical resolution');
          }
          effectiveSegs = autoSegs;
        } else {
          return Err('thread turns ($turns) * segments_per_turn ($effectiveSegs) exceeds maximum 1024 path points');
        }
      }
    }

    return Ok(ResolvedThreadSpec(resolvedMajor, minor, pitch, length, turns, internal, leftHanded, cosmetic,
      startAngleDeg, effectiveSegs, starts, leadInChamfer));
  }

  /**
   * Build the deterministic 60° ISO trapezoidal groove cutter 2D profile (CCW in local meridian
   * `(u = radial outward from spine, v = axial)`) and spine radius for a `ResolvedThreadSpec`.
   *
   * Includes a small non-coplanar radial clearance band outside the target cylinder surface so
   * OCCT and Manifold boolean `CUT` operations are strictly watertight with zero coplanar slivers.
   */
  public static function buildThreadGrooveProfile(spec:ResolvedThreadSpec):{
    spineRadius:Float,
    profile:Array<{x:Float, y:Float}>
  } {
    final rMajor = spec.majorDiameter * 0.5;
    final rMinor = spec.minorDiameter * 0.5;
    final h = rMajor - rMinor;
    final maxSurfaceWidth = 0.88 * spec.pitch;
    final flankWidth = 2.0 * h / Math.sqrt(3.0);
    final wRoot = Math.min(0.25 * spec.pitch, maxSurfaceWidth - flankWidth);
    final wSurf = wRoot + flankWidth;
    final halfRoot = wRoot * 0.5;
    final halfSurf = wSurf * 0.5;

    if (spec.internal) {
      final clr = Math.min(rMinor * 0.4, Math.max(0.05, 0.15 * h));
      return {
        spineRadius: rMinor,
        profile: [
          {x: -clr, y: -halfSurf},
          {x: 0.0, y: -halfSurf},
          {x: h, y: -halfRoot},
          {x: h, y: halfRoot},
          {x: 0.0, y: halfSurf},
          {x: -clr, y: halfSurf}
        ]
      };
    }

    final clr = Math.max(0.05, 0.15 * h);
    return {
      spineRadius: rMajor,
      profile: [
        {x: -h, y: -halfRoot},
        {x: 0.0, y: -halfSurf},
        {x: clr, y: -halfSurf},
        {x: clr, y: halfSurf},
        {x: 0.0, y: halfSurf},
        {x: -h, y: halfRoot}
      ]
    };
  }

  /** Normalize an external geometry import format (`step`/`stp` -> `"step"`, `"brep"`, `"stl"`). */
  public static function normalizeImportFormat(raw:Null<String>):Result<String, String> {
    final token = (raw ?? "step").trim().toLowerCase();
    return switch token {
      case "step", "stp": Ok("step");
      case "brep": Ok("brep");
      case "stl": Ok("stl");
      default: Err('unsupported import format "$raw" (expected "step", "stp", "brep", or "stl")');
    };
  }

  /** Validate whether `digest` is a lowercase or uppercase 64-character hex SHA-256 string. */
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

  /**
   * Single-source-of-truth validation & frame resolution for `block "import"` shared by
   * `PurePartComponent`, `DocumentHxonCompiler`, `FeatureGraphLowerer`, and `FeatureGraphOpBuilders`.
   */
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

  // ── 2D Sketch Primitive Semantics (`slot`, `polygon`, `ellipse`, etc.) ────────────────────

  public static inline final MAX_POLYGON_SIDES = 256;

  /**
   * Resolve and validate a 2D stadium/obround `slot` primitive from either:
   * - endpoints `(x1, y1)`–`(x2, y2)` + `width` (or `2 * radius`), OR
   * - `length` (overall tip-to-tip by default, or center-to-center when `centerToCenter == true`)
   *   + `width` (or `2 * radius` or `height`), OR
   * - legacy `width` (overall length) + `height` (slot width) or `2 * radius`.
   */
  public static function resolveSlot2D(input:Slot2DInput):Result<ResolvedSlot2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final lengthOpt = input.length;
    final radiusOpt = input.radius;
    final x1Opt = input.x1;
    final y1Opt = input.y1;
    final x2Opt = input.x2;
    final y2Opt = input.y2;
    final centerToCenter = input.centerToCenter ?? false;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("slot center and angle must be finite");
    }
    final hasAnyEndpoint = x1Opt != null || y1Opt != null || x2Opt != null || y2Opt != null;
    if (hasAnyEndpoint) {
      if (x1Opt == null || y1Opt == null || x2Opt == null || y2Opt == null) {
        return Err("slot endpoint mode requires all four of x1, y1, x2, and y2");
      }
      if (!Math.isFinite(x1Opt) || !Math.isFinite(y1Opt) || !Math.isFinite(x2Opt) || !Math.isFinite(y2Opt)) {
        return Err("slot endpoints must be finite");
      }
      if (lengthOpt != null) {
        return Err("slot cannot combine endpoints (x1, y1, x2, y2) with length");
      }
      final slotWidth = try resolveSlotWidth(widthOpt, radiusOpt, heightOpt);
      final dx = x2Opt - x1Opt;
      final dy = y2Opt - y1Opt;
      final c2c = Math.sqrt(dx * dx + dy * dy);
      final effCx = cx + (x1Opt + x2Opt) * 0.5;
      final effCy = cy + (y1Opt + y2Opt) * 0.5;
      final overallLength = c2c + slotWidth;
      final isCircle = c2c <= 1e-9;
      final angleRad = isCircle ? (angleDeg * (Math.PI / 180.0)) : Math.atan2(dy, dx);
      return Ok(ResolvedSlot2D(effCx, effCy, overallLength, slotWidth, angleRad, isCircle));
    }

    var overallLength = 0.0;
    var slotWidth = 0.0;
    if (lengthOpt != null) {
      if (!Math.isFinite(lengthOpt)) return Err("slot length must be finite");
      slotWidth = try resolveSlotWidth(widthOpt, radiusOpt, heightOpt);
      if (centerToCenter) {
        if (lengthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, lengthOpt) + slotWidth;
      } else {
        if (lengthOpt < slotWidth - 1e-9) {
          return Err("slot overall length must be >= width (or set center_to_center = true)");
        }
        overallLength = Math.max(lengthOpt, slotWidth);
      }
    } else if (widthOpt != null && radiusOpt != null && heightOpt == null) {
      if (!Math.isFinite(widthOpt) || !Math.isFinite(radiusOpt) || radiusOpt <= 0.0) {
        return Err("slot requires positive finite length and radius");
      }
      slotWidth = radiusOpt * 2.0;
      if (centerToCenter) {
        if (widthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, widthOpt) + slotWidth;
      } else {
        if (widthOpt < slotWidth - 1e-9) return Err("slot length must be >= 2 * radius");
        overallLength = Math.max(widthOpt, slotWidth);
      }
    } else if (widthOpt != null && heightOpt != null) {
      // Legacy `.part.hxon` convention: width = overall length, height = slot width.
      if (!Math.isFinite(widthOpt) || !Math.isFinite(heightOpt) || heightOpt <= 0.0) {
        return Err("slot requires positive width and height");
      }
      slotWidth = heightOpt;
      if (centerToCenter) {
        if (widthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, widthOpt) + slotWidth;
      } else {
        if (widthOpt < slotWidth - 1e-9) return Err("slot overall length must be >= slot width");
        overallLength = Math.max(widthOpt, slotWidth);
      }
    } else {
      return Err("slot requires length + width/radius, endpoints (x1,y1,x2,y2) + width/radius, or width + height");
    }

    final isCircle = (overallLength - slotWidth) <= 1e-9;
    return Ok(ResolvedSlot2D(cx, cy, overallLength, slotWidth, angleDeg * (Math.PI / 180.0), isCircle));
  }

  static function resolveSlotWidth(widthOpt:Null<Float>, radiusOpt:Null<Float>,
      heightOpt:Null<Float>):Result<Float, String> {
    if (widthOpt != null && radiusOpt != null && Math.abs(widthOpt - radiusOpt * 2.0) > 1e-6) {
      return Err("slot cannot specify conflicting width and radius");
    }
    final w = if (widthOpt != null) widthOpt
      else if (radiusOpt != null) radiusOpt * 2.0
      else if (heightOpt != null) heightOpt
      else {
        return Err("slot requires width or radius");
      };
    if (!Math.isFinite(w) || w <= 1e-9) return Err("slot width/radius must be finite and positive");
    return Ok(w);
  }

  /**
   * Resolve and validate a regular N-gon `polygon` primitive.
   *
   * - `across_flats`: exact `circumradius = across_flats / (2 * cos(pi / sides))`.
   * - `radius` with default (`circumscribed` circle through vertices): `circumradius = radius`.
   * - `radius` with `inscribed = true` (or `circumscribed = false`, circle tangent to flats):
   *   `circumradius = radius / cos(pi / sides)`.
   */
  public static function resolvePolygon2D(input:Polygon2DInput):Result<ResolvedPolygon2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final sidesOpt = input.sides;
    final radiusOpt = input.radius;
    final acrossFlatsOpt = input.acrossFlats;
    final inscribedOpt = input.inscribed;
    final circumscribedOpt = input.circumscribed;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("polygon center and angle must be finite");
    }
    if (sidesOpt == null || !Math.isFinite(sidesOpt) || Math.floor(sidesOpt) != sidesOpt
      || sidesOpt < 3.0 || sidesOpt > MAX_POLYGON_SIDES) {
      return Err('polygon sides must be an integer in [3, $MAX_POLYGON_SIDES]');
    }
    final sides = Math.round(sidesOpt);
    if (inscribedOpt != null && circumscribedOpt != null && inscribedOpt == circumscribedOpt) {
      return Err("polygon cannot set conflicting inscribed and circumscribed flags");
    }
    if (radiusOpt != null && acrossFlatsOpt != null) {
      return Err("polygon cannot specify both radius and across_flats");
    }
    final cosHalf = Math.cos(Math.PI / sides);
    var circumradius = 0.0;
    if (acrossFlatsOpt != null) {
      if (!Math.isFinite(acrossFlatsOpt) || acrossFlatsOpt <= 1e-9) {
        return Err("polygon across_flats must be finite and positive");
      }
      circumradius = acrossFlatsOpt / (2.0 * cosHalf);
    } else if (radiusOpt != null) {
      if (!Math.isFinite(radiusOpt) || radiusOpt <= 1e-9) {
        return Err("polygon radius must be finite and positive");
      }
      final useInradius = (inscribedOpt == true) || (circumscribedOpt == false);
      circumradius = useInradius ? (radiusOpt / cosHalf) : radiusOpt;
    } else {
      return Err("polygon requires radius or across_flats");
    }
    final apothem = circumradius * cosHalf;
    return Ok(ResolvedPolygon2D(cx, cy, sides, circumradius, apothem, angleDeg * (Math.PI / 180.0)));
  }

  /**
   * Resolve and validate a 2D `ellipse` primitive from `rx`/`ry`, `major_radius`/`minor_radius`,
   * or full `width`/`height` (`rx = width / 2`, `ry = height / 2`).
   */
  public static function resolveEllipse2D(input:Ellipse2DInput):Result<ResolvedEllipse2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final rxOpt = input.rx;
    final ryOpt = input.ry;
    final majorOpt = input.majorRadius;
    final minorOpt = input.minorRadius;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("ellipse center and angle must be finite");
    }
    if (rxOpt != null && majorOpt != null && Math.abs(rxOpt - majorOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting rx and major_radius");
    }
    if (ryOpt != null && minorOpt != null && Math.abs(ryOpt - minorOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting ry and minor_radius");
    }
    final rxFromAxis = rxOpt ?? majorOpt;
    final ryFromAxis = ryOpt ?? minorOpt;
    if (rxFromAxis != null && widthOpt != null && Math.abs(rxFromAxis * 2.0 - widthOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting rx/major_radius and width");
    }
    if (ryFromAxis != null && heightOpt != null && Math.abs(ryFromAxis * 2.0 - heightOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting ry/minor_radius and height");
    }
    final rx:Null<Float> = if (rxFromAxis != null) rxFromAxis
      else if (widthOpt != null) widthOpt * 0.5
      else null;
    final ry:Null<Float> = if (ryFromAxis != null) ryFromAxis
      else if (heightOpt != null) heightOpt * 0.5
      else null;
    if (rx == null || ry == null || !Math.isFinite(rx) || !Math.isFinite(ry) || rx <= 1e-9 || ry <= 1e-9) {
      return Err("ellipse requires positive finite rx/ry (or major_radius/minor_radius or width/height)");
    }
    return Ok(ResolvedEllipse2D(cx, cy, rx, ry, angleDeg * (Math.PI / 180.0)));
  }

  /** Single-source resolver for every `block "sketch"` / `block "cutout"` primitive kind. */
  public static function resolveSketchPrimitive(input:SketchPrimitiveInput):Result<ResolvedSketchPrimitive2D, String> {
    final profile = input.profile;
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final lengthOpt = input.length;
    final radiusOpt = input.radius;
    final diameterOpt = input.diameter;
    final x1Opt = input.x1;
    final y1Opt = input.y1;
    final x2Opt = input.x2;
    final y2Opt = input.y2;
    final centerToCenter = input.centerToCenter ?? false;
    final sidesOpt = input.sides;
    final acrossFlatsOpt = input.acrossFlats;
    final inscribedOpt = input.inscribed;
    final circumscribedOpt = input.circumscribed;
    final rxOpt = input.rx;
    final ryOpt = input.ry;
    final majorOpt = input.majorRadius;
    final minorOpt = input.minorRadius;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("sketch primitive center and angle must be finite");
    }
    final angleRad = angleDeg * (Math.PI / 180.0);
    final normProfile = profile.trim().toLowerCase();
    return switch normProfile {
      case "rect", "rectangle":
        final w = widthOpt;
        final h = heightOpt ?? 1.0;
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
          return Err("rectangle sketch requires positive width and height");
        }
        Ok(PrimRect(cx, cy, w, h, angleRad));
      case "rounded-rectangle", "rounded_rect", "rounded-rect", "rounded_rectangle":
        final w = widthOpt;
        final h = heightOpt ?? 1.0;
        final r = radiusOpt ?? 0.0;
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(r)
          || w <= 0.0 || h <= 0.0 || r < 0.0) {
          return Err("rounded-rectangle sketch requires positive width/height and non-negative radius");
        }
        if (r <= 1e-9) {
          Ok(PrimRect(cx, cy, w, h, angleRad));
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) {
            return Err("rounded-rectangle radius must be less than half the smaller side");
          }
          Ok(PrimRoundedRect(cx, cy, w, h, r, angleRad));
        }
      case "circle":
        final r = if (radiusOpt != null) radiusOpt
          else if (diameterOpt != null) diameterOpt * 0.5
          else if (widthOpt != null) widthOpt
          else {
            return Err("circle sketch requires width, radius, or diameter");
          };
        if (!Math.isFinite(r) || r <= 0.0) return Err("circle sketch requires positive radius");
        Ok(PrimCircle(cx, cy, r));
      case "slot", "capsule", "stadium":
        Ok(PrimSlot(try resolveSlot2D({
          cx: cx,
          cy: cy,
          width: widthOpt,
          height: heightOpt,
          length: lengthOpt,
          radius: radiusOpt,
          x1: x1Opt,
          y1: y1Opt,
          x2: x2Opt,
          y2: y2Opt,
          centerToCenter: centerToCenter,
          angleDeg: angleDeg
        })));
      case "polygon", "ngon", "regular-polygon", "regular_polygon", "hex", "hexagon":
        final effSides:Null<Float> = if (sidesOpt != null) sidesOpt
          else if (normProfile == "hex" || normProfile == "hexagon") 6.0
          else null;
        Ok(PrimPolygon(try resolvePolygon2D({
          cx: cx,
          cy: cy,
          sides: effSides,
          radius: radiusOpt,
          acrossFlats: acrossFlatsOpt,
          inscribed: inscribedOpt,
          circumscribed: circumscribedOpt,
          angleDeg: angleDeg
        })));
      case "ellipse", "oval":
        Ok(PrimEllipse(try resolveEllipse2D({
          cx: cx,
          cy: cy,
          rx: rxOpt,
          ry: ryOpt,
          majorRadius: majorOpt,
          minorRadius: minorOpt,
          width: widthOpt,
          height: heightOpt,
          angleDeg: angleDeg
        })));
      case other:
        Err('Unsupported sketch profile "$other"');
    };
  }

  static function transformPt2(x:Float, y:Float, cx:Float, cy:Float, cosA:Float, sinA:Float):{x:Float, y:Float} {
    return {
      x: cx + x * cosA - y * sinA,
      y: cy + x * sinA + y * cosA
    };
  }

  /**
   * Exact 4-vertex `[x, y, bulge]` loop for a `ResolvedSlot2D` (two straight sides + two exact
   * `bulge = 1.0` 180° semicircles), transformed by `(cx, cy, angleRad)`.
   */
  public static function slotBulgeLoop2D(slot:ResolvedSlot2D):Array<{x:Float, y:Float, bulge:Float}> {
    final r = slot.width * 0.5;
    final c = Math.max(0.0, (slot.overallLength - slot.width) * 0.5);
    final cosA = Math.cos(slot.angleRad);
    final sinA = Math.sin(slot.angleRad);
    if (slot.isCircle || c <= 1e-9) {
      final p0 = transformPt2(-r, 0.0, slot.cx, slot.cy, cosA, sinA);
      final p1 = transformPt2(r, 0.0, slot.cx, slot.cy, cosA, sinA);
      return [
        {x: p0.x, y: p0.y, bulge: 1.0},
        {x: p1.x, y: p1.y, bulge: 1.0}
      ];
    }
    final p0 = transformPt2(-c, -r, slot.cx, slot.cy, cosA, sinA);
    final p1 = transformPt2(c, -r, slot.cx, slot.cy, cosA, sinA);
    final p2 = transformPt2(c, r, slot.cx, slot.cy, cosA, sinA);
    final p3 = transformPt2(-c, r, slot.cx, slot.cy, cosA, sinA);
    return [
      {x: p0.x, y: p0.y, bulge: 0.0},
      {x: p1.x, y: p1.y, bulge: 1.0},
      {x: p2.x, y: p2.y, bulge: 0.0},
      {x: p3.x, y: p3.y, bulge: 1.0}
    ];
  }

  /** Exact CCW vertices for a regular `ResolvedPolygon2D`. */
  public static function polygonVertices2D(poly:ResolvedPolygon2D):Array<{x:Float, y:Float}> {
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...poly.sides) {
      final theta = poly.angleRad + (2.0 * Math.PI * k) / poly.sides;
      pts.push({
        x: poly.cx + poly.circumradius * Math.cos(theta),
        y: poly.cy + poly.circumradius * Math.sin(theta)
      });
    }
    return pts;
  }

  /**
   * High-accuracy deterministic CCW ellipse loop hitting exact cardinal semi-axis extrema
   * `(±rx, 0)` and `(0, ±ry)` before applying `(cx, cy, angleRad)`.
   * Scales segment count adaptively for eccentric ellipses so polygonal area stays within `< 0.15%`
   * of `pi * rx * ry`.
   */
  public static function tessellateEllipse2D(ell:ResolvedEllipse2D, segs:Int = 64):Array<{x:Float, y:Float}> {
    final aspect = Math.max(ell.rx / ell.ry, ell.ry / ell.rx);
    final minAdaptive = Math.ceil(64.0 * Math.min(4.0, Math.sqrt(aspect)));
    final requested = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final target = Math.min(512, Math.max(requested, minAdaptive)).toInt();
    var n = ((target + 3) >> 2) * 4;
    if (n < 16) n = 16;
    final cosA = Math.cos(ell.angleRad);
    final sinA = Math.sin(ell.angleRad);
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final theta = (2.0 * Math.PI * k) / n;
      final lx = ell.rx * Math.cos(theta);
      final ly = ell.ry * Math.sin(theta);
      pts.push(transformPt2(lx, ly, ell.cx, ell.cy, cosA, sinA));
    }
    return pts;
  }

  /** Deterministic CCW loop for a `ResolvedSlot2D` hitting exact tangent & end-cap cardinal points. */
  public static function tessellateSlot2D(slot:ResolvedSlot2D, segs:Int = 64):Array<{x:Float, y:Float}> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final r = slot.width * 0.5;
    final cosA = Math.cos(slot.angleRad);
    final sinA = Math.sin(slot.angleRad);
    if (slot.isCircle || (slot.overallLength - slot.width) <= 1e-9) {
      var n = ((effectiveSegs + 3) >> 2) * 4;
      if (n < 8) n = 8;
      final pts:Array<{x:Float, y:Float}> = [];
      for (k in 0...n) {
        final ang = (2.0 * Math.PI * k) / n;
        pts.push(transformPt2(r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
      }
      return pts;
    }
    final c = (slot.overallLength - slot.width) * 0.5;
    var halfSegs = ((effectiveSegs + 3) >> 2) * 2;
    if (halfSegs < 4) halfSegs = 4;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...(halfSegs + 1)) {
      final ang = -Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push(transformPt2(c + r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
    }
    for (k in 0...(halfSegs + 1)) {
      final ang = Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push(transformPt2(-c + r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
    }
    return pts;
  }

  /** Deterministic CCW 2D loop for any `ResolvedSketchPrimitive2D`. */
  public static function tessellateSketchPrimitive2D(prim:ResolvedSketchPrimitive2D,
      segs:Int = 64):Array<{
        x:Float,
        y:Float
      }> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    return switch prim {
      case PrimRect(cx, cy, w, h, angleRad):
        final hx = w * 0.5;
        final hy = h * 0.5;
        final cosA = Math.cos(angleRad);
        final sinA = Math.sin(angleRad);
        [
          transformPt2(-hx, -hy, cx, cy, cosA, sinA),
          transformPt2(hx, -hy, cx, cy, cosA, sinA),
          transformPt2(hx, hy, cx, cy, cosA, sinA),
          transformPt2(-hx, hy, cx, cy, cosA, sinA)
        ];
      case PrimRoundedRect(cx, cy, w, h, r, angleRad):
        final hx = w * 0.5;
        final hy = h * 0.5;
        var qSegs = Math.round(effectiveSegs / 4.0);
        if (qSegs < 2) qSegs = 2;
        final cosA = Math.cos(angleRad);
        final sinA = Math.sin(angleRad);
        final corners = [
          {cx: hx - r, cy: -hy + r, a0: -Math.PI * 0.5},
          {cx: hx - r, cy: hy - r, a0: 0.0},
          {cx: -hx + r, cy: hy - r, a0: Math.PI * 0.5},
          {cx: -hx + r, cy: -hy + r, a0: Math.PI}
        ];
        final pts:Array<{x:Float, y:Float}> = [];
        for (corner in corners) {
          for (k in 0...(qSegs + 1)) {
            final ang = corner.a0 + (Math.PI * 0.5) * (k / qSegs);
            pts.push(transformPt2(corner.cx + r * Math.cos(ang), corner.cy + r * Math.sin(ang), cx, cy, cosA, sinA));
          }
        }
        pts;
      case PrimCircle(cx, cy, r):
        var n = ((effectiveSegs + 3) >> 2) * 4;
        if (n < 8) n = 8;
        final pts:Array<{x:Float, y:Float}> = [];
        for (k in 0...n) {
          final ang = (2.0 * Math.PI * k) / n;
          pts.push({x: cx + r * Math.cos(ang), y: cy + r * Math.sin(ang)});
        }
        pts;
      case PrimSlot(slot):
        tessellateSlot2D(slot, effectiveSegs);
      case PrimPolygon(poly):
        polygonVertices2D(poly);
      case PrimEllipse(ell):
        tessellateEllipse2D(ell, effectiveSegs);
    };
  }

  /** Deterministic edge identities for polygonal primitives used as sheet-metal base contours. */
  public static function primitiveEdgeIds(prim:ResolvedSketchPrimitive2D):Array<String> {
    return switch prim {
      case PrimRect(_, _, _, _, _):
        ["sketch:bottom", "sketch:right", "sketch:top", "sketch:left"];
      case PrimPolygon(poly):
        [for (k in 0...poly.sides) 'sketch:e$k'];
      default:
        [];
    };
  }

  /** Exact analytical 2D area of a `ResolvedSketchPrimitive2D`. */
  public static function primitiveAnalyticArea(prim:ResolvedSketchPrimitive2D):Float {
    return switch prim {
      case PrimRect(_, _, w, h, _): w * h;
      case PrimRoundedRect(_, _, w, h, r, _): w * h - (4.0 - Math.PI) * r * r;
      case PrimCircle(_, _, r): Math.PI * r * r;
      case PrimSlot(slot):
        final r = slot.width * 0.5;
        final straight = Math.max(0.0, slot.overallLength - slot.width);
        Math.PI * r * r + straight * slot.width;
      case PrimPolygon(poly):
        0.5 * poly.sides * poly.circumradius * poly.circumradius * Math.sin((2.0 * Math.PI) / poly.sides);
      case PrimEllipse(ell):
        Math.PI * ell.rx * ell.ry;
    };
  }

  // ── Sheet-Metal Bend & Flange Kinematics Semantics ────────────────────────────────────────

  /** Parse a `.part.hxon` `sheetFlange.length_spec` token. */
  public static function parseSheetLengthSpec(raw:String):Result<SheetLengthSpec, String> {
    return switch raw.trim().toLowerCase() {
      case "leg": Ok(SheetLeg);
      case "outer-sharp", "outer_sharp": Ok(SheetOuterSharp);
      case "inner-sharp", "inner_sharp": Ok(SheetInnerSharp);
      case "tangential": Ok(SheetTangential);
      case other: Err('Unknown sheet length_spec "$other"');
    };
  }

  /** Parse a `.part.hxon` `sheetFlange.position` token. */
  public static function parseSheetFlangePosition(raw:String):Result<SheetFlangePosition, String> {
    return switch raw.trim().toLowerCase() {
      case "material-inside", "material_inside": Ok(SheetMaterialInside);
      case "material-outside", "material_outside": Ok(SheetMaterialOutside);
      case "bend-outside", "bend_outside": Ok(SheetBendOutside);
      case "offset": Ok(SheetOffset);
      case other: Err('Unknown sheet flange position "$other"');
    };
  }

  /** Parse a `.part.hxon` `sheetBase.side` / `sheetCut.side` token (`"A"` or `"B"`). */
  public static function parseSheetSide(raw:String):Result<SheetSideKind, String> {
    return switch raw.trim().toUpperCase() {
      case "A": Ok(SheetSideA);
      case "B": Ok(SheetSideB);
      case other: Err('Unknown sheet side "$other" (expected A or B)');
    };
  }

  /** Parse a `.part.hxon` `sheetFlange.relief` / `sheetCorner.relief` token. */
  public static function parseSheetReliefKind(raw:String):Result<SheetReliefKind, String> {
    return switch raw.trim().toLowerCase() {
      case "none", "": Ok(SheetReliefNone);
      case "rectangular", "rect", "square": Ok(SheetReliefRectangular);
      case "circular", "round": Ok(SheetReliefCircular);
      case "obround": Ok(SheetReliefObround);
      case other: Err('Unknown sheet bend relief "$other" (expected none, rectangular, circular, or obround)');
    };
  }

  /** Validate bend thickness, inner radius, and bend angle in radians. */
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

  /**
   * Resolve effective K-factor for a sheet material + `(innerRadius, thickness)` matching
   * `MaterialLibrary` sheet defaults (`mild-steel`, `aluminium-5052-h32`, fallback `0.44`).
   */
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

  /** Resolve effective inner bend radius from flange override, base default, or material `1.0 * T` default. */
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

  /** Neutral-axis bend allowance `BA = |θ| · (R + K · T)`. */
  public static function sheetBendAllowance(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (!Math.isFinite(kFactor) || kFactor < 0.0 || kFactor > 1.0) {
      return Err("K-factor must be finite and in [0, 1]");
    }
    return Ok(Math.abs(angleRad) * (innerRadius + kFactor * thickness));
  }

  /** Outside setback `OSSB = (R + T) · tan(|θ| / 2)`. */
  public static function sheetOutsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (Math.abs(angleRad) > 179.0 * Math.PI / 180.0) {
      return Err("Sharp dimensions are undefined above 179 degrees");
    }
    return Ok((innerRadius + thickness) * Math.tan(Math.abs(angleRad) * 0.5));
  }

  /** Inside setback `ISSB = R · tan(|θ| / 2)`. */
  public static function sheetInsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String> {
    try validateSheetBendParams(thickness, innerRadius, angleRad);
    if (Math.abs(angleRad) > 179.0 * Math.PI / 180.0) {
      return Err("Sharp dimensions are undefined above 179 degrees");
    }
    return Ok(innerRadius * Math.tan(Math.abs(angleRad) * 0.5));
  }

  /** Bend deduction `BD = 2 · OSSB - BA`. */
  public static function sheetBendDeduction(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String> {
    final ossb = try sheetOutsideSetback(thickness, innerRadius, angleRad);
    final ba = try sheetBendAllowance(thickness, innerRadius, angleRad, kFactor);
    return Ok(2.0 * ossb - ba);
  }

  /** Neutral-axis bend allowance implied by an explicit bend deduction override `BA = 2 · OSSB - BD`. */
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

  /** Resolve bend allowance and bend deduction, honoring an optional explicit `bend_deduction` override. */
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

  /**
   * Compute Z-stepped double-bend jog geometry (riser straight wall length and flat-pattern delta)
   * matching two opposite bends of `±angleRad` with inner radius `innerRadius`.
   */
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

  /** Resolve straight flange leg length from drawing dimension and `SheetLengthSpec`. */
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

  /** Parent-wall bend-edge offset shift for `SheetFlangePosition`. */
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

  /**
   * Compute complete single-source 3D bend-zone kinematics in the bend edge local frame
   * (X = outward from wall, Y = along bend edge, Z = wall Side-A normal), matching
   * `cadkit.sheetmetal.BendZone` identically.
   */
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

/** Validated 2D stadium/obround slot geometry in sketch-local coordinates. */
struct ResolvedSlot2D {
  public final cx:Float;
  public final cy:Float;
  public final overallLength:Float;
  public final width:Float;
  public final angleRad:Float;
  public final isCircle:Bool;
}

/** Validated 2D regular N-gon geometry in sketch-local coordinates. */
struct ResolvedPolygon2D {
  public final cx:Float;
  public final cy:Float;
  public final sides:Int;
  public final circumradius:Float;
  public final apothem:Float;
  public final angleRad:Float;
}

/** Validated 2D ellipse geometry in sketch-local coordinates. */
struct ResolvedEllipse2D {
  public final cx:Float;
  public final cy:Float;
  public final rx:Float;
  public final ry:Float;
  public final angleRad:Float;
}

/** Unified 2D sketch primitive resolved from `.part.hxon` `block "sketch"` or `block "cutout"`. */
enum ResolvedSketchPrimitive2D {
  PrimRect(cx:Float, cy:Float, width:Float, height:Float, angleRad:Float);
  PrimRoundedRect(cx:Float, cy:Float, width:Float, height:Float, radius:Float, angleRad:Float);
  PrimCircle(cx:Float, cy:Float, radius:Float);
  PrimSlot(slot:ResolvedSlot2D);
  PrimPolygon(polygon:ResolvedPolygon2D);
  PrimEllipse(ellipse:ResolvedEllipse2D);
}

/** Canonical sheet-metal flange length specification. */
enum SheetLengthSpec {
  SheetLeg;
  SheetOuterSharp;
  SheetInnerSharp;
  SheetTangential;
}

/** Canonical sheet-metal flange bend-edge placement mode. */
enum SheetFlangePosition {
  SheetMaterialInside;
  SheetMaterialOutside;
  SheetBendOutside;
  SheetOffset;
}

/** Canonical sheet-metal surface reference side (`A` = top / +Z normal, `B` = bottom / -Z). */
enum SheetSideKind {
  SheetSideA;
  SheetSideB;
}

/** Canonical sheet-metal bend relief shape. */
enum SheetReliefKind {
  SheetReliefNone;
  SheetReliefRectangular;
  SheetReliefCircular;
  SheetReliefObround;
}

/** Validated Z-stepped double-bend jog geometry (riser straight wall and flat-length contribution). */
struct ResolvedSheetJogGeometry {
  public final offset:Float;
  public final angleRad:Float;
  public final innerRadius:Float;
  public final riserLeg:Float;
  public final singleBendAllowance:Float;
  public final singleBendDeduction:Float;
  public final flatRiserSpan:Float;
}

/** Single-source 3D bend-zone kinematics in bend-edge local coordinates `(X=outward, Y=edge, Z=SideA normal)`. */
struct ResolvedSheetBendKinematics {
  public final thickness:Float;
  public final innerRadius:Float;
  public final angleRad:Float;
  public final kFactor:Float;
  public final neutralOffset:Float;
  public final neutralRadius:Float;
  public final allowance:Float;
  public final outsideSetback:Float;
  public final insideSetback:Float;
  public final deduction:Float;
  public final sideRadius:Float;
  public final bendAxisLocalZ:Float;
  public final endLocalX:Float;
  public final endLocalZ:Float;
  public final endXAxisX:Float;
  public final endXAxisZ:Float;
  public final endZAxisX:Float;
  public final endZAxisZ:Float;
}

typedef ResolvedImportSpec = {
  final asset:String;
  final sha256:String;
  final format:String;
  final ox:Float;
  final oy:Float;
  final oz:Float;
  final xx:Float;
  final xy:Float;
  final xz:Float;
  final yx:Float;
  final yy:Float;
  final yz:Float;
  final zx:Float;
  final zy:Float;
  final zz:Float;
  final hasCustomFrame:Bool;
  final scale:Float;
  final solid:Int;
}

/** Target solid axis-aligned bounding box for `computeThroughAllSpan`. */
typedef ThroughAllBounds = {
  minX:Float,
  minY:Float,
  minZ:Float,
  maxX:Float,
  maxY:Float,
  maxZ:Float
}

/** Ray origin and extrusion/hole direction for `computeThroughAllSpan`. */
typedef ThroughAllRay = {
  ox:Float,
  oy:Float,
  oz:Float,
  dx:Float,
  dy:Float,
  dz:Float
}

/** Optional entry/exit clearance margins for `computeThroughAllSpan`. */
typedef ThroughAllMargins = {
  ?backMargin:Float,
  ?exitMargin:Float
}

/** Datum plane origin and normal for `resolveSplitPlane`. */
typedef SplitPlaneDatum = {
  ox:Float,
  oy:Float,
  oz:Float,
  nx:Float,
  ny:Float,
  nz:Float
}

/** Input specification for `resolveSplitPlane`. */
typedef SplitPlaneInput = {
  ?datum:SplitPlaneDatum,
  ?hasExplicitOrigin:Bool,
  ?rawOx:Float,
  ?rawOy:Float,
  ?rawOz:Float,
  ?hasExplicitNormal:Bool,
  ?rawNx:Float,
  ?rawNy:Float,
  ?rawNz:Float,
  offset:Float,
  rawKeep:String,
  ?explicitKeepNegative:Bool
}
