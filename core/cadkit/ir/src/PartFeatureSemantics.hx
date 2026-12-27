package cadkit.ir;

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

/** Canonical `.part.hxon` `extrude.operation` mode. */
enum ExtrudeOperationMode {
  ExtrudeNew;
  ExtrudePad;
  ExtrudePocket;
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

  /** Parse a `.part.hxon` `extrude.operation` token (`new`, `pad`, `pocket`). */
  public static function parseExtrudeOperation(raw:String):Result<ExtrudeOperationMode, String> {
    return switch raw.trim().toLowerCase() {
      case "new": Ok(ExtrudeNew);
      case "pad": Ok(ExtrudePad);
      case "pocket": Ok(ExtrudePocket);
      case other: Err('Unknown extrusion operation "$other" (expected new, pad, or pocket)');
    };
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
  public static function resolveHelixSpec(radius:Null<Float>, endRadius:Null<Float>, pitch:Null<Float>,
      height:Null<Float>, turns:Null<Float>, hasProfile:Bool, wireRadius:Null<Float>, wireDiameter:Null<Float>,
      startAngleDeg:Float, explicitLeftHanded:Null<Bool>, handedness:Null<String>, segmentsPerTurn:Null<Float>,
      operation:String, hasTarget:Bool, allowOpAliases:Bool = false):Result<ResolvedHelixSpec, String> {
    final dims = try resolveHelixDims(radius, endRadius, pitch, height, turns);
    final section = try resolveHelixCrossSection(hasProfile, wireRadius, wireDiameter);
    if (!Math.isFinite(startAngleDeg)) return Err("helix start_angle must be finite");
    final leftHanded = try resolveHelixLeftHanded(explicitLeftHanded, handedness);
    final segs = try resolveHelixSegmentsPerTurn(segmentsPerTurn);
    final op = try resolveHelixOperation(operation, hasTarget, allowOpAliases);
    return Ok(ResolvedHelixSpec(dims, section, startAngleDeg, leftHanded, segs, op));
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
  public static function resolveHoleRecess(boreRadius:Float, availableDepth:Float, rawStyle:Null<String>,
      recessDiameter:Null<Float>, recessDepth:Null<Float>, includedAngleDeg:Null<Float>,
      cboreRadius:Null<Float>, cboreDiameter:Null<Float>, cboreDepth:Null<Float>,
      csinkRadius:Null<Float>, csinkDiameter:Null<Float>, csinkAngleDeg:Null<Float>):Result<HoleRecess, String> {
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
  public static function resolveThreadSpec(majorDiameterOpt:Null<Float>, diameterOpt:Null<Float>,
      nominalDiameterOpt:Null<Float>, minorDiameterOpt:Null<Float>, pitch:Null<Float>, length:Null<Float>,
      internal:Bool, explicitLeftHanded:Null<Bool>, handedness:Null<String>, cosmetic:Bool, startAngleDeg:Float,
      segmentsPerTurn:Null<Float>):Result<ResolvedThreadSpec, String> {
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

    final leftHanded = try resolveHelixLeftHanded(explicitLeftHanded, handedness);
    final turns = length / pitch;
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
      startAngleDeg, effectiveSegs));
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
}
