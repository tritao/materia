package materia.cad.ir;

import std.collections.ReadonlyArray;

/**
 * Canonical face-removal selector resolved from `.part.hxon` `shell.open_faces`.
 * Shared between `materia.cad.ir.FeatureGraphLowerer` (Manifold / FeatureGraph IR),
 * `materia.cad.ir.FeatureGraphProgram`, and `materia.cad.parametric.DocumentHxonCompiler` (OCCT `ShellFeature`)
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
  public static function parseBooleanOp(raw:String, allowAliases:Bool = false):Result<PartBooleanOp, String>
    return PartOperationSemantics.parseBooleanOp(raw, allowAliases);

  /** Canonical lowercase token for a `PartBooleanOp`. */
  public static function booleanOpToken(op:PartBooleanOp):String
    return PartOperationSemantics.booleanOpToken(op);

  /** Parse a solid operation mode (`new`, `fuse`, `cut`, `common`; plus aliases when `allowAliases`). */
  public static function parseSolidOperationMode(raw:String,
      allowAliases:Bool = false):Result<SolidOperationMode, String>
    return PartOperationSemantics.parseSolidOperationMode(raw, allowAliases);

  /** Parse a `.part.hxon` `extrude.operation` or `extrude.mode` token. */
  public static function parseExtrudeOperation(raw:String):Result<ExtrudeOperationMode, String>
    return PartOperationSemantics.parseExtrudeOperation(raw);

  /** Resolve `extrude` operation from optional `operation` and `mode` fields, rejecting contradictions. */
  public static function resolveExtrudeOperation(rawOperation:String, hasExplicitOperation:Bool,
      rawMode:Null<String>):Result<ExtrudeOperationMode, String>
    return PartOperationSemantics.resolveExtrudeOperation(rawOperation, hasExplicitOperation, rawMode);

  /**
   * Resolve and validate `extrude` end condition from optional `amount`, optional `distance`, and
   * `through_all` boolean.
   */
  public static function resolveExtrudeExtent(amountOpt:Null<Float>, distanceOpt:Null<Float>,
      throughAll:Bool):Result<ExtrudeExtent, String>
    return PartOperationSemantics.resolveExtrudeExtent(amountOpt, distanceOpt, throughAll);

  /**
   * Compute exact conservative start/end offsets along unit `extrudeDir` from `planeOrigin` to
   * cleanly pierce a target solid's AABB `[minX..maxX] x [minY..maxY] x [minZ..maxZ]`.
   *
   * Adds a small back-off before the entry face (`backMargin`) and clearance past the far face
   * (`exitMargin`) so coplanar boolean faces never cause kernel degeneracy.
   */
  public static function computeThroughAllSpan(bounds:ThroughAllBounds, ray:ThroughAllRay, symmetric:Bool,
      ?margins:ThroughAllMargins):Result<ThroughAllSpan, String>
    return PartOperationSemantics.computeThroughAllSpan(bounds, ray, symmetric, margins);

  /**
   * Resolve hole `through_all` boolean + legacy `mode` (`"blind"` / `"through-all"`) + `depth`,
   * preserving full backwards compatibility while rejecting contradictory combinations.
   */
  public static function resolveHoleThroughAll(rawMode:String, hasExplicitMode:Bool, throughAll:Bool,
      hasExplicitThroughAll:Bool, hasExplicitDepth:Bool,
      depthOpt:Null<Float>):Result<{
        throughAll:Bool,
        depth:Float
      }, String>
    return PartHoleSemantics.resolveHoleThroughAll(rawMode, hasExplicitMode, throughAll, hasExplicitThroughAll,
      hasExplicitDepth, depthOpt);

  // ── Split / Trim Semantics ─────────────────────────────────────────────────────────────────

  /** Parse a `split.keep` half-space token (`positive` or `negative`). */
  public static function parseSplitKeepSide(raw:String):Result<SplitKeepSide, String>
    return PartOperationSemantics.parseSplitKeepSide(raw);

  /** The trimmed tool bodies of a combine: at least one, each distinct and none the target itself. */
  public static function resolveCombineTools(target:String,
      rawTools:ReadonlyArray<String>):Result<Array<String>, String>
    return PartOperationSemantics.resolveCombineTools(target, rawTools);

  /** Whether a split's `keep` token asks for both halves, each as its own body. */
  public static function splitKeepsBoth(raw:String):Bool
    return PartOperationSemantics.splitKeepsBoth(raw);

  /** Canonical lowercase token for a `SplitKeepSide`. */
  public static function splitKeepSideToken(side:SplitKeepSide):String
    return PartOperationSemantics.splitKeepSideToken(side);

  /**
   * Resolve and validate a `split` datum plane from either a referenced datum plane `(dpOrigin, dpNormal)`
   * or explicit `(origin, normal)` plus scalar `offset` along the unit normal and `keep` side.
   */
  public static function resolveSplitPlane(input:SplitPlaneInput):Result<ResolvedSplitPlane, String>
    return PartOperationSemantics.resolveSplitPlane(input);

  // ── Bolt-Circle Hole Pattern Semantics ─────────────────────────────────────────────────────

  /**
   * Resolve and validate optional bolt-circle pattern fields on a `hole` feature.
   * Returns `Ok(null)` when neither `bolt_circle_diameter` nor `bolt_circle_radius` is authored.
   */
  public static function resolveBoltCircle(bcdOpt:Null<Float>, bcrOpt:Null<Float>, countOpt:Null<Float>,
      startAngleDeg:Float, spanAngleDeg:Float):Result<Null<ResolvedBoltCircle>, String>
    return PartHoleSemantics.resolveBoltCircle(bcdOpt, bcrOpt, countOpt, startAngleDeg, spanAngleDeg);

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
      }>
    return PartHoleSemantics.boltCircleHoleCenters(centerX, centerY, bc);

  // ── Helix Semantics ────────────────────────────────────────────────────────────────────────

  /**
   * Resolve helical coil radii and 2-of-3 / 3-of-3 `(turns, pitch, height)` dimensions with
   * strict positivity and `height ≈ turns * pitch` consistency checking.
   */
  public static function resolveHelixDims(radius:Null<Float>, endRadius:Null<Float>, pitch:Null<Float>,
      height:Null<Float>, turns:Null<Float>):Result<ResolvedHelixDims, String>
    return PartHelixSemantics.resolveHelixDims(radius, endRadius, pitch, height, turns);

  /** Validate mutual exclusion and positivity of helix `profile`, `wire_radius`, and `wire_diameter`. */
  public static function resolveHelixCrossSection(hasProfile:Bool, wireRadius:Null<Float>,
      wireDiameter:Null<Float>):Result<HelixCrossSection, String>
    return PartHelixSemantics.resolveHelixCrossSection(hasProfile, wireRadius, wireDiameter);

  /** Validate and clamp `segments_per_turn` into `[8, 128]` (default `24`). */
  public static function resolveHelixSegmentsPerTurn(raw:Null<Float>):Result<Int, String>
    return PartHelixSemantics.resolveHelixSegmentsPerTurn(raw);

  /** Resolve helix handedness from explicit `left_handed` bool or `handedness` string (`right`/`left`). */
  public static function resolveHelixLeftHanded(explicitLeftHanded:Null<Bool>,
      handedness:Null<String>):Result<Bool, String>
    return PartHelixSemantics.resolveHelixLeftHanded(explicitLeftHanded, handedness);

  /** Validate helix `operation` and `target` pairing (`new` forbids target; boolean ops require target). */
  public static function resolveHelixOperation(rawOperation:String, hasTarget:Bool,
      allowAliases:Bool = false):Result<SolidOperationMode, String>
    return PartHelixSemantics.resolveHelixOperation(rawOperation, hasTarget, allowAliases);

  /** Resolve and validate a complete `.part.hxon` `helix` feature specification. */
  public static function resolveHelixSpec(input:HelixSpecInput):Result<ResolvedHelixSpec, String>
    return PartHelixSemantics.resolveHelixSpec(input);

  // ── Rib Semantics ──────────────────────────────────────────────────────────────────────────

  /** Parse a `rib.side` token (`midplane`, `positive`/`left`, `negative`/`right`, plus aliases). */
  public static function parseRibSide(raw:Null<String>):Result<RibSide, String>
    return PartModifierSemantics.parseRibSide(raw);

  /** Flip one-sided rib direction (`Positive` <-> `Negative`); `Midplane` is invariant. */
  public static function flipRibSide(side:RibSide):RibSide
    return PartModifierSemantics.flipRibSide(side);

  /** Canonical lowercase token for a `RibSide`. */
  public static function ribSideToken(side:RibSide):String
    return PartModifierSemantics.ribSideToken(side);

  /** Validate mutual exclusion and presence of `.part.hxon` rib section references (`path`, `profile`, `source`). */
  public static function validateRibSectionRefs(hasPath:Bool, hasProfile:Bool,
      hasSource:Bool):Result<Bool, String>
    return PartModifierSemantics.validateRibSectionRefs(hasPath, hasProfile, hasSource);

  /**
   * Resolve and validate a `rib` specification (open-path web or closed planar gusset).
   *
   * - Open-path webs require positive `depth` (or nonzero when `allowSignedDepth`), negated when `reversed`.
   * - Closed planar gussets set `signedDepth = 0` and flip one-sided `side` when `reversed`.
   */
  public static function resolveRibSpec(openWeb:Bool, thickness:Null<Float>, depth:Null<Float>, draftDeg:Float,
      rawSide:Null<String>, reversed:Bool = false, allowSignedDepth:Bool = false):Result<ResolvedRibSpec, String>
    return PartModifierSemantics.resolveRibSpec(openWeb, thickness, depth, draftDeg, rawSide, reversed,
      allowSignedDepth);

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
  public static function isShellOutward(rawThickness:Float, explicitOutward:Null<Bool>, hasOpenFaces:Bool):Bool
    return PartModifierSemantics.isShellOutward(rawThickness, explicitOutward, hasOpenFaces);

  /** Signed thickness in model units for OCCT `MakeThickSolidByJoin` (negative = inward, positive = outward). */
  public static function signedShellThickness(rawThickness:Float, explicitOutward:Null<Bool>,
      hasOpenFaces:Bool):Float
    return PartModifierSemantics.signedShellThickness(rawThickness, explicitOutward, hasOpenFaces);

  /** Validate shell thickness and resolve positive magnitude, signed OCCT thickness, and outward flag. */
  public static function resolveShellThickness(rawThickness:Null<Float>, explicitOutward:Null<Bool>,
      hasOpenFaces:Bool):Result<ResolvedShellThickness, String>
    return PartModifierSemantics.resolveShellThickness(rawThickness, explicitOutward, hasOpenFaces);

  /** Parse a single `shell.open_faces` selector token into a `ShellFaceDirection`. */
  public static function parseShellFaceToken(raw:String,
      allowEmpty:Bool = false):Result<ShellFaceDirection, String>
    return PartModifierSemantics.parseShellFaceToken(raw, allowEmpty);

  /** Validate whether a single `shell.open_faces` token is a recognized selector. */
  public static function isValidShellFaceToken(raw:String):Bool
    return PartModifierSemantics.isValidShellFaceToken(raw);

  /**
   * Resolve a `.part.hxon` `shell.open_faces` token list to a canonical `ShellFaceDirection`.
   */
  public static function resolveShellOpenFaces(tokens:Array<String>):Result<ShellFaceDirection, String>
    return PartModifierSemantics.resolveShellOpenFaces(tokens);

  // ── Mirror Semantics ───────────────────────────────────────────────────────────────────────

  /** Parse a `mirror.mode` token (`copy`/`mirror`, `both`, `fuse`/`join`). */
  public static function parseMirrorMode(raw:String):Result<MirrorMode, String>
    return PartPlacementSemantics.parseMirrorMode(raw);

  /** Canonical lowercase token for a `MirrorMode`. */
  public static function mirrorModeToken(mode:MirrorMode):String
    return PartPlacementSemantics.mirrorModeToken(mode);

  /** Resolve `.part.hxon` `mirror.mode` (`"copy"`/`"mirror"` -> false, `"both"` / `"fuse"` -> true). */
  public static function mirrorKeepOriginal(mode:String):Result<Bool, String>
    return PartPlacementSemantics.mirrorKeepOriginal(mode);

  /** Resolve mirror `keepOriginal` flag from optional explicit boolean override or `mode` token. */
  public static function resolveMirrorKeepOriginal(mode:Null<String>,
      explicitKeepOriginal:Null<Bool> = null):Result<Bool, String>
    return PartPlacementSemantics.resolveMirrorKeepOriginal(mode, explicitKeepOriginal);

  // ── Draft Semantics ────────────────────────────────────────────────────────────────────────

  /** True when a draft angle in degrees is finite and within the safe geometric range (< 85°). */
  public static function isValidDraftAngleDeg(angleDeg:Float):Bool
    return PartModifierSemantics.isValidDraftAngleDeg(angleDeg);

  /** Validate a draft angle in degrees (finite, `< 85°`, and optionally nonzero). */
  public static function validateDraftAngleDeg(angleDeg:Float,
      requireNonZero:Bool = true):Result<Float, String>
    return PartModifierSemantics.validateDraftAngleDeg(angleDeg, requireNonZero);

  /** Validate a draft angle in radians (finite, `< 85°`, and optionally nonzero). */
  public static function validateDraftAngleRad(angleRad:Float,
      requireNonZero:Bool = true):Result<Float, String>
    return PartModifierSemantics.validateDraftAngleRad(angleRad, requireNonZero);

  // ── Fillet & Chamfer Edge Selector Semantics ───────────────────────────────────────────────

  /** Validate a positive finite fillet radius or chamfer distance. */
  public static function validateFinishAmount(kind:String, amount:Null<Float>):Result<Float, String>
    return PartModifierSemantics.validateFinishAmount(kind, amount);

  /** Parse a `.part.hxon` `edge_position` predicate (`all`, `min`, `max`, `ends`). */
  public static function parseEdgePosition(position:String):Result<EdgePosition, String>
    return PartModifierSemantics.parseEdgePosition(position);

  /** Map `.part.hxon` `edge_position` (`all`, `max`, `min`, `ends`) to FeatureGraph edge selector tokens. */
  public static function edgePositionSelectors(position:String):Result<Array<String>, String>
    return PartModifierSemantics.edgePositionSelectors(position);

  /** Parse a single selective fillet/chamfer edge selector token. */
  public static function parseEdgeSelectorToken(raw:String,
      allowEmpty:Bool = false):Result<EdgeSelectorKind, String>
    return PartModifierSemantics.parseEdgeSelectorToken(raw, allowEmpty);

  /** Canonical lowercase token for an `EdgeSelectorKind`. */
  public static function edgeSelectorToken(kind:EdgeSelectorKind):String
    return PartModifierSemantics.edgeSelectorToken(kind);

  /** Validate a single FeatureGraph fillet/chamfer edge selector token. */
  public static function isValidEdgeSelectorToken(raw:String):Bool
    return PartModifierSemantics.isValidEdgeSelectorToken(raw);

  /** Validate and normalize a list of fillet/chamfer edge selector tokens. */
  public static function normalizeEdgeSelectorTokens(tokens:Array<String>,
      allowEmpty:Bool = false):Result<Array<EdgeSelectorKind>, String>
    return PartModifierSemantics.normalizeEdgeSelectorTokens(tokens, allowEmpty);

  // ── Block Alignment, Plane Presets & Pattern Validation ────────────────────────────────────

  /** Parse a block axis alignment token (`min`, `centre`/`center`, `max`). */
  public static function parseAxisAlign(raw:String):Result<AxisAlign, String>
    return PartPlacementSemantics.parseAxisAlign(raw);

  /** Canonical token for an `AxisAlign` (`"min"`, `"centre"`, `"max"`). */
  public static function axisAlignToken(align:AxisAlign):String
    return PartPlacementSemantics.axisAlignToken(align);

  /** Starting coordinate offset for a block axis of `size` with alignment `align`. */
  public static function axisAlignStart(size:Float, align:AxisAlign):Float
    return PartPlacementSemantics.axisAlignStart(size, align);

  /** Parse an alignment token and compute the starting offset for a block axis of `size`. */
  public static function resolveAxisAlignStart(size:Float, raw:String):Result<Float, String>
    return PartPlacementSemantics.resolveAxisAlignStart(size, raw);

  /** Parse a standard workplane preset (`XY`, `XZ`, `YZ`, `YX`, `ZX`, `ZY`). */
  public static function parsePlanePreset(raw:String):Result<PlanePreset, String>
    return PartPlacementSemantics.parsePlanePreset(raw);

  /** Return the right-handed orthonormal `(x, y, normal)` basis for a `PlanePreset`. */
  public static function planePresetBasis(preset:PlanePreset):PlanePresetBasis
    return PartPlacementSemantics.planePresetBasis(preset);

  /** Parse a plane preset token directly into its right-handed orthonormal basis. */
  public static function resolvePlaneBasis(raw:String):Result<PlanePresetBasis, String>
    return PartPlacementSemantics.resolvePlaneBasis(raw);

  /** Validate a pattern instance count (`[minCount, MAX_PATTERN_INSTANCES]`). */
  public static function validatePatternCount(rawCount:Null<Float>, minCount:Int = 2):Result<Int, String>
    return PartPlacementSemantics.validatePatternCount(rawCount, minCount);

  /** Validate a circular pattern span angle in degrees (nonzero, `|span| <= 360°`, clamping minor epsilon overshoot). */
  public static function validateCircularPatternSpanDeg(spanDeg:Float):Result<Float, String>
    return PartPlacementSemantics.validateCircularPatternSpanDeg(spanDeg);

  /** Validate a circular pattern span angle in radians (nonzero, `|span| <= 2π`). */
  public static function validateCircularPatternSpanRad(spanRad:Float):Result<Float, String>
    return PartPlacementSemantics.validateCircularPatternSpanRad(spanRad);

  /** Validate a circular pattern orbital radius (`>= 0`, finite). */
  public static function validateCircularPatternRadius(radius:Null<Float>):Result<Float, String>
    return PartPlacementSemantics.validateCircularPatternRadius(radius);

  /** Deterministic fallback radial reference direction perpendicular to a unit pattern axis. */
  public static function defaultPatternRadial(axisX:Float, _axisY:Float,
      _axisZ:Float):{x:Float, y:Float, z:Float} return PartPlacementSemantics.defaultPatternRadial(axisX, _axisY,
    _axisZ);

  // ── Counterbore / Countersink Hole Semantics ───────────────────────────────────────────────

  /**
   * Resolve and validate hole recess parameters from either canonical `.part.hxon` `style` +
   * `recess_*`/`included_angle` fields or explicit `counterbore_*`/`countersink_*` fields.
   *
   * Enforces mutual exclusion of counterbore and countersink, strict `recessRadius > boreRadius`,
   * `0 < cboreDepth < availableDepth`, and `0 < csinkAngle < 180°` with `sinkDepth < availableDepth`.
   */
  public static function resolveHoleRecess(boreRadius:Float, availableDepth:Float,
      input:HoleRecessInput):Result<HoleRecess, String>
    return PartHoleSemantics.resolveHoleRecess(boreRadius, availableDepth, input);

  // ── Parametric Thread Semantics ────────────────────────────────────────────────────────────

  /** Default ISO 68-1 / 724 metric 60° minor diameter (`major - 1.08253 * pitch`). */
  public static function defaultIsoMinorDiameter(majorDiameter:Float, pitch:Float):Float
    return PartHelixSemantics.defaultIsoMinorDiameter(majorDiameter, pitch);

  /**
   * Resolve and validate a parametric external or internal 3D (or cosmetic) thread specification.
   *
   * Derives `minor_diameter` from the ISO 60° metric formula when omitted, validates non-self-intersecting
   * 60° groove depth against `pitch`, and clamps `segments_per_turn` into `[8, 128]`.
   */
  public static function resolveThreadSpec(input:ThreadSpecInput):Result<ResolvedThreadSpec, String>
    return PartHelixSemantics.resolveThreadSpec(input);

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
  } return PartHelixSemantics.buildThreadGrooveProfile(spec);

  /** Normalize an external geometry import format (`step`/`stp` -> `"step"`, `"brep"`, `"stl"`). */
  public static function normalizeImportFormat(raw:Null<String>):Result<String, String>
    return PartPlacementSemantics.normalizeImportFormat(raw);

  /** Validate whether `digest` is a lowercase or uppercase 64-character hex SHA-256 string. */
  public static function isHexSha256(digest:String):Bool
    return PartPlacementSemantics.isHexSha256(digest);

  /**
   * Single-source-of-truth validation & frame resolution for `block "import"` shared by
   * `PurePartComponent`, `DocumentHxonCompiler`, `FeatureGraphLowerer`, and `FeatureGraphOpBuilders`.
   */
  public static function resolveImportSpec(input:ImportSpecInput):Result<ResolvedImportSpec, String>
    return PartPlacementSemantics.resolveImportSpec(input);

  // ── 2D Sketch Primitive Semantics (`slot`, `polygon`, `ellipse`, etc.) ────────────────────

  public static inline final MAX_POLYGON_SIDES = 256;

  /**
   * Resolve and validate a 2D stadium/obround `slot` primitive from either:
   * - endpoints `(x1, y1)`–`(x2, y2)` + `width` (or `2 * radius`), OR
   * - `length` (overall tip-to-tip by default, or center-to-center when `centerToCenter == true`)
   *   + `width` (or `2 * radius` or `height`), OR
   * - legacy `width` (overall length) + `height` (slot width) or `2 * radius`.
   */
  public static function resolveSlot2D(input:Slot2DInput):Result<ResolvedSlot2D, String>
    return PartSketchSemantics.resolveSlot2D(input);

  /**
   * Resolve and validate a regular N-gon `polygon` primitive.
   *
   * - `across_flats`: exact `circumradius = across_flats / (2 * cos(pi / sides))`.
   * - `radius` with default (`circumscribed` circle through vertices): `circumradius = radius`.
   * - `radius` with `inscribed = true` (or `circumscribed = false`, circle tangent to flats):
   *   `circumradius = radius / cos(pi / sides)`.
   */
  public static function resolvePolygon2D(input:Polygon2DInput):Result<ResolvedPolygon2D, String>
    return PartSketchSemantics.resolvePolygon2D(input);

  /**
   * Resolve and validate a 2D `ellipse` primitive from `rx`/`ry`, `major_radius`/`minor_radius`,
   * or full `width`/`height` (`rx = width / 2`, `ry = height / 2`).
   */
  public static function resolveEllipse2D(input:Ellipse2DInput):Result<ResolvedEllipse2D, String>
    return PartSketchSemantics.resolveEllipse2D(input);

  /** Single-source resolver for every `block "sketch"` / `block "cutout"` primitive kind. */
  public static function resolveSketchPrimitive(input:SketchPrimitiveInput):Result<ResolvedSketchPrimitive2D, String>
    return PartSketchSemantics.resolveSketchPrimitive(input);

  /**
   * Exact 4-vertex `[x, y, bulge]` loop for a `ResolvedSlot2D` (two straight sides + two exact
   * `bulge = 1.0` 180° semicircles), transformed by `(cx, cy, angleRad)`.
   */
  public static function slotBulgeLoop2D(slot:ResolvedSlot2D):Array<{x:Float, y:Float, bulge:Float}>
    return PartSketchSemantics.slotBulgeLoop2D(slot);

  /** Exact CCW vertices for a regular `ResolvedPolygon2D`. */
  public static function polygonVertices2D(poly:ResolvedPolygon2D):Array<{x:Float, y:Float}>
    return PartSketchSemantics.polygonVertices2D(poly);

  /**
   * High-accuracy deterministic CCW ellipse loop hitting exact cardinal semi-axis extrema
   * `(±rx, 0)` and `(0, ±ry)` before applying `(cx, cy, angleRad)`.
   * Scales segment count adaptively for eccentric ellipses so polygonal area stays within `< 0.15%`
   * of `pi * rx * ry`.
   */
  public static function tessellateEllipse2D(ell:ResolvedEllipse2D, segs:Int = 64):Array<{x:Float, y:Float}>
    return PartSketchSemantics.tessellateEllipse2D(ell, segs);

  /** Deterministic CCW loop for a `ResolvedSlot2D` hitting exact tangent & end-cap cardinal points. */
  public static function tessellateSlot2D(slot:ResolvedSlot2D, segs:Int = 64):Array<{x:Float, y:Float}>
    return PartSketchSemantics.tessellateSlot2D(slot, segs);

  /** Deterministic CCW 2D loop for any `ResolvedSketchPrimitive2D`. */
  public static function tessellateSketchPrimitive2D(prim:ResolvedSketchPrimitive2D,
      segs:Int = 64):Array<{
        x:Float,
        y:Float
      }>
    return PartSketchSemantics.tessellateSketchPrimitive2D(prim, segs);

  /** Deterministic edge identities for polygonal primitives used as sheet-metal base contours. */
  public static function primitiveEdgeIds(prim:ResolvedSketchPrimitive2D):Array<String>
    return PartSketchSemantics.primitiveEdgeIds(prim);

  /** Exact analytical 2D area of a `ResolvedSketchPrimitive2D`. */
  public static function primitiveAnalyticArea(prim:ResolvedSketchPrimitive2D):Float
    return PartSketchSemantics.primitiveAnalyticArea(prim);

  // ── Sheet-Metal Bend & Flange Kinematics Semantics ────────────────────────────────────────

  /** Parse a `.part.hxon` `sheetFlange.length_spec` token. */
  public static function parseSheetLengthSpec(raw:String):Result<SheetLengthSpec, String>
    return PartSheetSemantics.parseSheetLengthSpec(raw);

  /** Parse a `.part.hxon` `sheetFlange.position` token. */
  public static function parseSheetFlangePosition(raw:String):Result<SheetFlangePosition, String>
    return PartSheetSemantics.parseSheetFlangePosition(raw);

  /** Parse a `.part.hxon` `sheetBase.side` / `sheetCut.side` token (`"A"` or `"B"`). */
  public static function parseSheetSide(raw:String):Result<SheetSideKind, String>
    return PartSheetSemantics.parseSheetSide(raw);

  /** Parse a `.part.hxon` `sheetFlange.relief` / `sheetCorner.relief` token. */
  public static function parseSheetReliefKind(raw:String):Result<SheetReliefKind, String>
    return PartSheetSemantics.parseSheetReliefKind(raw);

  /** Validate bend thickness, inner radius, and bend angle in radians. */
  public static function validateSheetBendParams(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Bool, String>
    return PartSheetSemantics.validateSheetBendParams(thickness, innerRadius, angleRad);

  /**
   * Resolve effective K-factor for a sheet material + `(innerRadius, thickness)` matching
   * `MaterialLibrary` sheet defaults (`mild-steel`, `aluminium-5052-h32`, fallback `0.44`).
   */
  public static function sheetMaterialKFactor(materialId:String, innerRadius:Float, thickness:Float,
      explicitKFactor:Null<Float>):Result<Float, String>
    return PartSheetSemantics.sheetMaterialKFactor(materialId, innerRadius, thickness, explicitKFactor);

  /** Resolve effective inner bend radius from flange override, base default, or material `1.0 * T` default. */
  public static function sheetDefaultBendRadius(materialId:String, thickness:Float,
      flangeRadius:Null<Float>, baseBendRadius:Null<Float>):Result<Float, String>
    return PartSheetSemantics.sheetDefaultBendRadius(materialId, thickness, flangeRadius, baseBendRadius);

  /** Neutral-axis bend allowance `BA = |θ| · (R + K · T)`. */
  public static function sheetBendAllowance(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String>
    return PartSheetSemantics.sheetBendAllowance(thickness, innerRadius, angleRad, kFactor);

  /** Outside setback `OSSB = (R + T) · tan(|θ| / 2)`. */
  public static function sheetOutsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String>
    return PartSheetSemantics.sheetOutsideSetback(thickness, innerRadius, angleRad);

  /** Inside setback `ISSB = R · tan(|θ| / 2)`. */
  public static function sheetInsideSetback(thickness:Float, innerRadius:Float,
      angleRad:Float):Result<Float, String>
    return PartSheetSemantics.sheetInsideSetback(thickness, innerRadius, angleRad);

  /** Bend deduction `BD = 2 · OSSB - BA`. */
  public static function sheetBendDeduction(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<Float, String>
    return PartSheetSemantics.sheetBendDeduction(thickness, innerRadius, angleRad, kFactor);

  /** Neutral-axis bend allowance implied by an explicit bend deduction override `BA = 2 · OSSB - BD`. */
  public static function sheetBendAllowanceFromDeduction(thickness:Float, innerRadius:Float, angleRad:Float,
      bendDeduction:Float):Result<Float, String>
    return PartSheetSemantics.sheetBendAllowanceFromDeduction(thickness, innerRadius, angleRad, bendDeduction);

  /** Resolve bend allowance and bend deduction, honoring an optional explicit `bend_deduction` override. */
  public static function resolveSheetBendAllowance(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float, bendDeductionOpt:Null<Float>):Result<{
        allowance:Float,
        outsideSetback:Float,
        insideSetback:Float,
        deduction:Float
      }, String>
    return PartSheetSemantics.resolveSheetBendAllowance(thickness, innerRadius, angleRad, kFactor, bendDeductionOpt);

  /**
   * Compute Z-stepped double-bend jog geometry (riser straight wall length and flat-pattern delta)
   * matching two opposite bends of `±angleRad` with inner radius `innerRadius`.
   */
  public static function computeSheetJogGeometry(offset:Float, angleRad:Float, innerRadius:Float,
      thickness:Float, kFactor:Float, bendDeductionOpt:Null<Float> = null):Result<ResolvedSheetJogGeometry, String>
    return PartSheetSemantics.computeSheetJogGeometry(offset, angleRad, innerRadius, thickness, kFactor,
      bendDeductionOpt);

  /** Resolve straight flange leg length from drawing dimension and `SheetLengthSpec`. */
  public static function sheetFlangeLeg(dimension:Float, spec:SheetLengthSpec, thickness:Float,
      innerRadius:Float, angleRad:Float):Result<Float, String>
    return PartSheetSemantics.sheetFlangeLeg(dimension, spec, thickness, innerRadius, angleRad);

  /** Parent-wall bend-edge offset shift for `SheetFlangePosition`. */
  public static function sheetFlangePositionShift(position:SheetFlangePosition, thickness:Float,
      innerRadius:Float, angleRad:Float, offset:Float):Result<Float, String>
    return PartSheetSemantics.sheetFlangePositionShift(position, thickness, innerRadius, angleRad, offset);

  /**
   * Compute complete single-source 3D bend-zone kinematics in the bend edge local frame
   * (X = outward from wall, Y = along bend edge, Z = wall Side-A normal), matching
   * `materia.cad.sheetmetal.BendZone` identically.
   */
  public static function computeSheetBendKinematics(thickness:Float, innerRadius:Float, angleRad:Float,
      kFactor:Float):Result<ResolvedSheetBendKinematics, String>
    return PartSheetSemantics.computeSheetBendKinematics(thickness, innerRadius, angleRad, kFactor);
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
