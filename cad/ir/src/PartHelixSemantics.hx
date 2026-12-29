package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.HelixCrossSection;
import materia.cad.ir.PartFeatureSemantics.HelixSpecInput;
import materia.cad.ir.PartFeatureSemantics.ResolvedHelixDims;
import materia.cad.ir.PartFeatureSemantics.ResolvedHelixSpec;
import materia.cad.ir.PartFeatureSemantics.ResolvedThreadSpec;
import materia.cad.ir.PartFeatureSemantics.SolidOperationMode;
import materia.cad.ir.PartFeatureSemantics.ThreadSpecInput;

/** Helix and screw-thread semantics. `PartFeatureSemantics` is the public entry point and documents each function. */
internal class PartHelixSemantics {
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

  public static function resolveHelixSegmentsPerTurn(raw:Null<Float>):Result<Int, String> {
    if (raw == null) return Ok(PartFeatureSemantics.DEFAULT_HELIX_SEGMENTS_PER_TURN);
    if (!Math.isFinite(raw) || raw <= 0.0) {
      return Err("helix segments_per_turn must be finite and positive");
    }
    var segs = Math.round(raw);
    if (segs < PartFeatureSemantics.MIN_HELIX_SEGMENTS_PER_TURN)
      segs = PartFeatureSemantics.MIN_HELIX_SEGMENTS_PER_TURN;
    if (segs > PartFeatureSemantics.MAX_HELIX_SEGMENTS_PER_TURN)
      segs = PartFeatureSemantics.MAX_HELIX_SEGMENTS_PER_TURN;
    return Ok(segs);
  }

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

  public static function resolveHelixOperation(rawOperation:String, hasTarget:Bool,
      allowAliases:Bool = false):Result<SolidOperationMode, String> {
    final op = try PartOperationSemantics.parseSolidOperationMode(rawOperation, allowAliases);
    return switch op {
      case NewSolid:
        hasTarget ? Err('helix target requires operation "fuse", "cut", or "common"') : Ok(NewSolid);
      case Combine(boolOp):
        hasTarget ? Ok(Combine(boolOp))
          : Err('helix operation "${PartOperationSemantics.booleanOpToken(boolOp)}" requires target');
    };
  }

  public static function resolveHelixSpec(input:HelixSpecInput):Result<ResolvedHelixSpec, String> {
    final dims = try resolveHelixDims(input.radius, input.endRadius, input.pitch, input.height, input.turns);
    final section = try resolveHelixCrossSection(input.hasProfile, input.wireRadius, input.wireDiameter);
    if (!Math.isFinite(input.startAngleDeg)) return Err("helix start_angle must be finite");
    final leftHanded = try resolveHelixLeftHanded(input.explicitLeftHanded, input.handedness);
    final segs = try resolveHelixSegmentsPerTurn(input.segmentsPerTurn);
    final op = try resolveHelixOperation(input.operation, input.hasTarget, input.allowOpAliases ?? false);
    return Ok(ResolvedHelixSpec(dims, section, input.startAngleDeg, leftHanded, segs, op));
  }

  public static function defaultIsoMinorDiameter(majorDiameter:Float, pitch:Float):Float
    return majorDiameter - PartFeatureSemantics.ISO_METRIC_MINOR_DIAMETER_FACTOR * pitch;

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
          if (autoSegs < PartFeatureSemantics.MIN_HELIX_SEGMENTS_PER_TURN) {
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
