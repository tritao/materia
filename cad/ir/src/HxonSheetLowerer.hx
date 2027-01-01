package materia.cad.ir;

import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.cad.ir.PartFeatureSemantics.SheetReliefKind;
import materia.cad.ir.PartFeatureSemantics.SheetSideKind;
import std.document.Block;

/** Pure-data wall record tracked during `.part.hxon` sheet-metal lowering. */
typedef LoweredSheetWall = {
  final id:Int;
  final outer:Array<LoweredPoint2D>;
  final edgeIds:Array<String>;
  final holes:Array<Array<LoweredPoint2D>>;
}

/** Pure-data bend connection tracked during `.part.hxon` sheet-metal lowering. */
typedef LoweredSheetBend = {
  final id:Int;
  final wallA:Int;
  final edgeAId:String;
  final edgeAStart:LoweredPoint2D;
  final edgeAEnd:LoweredPoint2D;
  final wallB:Int;
  final edgeBId:String;
  final edgeBStart:LoweredPoint2D;
  final edgeBEnd:LoweredPoint2D;
  final angleRad:Float;
  final innerRadius:Float;
  final kFactor:Float;
  final bendDeduction:Null<Float>;
}

/** Pure-data bend-table row computed from a `LoweredSheetModel` (DIN 6935 / neutral-axis math). */
typedef SheetBendTableEntry = {
  final id:Int;
  final wallA:Int;
  final wallB:Int;
  final angleDeg:Float;
  final innerRadius:Float;
  final kFactor:Float;
  final bendAllowance:Float;
  final outsideSetback:Float;
  final insideSetback:Float;
  final bendDeduction:Float;
  final deductionOverridden:Bool;
}

/** Recorded 2D cutout applied on a specific wall in folded coordinates. */
typedef LoweredSheetCutRecord = {
  final wallId:Int;
  final outer:Array<LoweredPoint2D>;
  final holes:Array<Array<LoweredPoint2D>>;
}

/** Pure-data sheet-metal model tracked across `sheetBase`, `sheetFlange`, `sheetCut`, `sheetHem`, `sheetJog`, and `sheetCorner`. */
typedef LoweredSheetModel = {
  final placement:LoweredPlane3D;
  final materialId:String;
  final thickness:Float;
  final explicitKFactor:Null<Float>;
  final baseBendRadius:Null<Float>;
  final explicitBendDeduction:Null<Float>;
  final walls:Array<LoweredSheetWall>;
  final bends:Array<LoweredSheetBend>;
  final cuts:Array<LoweredSheetCutRecord>;
  final nextWallId:Int;
  final nextBendId:Int;
}

/**
 * Pure-data Layer-1 lowerer for `.part.hxon` sheet-metal features (`sheetBase`, `sheetFlange`,
 * `sheetCut`, `sheetHem`) into exact 3D `FeatureGraph` ops (`extrude`, `revolve`, `fuse`, `cut`)
 * using single-source kinematics from `PartFeatureSemantics`.
 */
class HxonSheetLowerer {
  public static function lowerSheetBase(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final srcKey = HxonLowererValues.fieldRefId(node, "source");
    final prof = srcKey != null ? state.profileOf(srcKey) : null;
    if (prof == null) return false;

    final thickness = HxonLowererValues.resolveOptNum(eval, '$prefix.thickness');
    if (thickness == null || !Math.isFinite(thickness) || thickness <= 0.0) return false;

    final materialId = HxonLowererValues.resolveText(eval, '$prefix.material', "steel.mild");
    final kFactorOpt = node.field("k_factor") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.k_factor') : null;
    if (node.field("k_factor") != null && kFactorOpt == null) return false;
    if (kFactorOpt != null && (!Math.isFinite(kFactorOpt) || kFactorOpt <= 0.0 || kFactorOpt > 0.5)) return false;

    final baseBendRadOpt = node.field("bend_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_radius')
      : null;
    if (node.field("bend_radius") != null && (baseBendRadOpt == null || !Math.isFinite(baseBendRadOpt)
      || baseBendRadOpt < 0.0)) {
      return false;
    }
    final bendDedOpt = node.field("bend_deduction") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_deduction')
      : null;
    if (node.field("bend_deduction") != null && (bendDedOpt == null || !Math.isFinite(bendDedOpt)
      || bendDedOpt < 0.0)) {
      return false;
    }

    final side = switch PartFeatureSemantics.parseSheetSide(HxonLowererValues.resolveText(eval, '$prefix.side', "A")) {
      case Ok(s): s;
      case Err(_): return false;
    };

    final rawOuter = HxonSketchLowerer.resolveProfileOuterPoints(prof);
    if (!HxonSketchLowerer.isValidSimpleLoop(rawOuter)) return false;
    final wasCw = FeatureGraphProgram.signedArea2D(rawOuter) < 0.0;
    final outer = FeatureGraphProgram.normalizeLoopWinding(rawOuter, true);

    final edgeIds = HxonSheetGeometry.orientedEdgeIds(prof.outerEdgeIds, outer.length, wasCw);

    final placement = side == SheetSideKind.SheetSideB ? prof.plane.offsetAlongNormal(thickness) : prof.plane;
    final wall1:LoweredSheetWall = {
      id: 1,
      outer: outer,
      edgeIds: edgeIds,
      holes: [for (h in prof.holes) FeatureGraphProgram.normalizeLoopWinding(h, false)]
    };
    final model:LoweredSheetModel = {
      placement: placement,
      materialId: materialId,
      thickness: thickness,
      explicitKFactor: kFactorOpt,
      baseBendRadius: baseBendRadOpt,
      explicitBendDeduction: bendDedOpt,
      walls: [wall1],
      bends: [],
      cuts: [],
      nextWallId: 2,
      nextBendId: 1
    };

    HxonSheetEmitter.emitWallExtrude(state, wall1, placement, thickness, featId);
    state.sheetMetaById.set(featId, model);
    HxonSheetEmitter.registerSheetBoxMeta(state, featId);
    return true;
  }

  public static function lowerSheetFlange(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);

    final edgeId = HxonLowererValues.resolveText(eval, '$prefix.edge_id', "");
    if (edgeId == "") return false;

    final dimLength = HxonLowererValues.resolveOptNum(eval, '$prefix.length');
    if (dimLength == null || !Math.isFinite(dimLength) || dimLength <= 0.0) return false;

    final angleDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.angle', 90.0);
    if (!Math.isFinite(angleDeg) || Math.abs(angleDeg) <= 1e-6 || Math.abs(angleDeg) >= 360.0) return false;
    final angleRad = angleDeg * (Math.PI / 180.0);

    final radiusOpt = node.field("radius") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius') : null;
    final bendRadiusOpt = node.field("bend_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_radius')
      : null;
    if ((node.field("radius") != null && radiusOpt == null)
      || (node.field("bend_radius") != null && bendRadiusOpt == null)) {
      return false;
    }
    if (radiusOpt != null && bendRadiusOpt != null && Math.abs(radiusOpt - bendRadiusOpt) > 1e-6) return false;
    final overrideRad = radiusOpt ?? bendRadiusOpt;

    final innerRadius = switch PartFeatureSemantics.sheetDefaultBendRadius(srcModel.materialId, srcModel.thickness,
      overrideRad, srcModel.baseBendRadius) {
        case Ok(r): r;
        case Err(_): return false;
      };
    final kFactor = switch PartFeatureSemantics.sheetMaterialKFactor(srcModel.materialId, innerRadius,
      srcModel.thickness, srcModel.explicitKFactor) {
        case Ok(k): k;
        case Err(_): return false;
      };

    final lengthSpec = switch PartFeatureSemantics.parseSheetLengthSpec(HxonLowererValues.resolveText(eval,
      '$prefix.length_spec', "leg")) {
        case Ok(s): s;
        case Err(_): return false;
      };
    final position = switch PartFeatureSemantics.parseSheetFlangePosition(HxonLowererValues.resolveText(eval,
      '$prefix.position', "bend-outside")) {
        case Ok(p): p;
        case Err(_): return false;
      };
    final offset = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
    final gap1 = HxonLowererValues.resolveNum(eval, '$prefix.gap1', 0.0);
    final gap2 = HxonLowererValues.resolveNum(eval, '$prefix.gap2', 0.0);
    final extend1 = HxonLowererValues.resolveNum(eval, '$prefix.extend1', 0.0);
    final extend2 = HxonLowererValues.resolveNum(eval, '$prefix.extend2', 0.0);
    if (!Math.isFinite(offset) || !Math.isFinite(gap1) || !Math.isFinite(gap2)
      || !Math.isFinite(extend1) || !Math.isFinite(extend2)
      || gap1 < 0.0 || gap2 < 0.0 || extend1 < 0.0 || extend2 < 0.0) {
      return false;
    }

    final relief = switch PartFeatureSemantics.parseSheetReliefKind(HxonLowererValues.resolveText(eval,
      '$prefix.relief', "none")) {
        case Ok(r): r;
        case Err(_): return false;
      };
    final reliefWidth = HxonLowererValues.resolveNum(eval, '$prefix.relief_width', 0.0);
    final reliefDepth = HxonLowererValues.resolveNum(eval, '$prefix.relief_depth', 0.0);
    if (!Math.isFinite(reliefWidth) || !Math.isFinite(reliefDepth) || reliefWidth < 0.0 || reliefDepth < 0.0) {
      return false;
    }

    final leg = switch PartFeatureSemantics.sheetFlangeLeg(dimLength, lengthSpec, srcModel.thickness, innerRadius,
      angleRad) {
        case Ok(l): l;
        case Err(_): return false;
      };
    final shift = switch PartFeatureSemantics.sheetFlangePositionShift(position, srcModel.thickness, innerRadius,
      angleRad, offset) {
        case Ok(s): s;
        case Err(_): return false;
      };

    final bendDedOpt = node.field("bend_deduction") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_deduction')
      : srcModel.explicitBendDeduction;
    if (node.field("bend_deduction") != null && (bendDedOpt == null || !Math.isFinite(bendDedOpt)
      || bendDedOpt < 0.0)) {
      return false;
    }
    if (bendDedOpt != null && Math.abs(angleRad) <= 179.0 * Math.PI / 180.0
      && PartFeatureSemantics.sheetBendAllowanceFromDeduction(srcModel.thickness, innerRadius, angleRad,
      bendDedOpt).isErr()) {
      return false;
    }

    return HxonSheetEmitter.appendFlangeToModel(state, srcModel, {
      sourceId: sourceId,
      featId: featId,
      wallId: wallId,
      edgeId: edgeId,
      leg: leg,
      angleRad: angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: bendDedOpt,
      shift: shift,
      gap1: gap1,
      gap2: gap2,
      extend1: extend1,
      extend2: extend2,
      relief: relief,
      reliefWidth: reliefWidth,
      reliefDepth: reliefDepth
    });
  }

  public static function lowerSheetHem(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);

    final edgeId = HxonLowererValues.resolveText(eval, '$prefix.edge_id', "");
    if (edgeId == "") return false;

    final hemTypeRaw = node.field("style") != null
      ? HxonLowererValues.resolveText(eval, '$prefix.style', "closed")
      : HxonLowererValues.resolveText(eval, '$prefix.type', "closed");
    final hemType = hemTypeRaw.trim().toLowerCase();
    final hemLength = HxonLowererValues.resolveOptNum(eval, '$prefix.length');
    final hemGap = HxonLowererValues.resolveNum(eval, '$prefix.gap', 0.0);
    final radiusOpt = node.field("radius") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius') : null;
    if (hemLength == null || !Math.isFinite(hemLength) || hemLength <= 0.0 || !Math.isFinite(hemGap)
      || hemGap < 0.0) {
      return false;
    }
    final parsedSide = switch PartFeatureSemantics.parseSheetSide(HxonLowererValues.resolveText(eval, '$prefix.side',
      "A")) {
        case Ok(s): s;
        case Err(_): return false;
      };
    final flip = node.field("flip") != null && HxonLowererValues.resolveBool(eval, '$prefix.flip', false);
    final side = if (flip) {
      parsedSide == SheetSideKind.SheetSideA ? SheetSideKind.SheetSideB : SheetSideKind.SheetSideA;
    } else {
      parsedSide;
    };
    final sign = side == SheetSideKind.SheetSideA ? 1.0 : -1.0;

    final innerRadius:Float = switch hemType {
      case "open":
        if (hemGap <= 1e-6) return false;
        hemGap * 0.5;
      case "closed":
        // Keep a tiny physical bend radius for watertight manifold revolution.
        Math.max(0.05, radiusOpt ?? 0.05);
      case "teardrop":
        final bulb = switch PartFeatureSemantics.sheetDefaultBendRadius(srcModel.materialId, srcModel.thickness,
          radiusOpt, srcModel.baseBendRadius) {
            case Ok(r): r;
            case Err(_): return false;
          };
        Math.max(0.1, bulb);
      default:
        return false;
    };
    final angleRad = sign * Math.PI;
    final kFactor = switch PartFeatureSemantics.sheetMaterialKFactor(srcModel.materialId, innerRadius,
      srcModel.thickness, srcModel.explicitKFactor) {
        case Ok(k): k;
        case Err(_): return false;
      };

    return HxonSheetEmitter.appendFlangeToModel(state, srcModel, HxonSheetEmitter.plainBendSpec({
      sourceId: sourceId,
      featId: featId,
      wallId: wallId,
      edgeId: edgeId
    }, hemLength, angleRad, innerRadius, kFactor, null));
  }

  /**
   * Lower a Z-stepped double-bend `sheetJog` into two opposite bends (`+angle` riser then `-angle` return flange)
   * with exact vertical step kinematics from `PartFeatureSemantics.computeSheetJogGeometry`.
   */
  public static function lowerSheetJog(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);

    final edgeId = HxonLowererValues.resolveText(eval, '$prefix.edge_id', "");
    if (edgeId == "") return false;

    final offset = HxonLowererValues.resolveOptNum(eval, '$prefix.offset');
    if (offset == null || !Math.isFinite(offset) || offset <= 1e-6) return false;

    final heightOpt = node.field("height") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.height') : null;
    final lengthOpt = node.field("length") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.length') : null;
    final returnLeg = heightOpt ?? lengthOpt ?? 0.0;
    if (!Math.isFinite(returnLeg) || returnLeg <= 1e-6) return false;

    final angleDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.angle', 90.0);
    if (!Math.isFinite(angleDeg) || Math.abs(angleDeg) <= 1e-4 || Math.abs(angleDeg) > 90.0 + 1e-4) return false;
    final angleRad = angleDeg * (Math.PI / 180.0);

    final radiusOpt = node.field("radius") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius') : null;
    final bendRadiusOpt = node.field("bend_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_radius')
      : null;
    final overrideRad = radiusOpt ?? bendRadiusOpt;
    final innerRadius = switch PartFeatureSemantics.sheetDefaultBendRadius(srcModel.materialId, srcModel.thickness,
      overrideRad, srcModel.baseBendRadius) {
        case Ok(r): r;
        case Err(_): return false;
      };
    final kFactor = switch PartFeatureSemantics.sheetMaterialKFactor(srcModel.materialId, innerRadius,
      srcModel.thickness, srcModel.explicitKFactor) {
        case Ok(k): k;
        case Err(_): return false;
      };
    final bendDedOpt = node.field("bend_deduction") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bend_deduction')
      : srcModel.explicitBendDeduction;

    final side = switch PartFeatureSemantics.parseSheetSide(HxonLowererValues.resolveText(eval, '$prefix.side', "A")) {
      case Ok(s): s;
      case Err(_): return false;
    };
    final sign = side == SheetSideKind.SheetSideA ? 1.0 : -1.0;

    final jog = switch PartFeatureSemantics.computeSheetJogGeometry(offset, angleRad, innerRadius, srcModel.thickness,
      kFactor, bendDedOpt) {
        case Ok(j): j;
        case Err(_): return false;
      };

    final step1Id = featId + "__jog1";
    final ok1 = HxonSheetEmitter.appendFlangeToModel(state, srcModel, HxonSheetEmitter.plainBendSpec({
      sourceId: sourceId,
      featId: step1Id,
      wallId: wallId,
      edgeId: edgeId
    }, jog.riserLeg, sign * jog.angleRad, innerRadius, kFactor, bendDedOpt));
    if (!ok1) return false;
    final midModel = state.sheetMetaById.get(step1Id);
    if (midModel == null) return false;
    final riserWallId = srcModel.nextWallId;
    return HxonSheetEmitter.appendFlangeToModel(state, midModel, HxonSheetEmitter.plainBendSpec({
      sourceId: step1Id,
      featId: featId,
      wallId: riserWallId,
      edgeId: "flange:tip"
    }, returnLeg, -sign * jog.angleRad, innerRadius, kFactor, bendDedOpt));
  }

  /**
   * Lower a `sheetCorner` relief cutout (circular, rectangular, or obround) at the bend/corner
   * intersection on the specified wall of a `LoweredSheetModel`.
   */
  public static function lowerSheetCorner(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.first_wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);
    final edge1 = HxonLowererValues.resolveText(eval, '$prefix.first_edge', "");
    final edge2 = HxonLowererValues.resolveText(eval, '$prefix.second_edge', "");
    if (edge1 == "" || edge2 == "") return false;

    final relief = switch PartFeatureSemantics.parseSheetReliefKind(HxonLowererValues.resolveText(eval,
      '$prefix.relief', "round")) {
        case Ok(r): r;
        case Err(_): return false;
      };
    final reliefSize = HxonLowererValues.resolveNum(eval, '$prefix.relief_size', 0.0);
    if (!Math.isFinite(reliefSize) || reliefSize < 0.0) return false;

    final targetWallIdx = HxonSheetGeometry.findWallIndex(srcModel.walls, wallId);
    if (targetWallIdx < 0) return false;
    final wall = srcModel.walls[targetWallIdx];
    final e1Idx = HxonSheetGeometry.findEdgeIndex(wall.edgeIds, edge1);
    final e2Idx = HxonSheetGeometry.findEdgeIndex(wall.edgeIds, edge2);
    if (e1Idx < 0) return false;

    final n = wall.outer.length;
    final cornerPt:LoweredPoint2D = if (e2Idx >= 0 && (e1Idx + 1) % n == e2Idx) {
      wall.outer[e2Idx];
    } else if (e2Idx >= 0 && (e2Idx + 1) % n == e1Idx) {
      wall.outer[e1Idx];
    } else {
      wall.outer[(e1Idx + 1) % n];
    };

    if (relief == SheetReliefKind.SheetReliefNone || reliefSize <= 1e-6) {
      // No geometric notch needed; pass through cleanly and retain sheet metadata.
      final frames = HxonSheetGeometry.evaluateFoldedFrames(srcModel);
      if (frames == null) return false;
      if (!HxonSheetEmitter.emitFullSheetSolid(state, srcModel, frames, featId)) return false;
      state.consumed.set(sourceId, true);
      state.sheetMetaById.set(featId, srcModel);
      HxonSheetEmitter.registerSheetBoxMeta(state, featId);
      return true;
    }

    final cutout = HxonSheetGeometry.buildCornerReliefLoop(cornerPt, relief, reliefSize);
    final frames = HxonSheetGeometry.evaluateFoldedFrames(srcModel);
    if (frames == null) return false;
    final wallFrame = frames.wallFrames.get(wallId);
    if (wallFrame == null) return false;

    final cutRec:LoweredSheetCutRecord = {wallId: wallId, outer: cutout, holes: []};
    HxonSheetEmitter.appendSheetCut(state, srcModel, cutRec, wallFrame, sourceId, featId, featId + "__relief");
    return true;
  }

  /** Compute pure-data DIN 6935 / neutral-axis bend table entries for every bend in `model`. */
  public static function computeBendTable(model:LoweredSheetModel):Array<SheetBendTableEntry> {
    final rows:Array<SheetBendTableEntry> = [];
    for (b in model.bends) {
      final metrics = switch PartFeatureSemantics.resolveSheetBendAllowance(model.thickness, b.innerRadius,
        b.angleRad, b.kFactor, b.bendDeduction) {
          case Ok(m): m;
          case Err(_): continue;
        };
      rows.push({
        id: b.id,
        wallA: b.wallA,
        wallB: b.wallB,
        angleDeg: b.angleRad * (180.0 / Math.PI),
        innerRadius: b.innerRadius,
        kFactor: b.kFactor,
        bendAllowance: metrics.allowance,
        outsideSetback: metrics.outsideSetback,
        insideSetback: metrics.insideSetback,
        bendDeduction: metrics.deduction,
        deductionOverridden: b.bendDeduction != null
      });
    }
    return rows;
  }

  public static function lowerSheetCut(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final profKey = HxonLowererValues.fieldRefId(node, "profile");
    final prof = profKey != null ? state.profileOf(profKey) : null;
    if (prof == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);

    final frames = HxonSheetGeometry.evaluateFoldedFrames(srcModel);
    if (frames == null) return false;
    final wallFrame = frames.wallFrames.get(wallId);
    if (wallFrame == null) return false;

    final profPlane = prof.plane;
    final dotN = profPlane.nx * wallFrame.nx + profPlane.ny * wallFrame.ny + profPlane.nz * wallFrame.nz;
    if (Math.abs(dotN) < 1.0 - 1e-6) return false;

    final outerWorldPts = HxonSketchLowerer.resolveProfileOuterPoints(prof);
    if (!HxonSketchLowerer.isValidSimpleLoop(outerWorldPts)) return false;

    final mappedOuter = FeatureGraphProgram.normalizeLoopWinding([
      for (pt in outerWorldPts) HxonSheetGeometry.projectPointBetweenPlanes(pt, profPlane, wallFrame)
    ], true);
    final mappedHoles = [
      for (h in prof.holes)
        FeatureGraphProgram.normalizeLoopWinding([for (pt in h) HxonSheetGeometry.projectPointBetweenPlanes(pt,
        profPlane, wallFrame)],
        false)
    ];

    final cutRec:LoweredSheetCutRecord = {
      wallId: wallId,
      outer: mappedOuter,
      holes: mappedHoles
    };
    HxonSheetEmitter.appendSheetCut(state, srcModel, cutRec, wallFrame, sourceId, featId, featId + "__cuttool");
    return true;
  }
}
