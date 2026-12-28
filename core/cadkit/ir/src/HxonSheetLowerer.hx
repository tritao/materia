package cadkit.ir;

import cadkit.ir.FeatureGraphCurveOps.Vec3;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.LoweredPoint2D;
import cadkit.ir.HxonFeatureLowerer.HxonLowererState;
import cadkit.ir.PartFeatureSemantics.SheetReliefKind;
import cadkit.ir.PartFeatureSemantics.SheetSideKind;
import componentkit.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Value;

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

/** Cohesive flange/hem/jog attachment inputs passed to `HxonSheetLowerer.appendFlangeToModel`. */
private typedef SheetFlangeAppendSpec = {
  sourceId:String,
  featId:String,
  wallId:Int,
  edgeId:String,
  leg:Float,
  angleRad:Float,
  innerRadius:Float,
  kFactor:Float,
  bendDeduction:Null<Float>,
  shift:Float,
  gap1:Float,
  gap2:Float,
  extend1:Float,
  extend2:Float,
  relief:SheetReliefKind,
  reliefWidth:Float,
  reliefDepth:Float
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
    final prof = srcKey != null ? state.profileLookup.get(srcKey) : null;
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

    final rawEdgeIds = prof.outerEdgeIds;
    final edgeIds:Array<String> = if (rawEdgeIds != null && rawEdgeIds.length == outer.length) {
      if (wasCw) {
        final rev:Array<String> = [];
        var idx = rawEdgeIds.length - 1;
        while (idx >= 0) {
          final orig = idx == 0 ? (rawEdgeIds.length - 1) : (idx - 1);
          rev.push(rawEdgeIds[orig]);
          idx--;
        }
        rev;
      } else {
        rawEdgeIds.copy();
      }
    } else {
      [for (k in 0...outer.length) 'sketch:e$k'];
    };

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

    emitWallExtrude(state, wall1, placement, thickness, featId);
    state.sheetMetaById.set(featId, model);
    registerSheetBoxMeta(state, featId);
    return true;
  }

  public static function lowerSheetFlange(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.resolveRef(HxonLowererValues.fieldRefId(node, "source"));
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

    return appendFlangeToModel(state, srcModel, {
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
    final sourceId = state.resolveRef(HxonLowererValues.fieldRefId(node, "source"));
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

    return appendFlangeToModel(state, srcModel, {
      sourceId: sourceId,
      featId: featId,
      wallId: wallId,
      edgeId: edgeId,
      leg: hemLength,
      angleRad: angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: null,
      shift: 0.0,
      gap1: 0.0,
      gap2: 0.0,
      extend1: 0.0,
      extend2: 0.0,
      relief: SheetReliefKind.SheetReliefNone,
      reliefWidth: 0.0,
      reliefDepth: 0.0
    });
  }

  /**
   * Lower a Z-stepped double-bend `sheetJog` into two opposite bends (`+angle` riser then `-angle` return flange)
   * with exact vertical step kinematics from `PartFeatureSemantics.computeSheetJogGeometry`.
   */
  public static function lowerSheetJog(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.resolveRef(HxonLowererValues.fieldRefId(node, "source"));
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
    final ok1 = appendFlangeToModel(state, srcModel, {
      sourceId: sourceId,
      featId: step1Id,
      wallId: wallId,
      edgeId: edgeId,
      leg: jog.riserLeg,
      angleRad: sign * jog.angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: bendDedOpt,
      shift: 0.0,
      gap1: 0.0,
      gap2: 0.0,
      extend1: 0.0,
      extend2: 0.0,
      relief: SheetReliefKind.SheetReliefNone,
      reliefWidth: 0.0,
      reliefDepth: 0.0
    });
    if (!ok1) return false;
    final midModel = state.sheetMetaById.get(step1Id);
    if (midModel == null) return false;
    final riserWallId = srcModel.nextWallId;
    return appendFlangeToModel(state, midModel, {
      sourceId: step1Id,
      featId: featId,
      wallId: riserWallId,
      edgeId: "flange:tip",
      leg: returnLeg,
      angleRad: -sign * jog.angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: bendDedOpt,
      shift: 0.0,
      gap1: 0.0,
      gap2: 0.0,
      extend1: 0.0,
      extend2: 0.0,
      relief: SheetReliefKind.SheetReliefNone,
      reliefWidth: 0.0,
      reliefDepth: 0.0
    });
  }

  /**
   * Lower a `sheetCorner` relief cutout (circular, rectangular, or obround) at the bend/corner
   * intersection on the specified wall of a `LoweredSheetModel`.
   */
  public static function lowerSheetCorner(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.resolveRef(HxonLowererValues.fieldRefId(node, "source"));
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

    final targetWallIdx = findWallIndex(srcModel.walls, wallId);
    if (targetWallIdx < 0) return false;
    final wall = srcModel.walls[targetWallIdx];
    final e1Idx = findEdgeIndex(wall.edgeIds, edge1);
    final e2Idx = findEdgeIndex(wall.edgeIds, edge2);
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
      final frames = evaluateFoldedFrames(srcModel);
      if (frames == null) return false;
      if (!emitFullSheetSolid(state, srcModel, frames, featId)) return false;
      state.consumed.set(sourceId, true);
      state.sheetMetaById.set(featId, srcModel);
      registerSheetBoxMeta(state, featId);
      return true;
    }

    final cutout = buildCornerReliefLoop(cornerPt, relief, reliefSize);
    final frames = evaluateFoldedFrames(srcModel);
    if (frames == null) return false;
    final wallFrame = frames.wallFrames.get(wallId);
    if (wallFrame == null) return false;

    final cutRec:LoweredSheetCutRecord = {wallId: wallId, outer: cutout, holes: []};
    final nextCuts = srcModel.cuts.copy();
    nextCuts.push(cutRec);
    final nextModel:LoweredSheetModel = {
      placement: srcModel.placement,
      materialId: srcModel.materialId,
      thickness: srcModel.thickness,
      explicitKFactor: srcModel.explicitKFactor,
      baseBendRadius: srcModel.baseBendRadius,
      explicitBendDeduction: srcModel.explicitBendDeduction,
      walls: srcModel.walls.copy(),
      bends: srcModel.bends.copy(),
      cuts: nextCuts,
      nextWallId: srcModel.nextWallId,
      nextBendId: srcModel.nextBendId
    };

    final toolId = featId + "__relief";
    emitWallCutTool(state, cutRec, wallFrame, srcModel.thickness, toolId);
    state.loweredFeatures.push(BlueprintFeature(featId, "cut", [
      "first" => Text(sourceId),
      "second" => Text(toolId)
    ]));
    state.consumed.set(sourceId, true);
    state.consumed.set(toolId, true);
    state.sheetMetaById.set(featId, nextModel);
    registerSheetBoxMeta(state, featId);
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

  static function buildCornerReliefLoop(center:LoweredPoint2D, kind:SheetReliefKind,
      size:Float):Array<LoweredPoint2D> {
    final r = size * 0.5;
    return switch kind {
      case SheetReliefRectangular:
        [
          {x: center.x - r, y: center.y - r},
          {x: center.x + r, y: center.y - r},
          {x: center.x + r, y: center.y + r},
          {x: center.x - r, y: center.y + r}
        ];
      case SheetReliefObround:
        final segs = 12;
        final pts:Array<LoweredPoint2D> = [];
        for (i in 0...segs + 1) {
          final a = -Math.PI * 0.5 + Math.PI * (i / segs);
          pts.push({x: center.x + r * 0.5 + Math.cos(a) * r, y: center.y + Math.sin(a) * r});
        }
        for (i in 0...segs + 1) {
          final a = Math.PI * 0.5 + Math.PI * (i / segs);
          pts.push({x: center.x - r * 0.5 + Math.cos(a) * r, y: center.y + Math.sin(a) * r});
        }
        pts;
      case SheetReliefCircular, SheetReliefNone:
        final segs = 24;
        [for (i in 0...segs) {
          final a = 2.0 * Math.PI * (i / segs);
          {x: center.x + Math.cos(a) * r, y: center.y + Math.sin(a) * r};
        }];
    };
  }

  public static function lowerSheetCut(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.resolveRef(HxonLowererValues.fieldRefId(node, "source"));
    if (sourceId == null) return false;
    final srcModel = state.sheetMetaById.get(sourceId);
    if (srcModel == null) return false;

    final profKey = HxonLowererValues.fieldRefId(node, "profile");
    final prof = profKey != null ? state.profileLookup.get(profKey) : null;
    if (prof == null) return false;

    final wallFloat = HxonLowererValues.resolveNum(eval, '$prefix.wall', 1.0);
    if (!Math.isFinite(wallFloat) || Math.floor(wallFloat) != wallFloat || wallFloat < 1.0) return false;
    final wallId = Math.round(wallFloat);

    final frames = evaluateFoldedFrames(srcModel);
    if (frames == null) return false;
    final wallFrame = frames.wallFrames.get(wallId);
    if (wallFrame == null) return false;

    final profPlane = prof.plane;
    final dotN = profPlane.nx * wallFrame.nx + profPlane.ny * wallFrame.ny + profPlane.nz * wallFrame.nz;
    if (Math.abs(dotN) < 1.0 - 1e-6) return false;

    final outerWorldPts = HxonSketchLowerer.resolveProfileOuterPoints(prof);
    if (!HxonSketchLowerer.isValidSimpleLoop(outerWorldPts)) return false;

    final mappedOuter = FeatureGraphProgram.normalizeLoopWinding([
      for (pt in outerWorldPts) projectPointBetweenPlanes(pt, profPlane, wallFrame)
    ], true);
    final mappedHoles = [
      for (h in prof.holes)
        FeatureGraphProgram.normalizeLoopWinding([for (pt in h) projectPointBetweenPlanes(pt, profPlane, wallFrame)],
        false)
    ];

    final cutRec:LoweredSheetCutRecord = {
      wallId: wallId,
      outer: mappedOuter,
      holes: mappedHoles
    };
    final nextCuts = srcModel.cuts.copy();
    nextCuts.push(cutRec);
    final nextModel:LoweredSheetModel = {
      placement: srcModel.placement,
      materialId: srcModel.materialId,
      thickness: srcModel.thickness,
      explicitKFactor: srcModel.explicitKFactor,
      baseBendRadius: srcModel.baseBendRadius,
      explicitBendDeduction: srcModel.explicitBendDeduction,
      walls: srcModel.walls.copy(),
      bends: srcModel.bends.copy(),
      cuts: nextCuts,
      nextWallId: srcModel.nextWallId,
      nextBendId: srcModel.nextBendId
    };

    final toolId = featId + "__cuttool";
    emitWallCutTool(state, cutRec, wallFrame, srcModel.thickness, toolId);
    state.loweredFeatures.push(BlueprintFeature(featId, "cut", [
      "first" => Text(sourceId),
      "second" => Text(toolId)
    ]));
    state.consumed.set(sourceId, true);
    state.consumed.set(toolId, true);
    state.sheetMetaById.set(featId, nextModel);
    registerSheetBoxMeta(state, featId);
    return true;
  }

  static function appendFlangeToModel(state:HxonLowererState, srcModel:LoweredSheetModel,
      spec:SheetFlangeAppendSpec):Bool {
    final sourceId = spec.sourceId;
    final featId = spec.featId;
    final wallId = spec.wallId;
    final edgeId = spec.edgeId;
    final leg = spec.leg;
    final angleRad = spec.angleRad;
    final innerRadius = spec.innerRadius;
    final kFactor = spec.kFactor;
    final bendDeduction = spec.bendDeduction;
    final shift = spec.shift;
    final gap1 = spec.gap1;
    final gap2 = spec.gap2;
    final extend1 = spec.extend1;
    final extend2 = spec.extend2;
    final relief = spec.relief;
    final reliefWidth = spec.reliefWidth;
    final reliefDepth = spec.reliefDepth;
    final targetWallIdx = findWallIndex(srcModel.walls, wallId);
    if (targetWallIdx < 0) return false;
    final parentWall = srcModel.walls[targetWallIdx];
    final edgeIdx = findEdgeIndex(parentWall.edgeIds, edgeId);
    if (edgeIdx < 0) return false;

    final n = parentWall.outer.length;
    var updatedOuter = parentWall.outer.copy();
    var updatedEdgeIds = parentWall.edgeIds.copy();
    var parentModified = false;

    if (Math.abs(shift) > 1e-9) {
      final shifted = offsetPolygonEdge(updatedOuter, edgeIdx, shift);
      if (shifted == null) return false;
      updatedOuter = shifted;
      parentModified = true;
    }

    final a0 = updatedOuter[edgeIdx];
    final a1 = updatedOuter[(edgeIdx + 1) % n];
    final edx = a1.x - a0.x;
    final edy = a1.y - a0.y;
    final edgeLen = Math.sqrt(edx * edx + edy * edy);
    if (!Math.isFinite(edgeLen) || edgeLen <= 1e-6) return false;

    final reliefW = relief == SheetReliefKind.SheetReliefNone ? 0.0 : reliefWidth;
    final trim1 = gap1 + reliefW;
    final trim2 = gap2 + reliefW;
    if (trim1 + trim2 >= edgeLen - 1e-6) return false;

    final tx = edx / edgeLen;
    final ty = edy / edgeLen;
    final attachStart:LoweredPoint2D = {x: a0.x + tx * trim1, y: a0.y + ty * trim1};
    final attachEnd:LoweredPoint2D = {x: a1.x - tx * trim2, y: a1.y - ty * trim2};
    final attachLen = edgeLen - trim1 - trim2;
    if (attachLen <= 1e-6) return false;

    // Apply rectangular/obround bend-relief notches to the parent wall when authored.
    if (relief != SheetReliefKind.SheetReliefNone && reliefW > 1e-6 && reliefDepth > 1e-6) {
      // Inward normal for CCW polygon edge (tx, ty) is (-ty, tx).
      final inX = -ty;
      final inY = tx;
      final notchedOuter:Array<LoweredPoint2D> = [];
      final notchedIds:Array<String> = [];
      final origId = updatedEdgeIds[edgeIdx];
      for (i in 0...updatedOuter.length) {
        if (i != edgeIdx) {
          notchedOuter.push(updatedOuter[i]);
          notchedIds.push(updatedEdgeIds[i]);
        } else {
          notchedOuter.push(a0);
          if (gap1 > 1e-9) {
            notchedIds.push('$origId:gap:1');
            notchedOuter.push({x: a0.x + tx * gap1, y: a0.y + ty * gap1});
          }
          notchedIds.push('$origId:relief1:in');
          notchedOuter.push({x: a0.x + tx * gap1 + inX * reliefDepth, y: a0.y + ty * gap1 + inY * reliefDepth});
          notchedIds.push('$origId:relief1:bottom');
          notchedOuter.push({x: attachStart.x + inX * reliefDepth, y: attachStart.y + inY * reliefDepth});
          notchedIds.push('$origId:relief1:out');
          notchedOuter.push(attachStart);
          notchedIds.push(origId);
          notchedOuter.push(attachEnd);
          notchedIds.push('$origId:relief2:in');
          notchedOuter.push({x: attachEnd.x + inX * reliefDepth, y: attachEnd.y + inY * reliefDepth});
          notchedIds.push('$origId:relief2:bottom');
          notchedOuter.push({
            x: a1.x - tx * gap2 + inX * reliefDepth,
            y: a1.y - ty * gap2 + inY * reliefDepth
          });
          notchedIds.push('$origId:relief2:out');
          if (gap2 > 1e-9) {
            notchedOuter.push({x: a1.x - tx * gap2, y: a1.y - ty * gap2});
            notchedIds.push('$origId:gap:2');
          }
        }
      }
      updatedOuter = notchedOuter;
      updatedEdgeIds = notchedIds;
      parentModified = true;
    }

    final ext1 = extend1 + reliefW;
    final ext2 = extend2 + reliefW;
    final childPts:Array<LoweredPoint2D> = [
      {x: 0.0, y: -ext1},
      {x: leg, y: -ext1},
      {x: leg, y: attachLen + ext2},
      {x: 0.0, y: attachLen + ext2}
    ];
    final childIds:Array<String> = ["flange:start", "flange:tip", "flange:end"];
    if (ext2 > 1e-9) {
      childPts.push({x: 0.0, y: attachLen});
      childIds.push("flange:extend:2");
    }
    childIds.push("flange:join");
    if (ext1 > 1e-9) {
      childPts.push({x: 0.0, y: 0.0});
      childIds.push("flange:extend:1");
    }

    final newWallId = srcModel.nextWallId;
    final newBendId = srcModel.nextBendId;
    final newWall:LoweredSheetWall = {
      id: newWallId,
      outer: childPts,
      edgeIds: childIds,
      holes: []
    };
    final newBend:LoweredSheetBend = {
      id: newBendId,
      wallA: wallId,
      edgeAId: parentWall.edgeIds[edgeIdx],
      edgeAStart: attachStart,
      edgeAEnd: attachEnd,
      wallB: newWallId,
      edgeBId: "flange:join",
      edgeBStart: {x: 0.0, y: attachLen},
      edgeBEnd: {x: 0.0, y: 0.0},
      angleRad: angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: bendDeduction
    };

    final nextWalls = srcModel.walls.copy();
    nextWalls[targetWallIdx] = {
      id: parentWall.id,
      outer: updatedOuter,
      edgeIds: updatedEdgeIds,
      holes: parentWall.holes.copy()
    };
    nextWalls.push(newWall);
    final nextBends = srcModel.bends.copy();
    nextBends.push(newBend);

    final nextModel:LoweredSheetModel = {
      placement: srcModel.placement,
      materialId: srcModel.materialId,
      thickness: srcModel.thickness,
      explicitKFactor: srcModel.explicitKFactor,
      baseBendRadius: srcModel.baseBendRadius,
      explicitBendDeduction: srcModel.explicitBendDeduction,
      walls: nextWalls,
      bends: nextBends,
      cuts: srcModel.cuts.copy(),
      nextWallId: newWallId + 1,
      nextBendId: newBendId + 1
    };

    final frames = evaluateFoldedFrames(nextModel);
    if (frames == null) return false;

    if (!parentModified) {
      final bendFrame = frames.bendFrames.get(newBendId);
      final childFrame = frames.wallFrames.get(newWallId);
      if (bendFrame == null || childFrame == null) return false;
      final bendFeatId = featId + "__bend";
      final wallFeatId = featId + "__wall";
      final fuse1Id = featId + "__f1";
      emitBendRevolve(state, newBend, bendFrame, srcModel.thickness, bendFeatId);
      emitWallExtrude(state, newWall, childFrame, srcModel.thickness, wallFeatId);
      state.loweredFeatures.push(BlueprintFeature(fuse1Id, "fuse", [
        "first" => Text(sourceId),
        "second" => Text(bendFeatId)
      ]));
      state.loweredFeatures.push(BlueprintFeature(featId, "fuse", [
        "first" => Text(fuse1Id),
        "second" => Text(wallFeatId)
      ]));
      state.consumed.set(sourceId, true);
      state.consumed.set(bendFeatId, true);
      state.consumed.set(fuse1Id, true);
      state.consumed.set(wallFeatId, true);
    } else {
      if (!emitFullSheetSolid(state, nextModel, frames, featId)) return false;
      state.consumed.set(sourceId, true);
    }

    state.sheetMetaById.set(featId, nextModel);
    registerSheetBoxMeta(state, featId);
    return true;
  }

  static function emitFullSheetSolid(state:HxonLowererState, model:LoweredSheetModel,
      frames:{wallFrames:Map<Int, LoweredPlane3D>, bendFrames:Map<Int, LoweredPlane3D>}, featId:String):Bool {
    final pieces:Array<String> = [];
    for (w in model.walls) {
      final wf = frames.wallFrames.get(w.id);
      if (wf == null) return false;
      final pid = '${featId}__w${w.id}';
      emitWallExtrude(state, w, wf, model.thickness, pid);
      pieces.push(pid);
    }
    for (b in model.bends) {
      final bf = frames.bendFrames.get(b.id);
      if (bf == null) return false;
      final pid = '${featId}__b${b.id}';
      emitBendRevolve(state, b, bf, model.thickness, pid);
      pieces.push(pid);
    }
    if (pieces.length == 0) return false;

    final hasCuts = model.cuts.length > 0;
    var currentId = pieces[0];
    if (pieces.length == 1 && !hasCuts) {
      // Rename single piece directly by re-emitting? Better: emit directly when possible,
      // or use a zero-offset translate? No: wall count >= 2 whenever emitFullSheetSolid is called.
      final sole = state.loweredFeatures.pop();
      if (sole != null) state.loweredFeatures.push(BlueprintFeature(featId, sole.kind, sole.fields));
      return true;
    }

    for (i in 1...pieces.length) {
      final isFinal = !hasCuts && (i == pieces.length - 1);
      final nextId = isFinal ? featId : '${featId}__fuse_$i';
      state.loweredFeatures.push(BlueprintFeature(nextId, "fuse", [
        "first" => Text(currentId),
        "second" => Text(pieces[i])
      ]));
      state.consumed.set(currentId, true);
      state.consumed.set(pieces[i], true);
      currentId = nextId;
    }

    for (cIdx in 0...model.cuts.length) {
      final cutRec = model.cuts[cIdx];
      final wf = frames.wallFrames.get(cutRec.wallId);
      if (wf == null) return false;
      final toolId = '${featId}__cuttool_$cIdx';
      emitWallCutTool(state, cutRec, wf, model.thickness, toolId);
      final isFinal = cIdx == model.cuts.length - 1;
      final nextId = isFinal ? featId : '${featId}__cut_$cIdx';
      state.loweredFeatures.push(BlueprintFeature(nextId, "cut", [
        "first" => Text(currentId),
        "second" => Text(toolId)
      ]));
      state.consumed.set(currentId, true);
      state.consumed.set(toolId, true);
      currentId = nextId;
    }
    return true;
  }

  static function emitWallExtrude(state:HxonLowererState, wall:LoweredSheetWall, plane:LoweredPlane3D,
      thickness:Float, id:String):Void {
    final fields:Map<String, Value> = [
      "points" => HxonLowererValues.encodePoint2DList(wall.outer),
      "height" => Number(-thickness, "length"),
      "x" => Number(plane.ox, "length"),
      "y" => Number(plane.oy, "length"),
      "z" => Number(plane.oz, "length"),
      "xAxis" => List([Number(plane.xx, ""), Number(plane.xy, ""), Number(plane.xz, "")]),
      "axis" => List([Number(plane.nx, ""), Number(plane.ny, ""), Number(plane.nz, "")])
    ];
    if (wall.holes.length > 0) {
      fields.set("holes", List([for (h in wall.holes) HxonLowererValues.encodePoint2DList(h)]));
    }
    state.loweredFeatures.push(BlueprintFeature(id, "extrude", fields));
  }

  static function emitWallCutTool(state:HxonLowererState, cutRec:LoweredSheetCutRecord, plane:LoweredPlane3D,
      thickness:Float, id:String):Void {
    final margin = 0.5;
    final startPlane = plane.offsetAlongNormal(margin);
    final fields:Map<String, Value> = [
      "points" => HxonLowererValues.encodePoint2DList(cutRec.outer),
      "height" => Number(-(thickness + 2.0 * margin), "length"),
      "x" => Number(startPlane.ox, "length"),
      "y" => Number(startPlane.oy, "length"),
      "z" => Number(startPlane.oz, "length"),
      "xAxis" => List([Number(plane.xx, ""), Number(plane.xy, ""), Number(plane.xz, "")]),
      "axis" => List([Number(plane.nx, ""), Number(plane.ny, ""), Number(plane.nz, "")])
    ];
    if (cutRec.holes.length > 0) {
      fields.set("holes", List([for (h in cutRec.holes) HxonLowererValues.encodePoint2DList(h)]));
    }
    state.loweredFeatures.push(BlueprintFeature(id, "extrude", fields));
  }

  /**
   * Emit the exact cylindrical bend sector as a FeatureGraph `REVOLVE` op matching
   * `cadkit.sheetmetal.BendZone` / `SheetSolid.bendSolid` to 15 decimal places.
   */
  static function emitBendRevolve(state:HxonLowererState, bend:LoweredSheetBend, bendFrame:LoweredPlane3D,
      thickness:Float, id:String):Void {
    final edx = bend.edgeAEnd.x - bend.edgeAStart.x;
    final edy = bend.edgeAEnd.y - bend.edgeAStart.y;
    final width = Math.sqrt(edx * edx + edy * edy);
    final rInner = bend.innerRadius;
    final rOuter = rInner + thickness;
    final absDeg = Math.abs(bend.angleRad) * (180.0 / Math.PI);

    final axisOrigin:Vec3 = if (bend.angleRad > 0.0) {
      {
        x: bendFrame.ox + bendFrame.nx * rInner,
        y: bendFrame.oy + bendFrame.ny * rInner,
        z: bendFrame.oz + bendFrame.nz * rInner
      };
    } else {
      {
        x: bendFrame.ox - bendFrame.nx * rOuter,
        y: bendFrame.oy - bendFrame.ny * rOuter,
        z: bendFrame.oz - bendFrame.nz * rOuter
      };
    };

    final revolveAxis:Vec3 = bend.angleRad > 0.0
      ? {x: -bendFrame.yx, y: -bendFrame.yy, z: -bendFrame.yz}
      : {x: bendFrame.yx, y: bendFrame.yy, z: bendFrame.yz};

    final radialAxis:Vec3 = bend.angleRad > 0.0
      ? {x: -bendFrame.nx, y: -bendFrame.ny, z: -bendFrame.nz}
      : {x: bendFrame.nx, y: bendFrame.ny, z: bendFrame.nz};

    final meridian:Array<LoweredPoint2D> = bend.angleRad > 0.0
      ? [{x: rInner, y: -width}, {x: rOuter, y: -width}, {x: rOuter, y: 0.0}, {x: rInner, y: 0.0}]
      : [{x: rInner, y: 0.0}, {x: rOuter, y: 0.0}, {x: rOuter, y: width}, {x: rInner, y: width}];

    state.loweredFeatures.push(BlueprintFeature(id, "revolve", [
      "points" => HxonLowererValues.encodePoint2DList(meridian),
      "angle" => Number(absDeg, ""),
      "x" => Number(axisOrigin.x, "length"),
      "y" => Number(axisOrigin.y, "length"),
      "z" => Number(axisOrigin.z, "length"),
      "axis" => List([Number(revolveAxis.x, ""), Number(revolveAxis.y, ""), Number(revolveAxis.z, "")]),
      "xAxis" => List([Number(radialAxis.x, ""), Number(radialAxis.y, ""), Number(radialAxis.z, "")])
    ]));
  }

  static function registerSheetBoxMeta(state:HxonLowererState, featId:String):Void {
    final bounds = state.estimateTargetBounds(featId);
    if (bounds == null) return;
    if (bounds.maxX > bounds.minX + 1e-6 && bounds.maxY > bounds.minY + 1e-6 && bounds.maxZ > bounds.minZ + 1e-6) {
      state.boxMetaById.set(featId, {
        xmin: bounds.minX,
        xmax: bounds.maxX,
        ymin: bounds.minY,
        ymax: bounds.maxY,
        zmin: bounds.minZ,
        zmax: bounds.maxZ,
        faceHoles: Map()
      });
    }
  }

  /** BFS evaluation of all folded wall and bend 3D frames, mirroring `cadkit.sheetmetal.Sheet.evaluate`. */
  static function evaluateFoldedFrames(model:LoweredSheetModel):Null<{
    wallFrames:Map<Int, LoweredPlane3D>,
    bendFrames:Map<Int, LoweredPlane3D>
  }> {
    if (model.walls.length == 0) return null;
    final wallFrames = Map<Int, LoweredPlane3D>();
    final rootId = model.walls[0].id;
    wallFrames.set(rootId, model.placement);

    final queue:Array<Int> = [rootId];
    var cursor = 0;
    while (cursor < queue.length) {
      final id = queue[cursor++];
      final parent = wallFrames.get(id);
      if (parent == null) return null;
      for (b in model.bends) {
        if (b.wallA != id && b.wallB != id) continue;
        final other = b.wallA == id ? b.wallB : b.wallA;
        if (wallFrames.exists(other)) continue;
        final step = bendRelativeFrame(b, model.thickness);
        if (step == null) return null;
        final nextFrame = composePlanes(parent, b.wallA == id ? step : invertPlane(step));
        wallFrames.set(other, nextFrame);
        queue.push(other);
      }
    }

    final bendFrames = Map<Int, LoweredPlane3D>();
    for (b in model.bends) {
      final wfA = wallFrames.get(b.wallA);
      if (wfA == null) return null;
      final localEdge = edgeLocalFrame(b.edgeAStart, b.edgeAEnd, false);
      if (localEdge == null) return null;
      bendFrames.set(b.id, composePlanes(wfA, localEdge));
    }
    return {wallFrames: wallFrames, bendFrames: bendFrames};
  }

  static function bendRelativeFrame(b:LoweredSheetBend, thickness:Float):Null<LoweredPlane3D> {
    final kin = switch PartFeatureSemantics.computeSheetBendKinematics(thickness, b.innerRadius, b.angleRad,
      b.kFactor) {
        case Ok(k): k;
        case Err(_): return null;
      };
    final frameA = edgeLocalFrame(b.edgeAStart, b.edgeAEnd, false);
    final frameB = edgeLocalFrame(b.edgeBStart, b.edgeBEnd, true);
    if (frameA == null || frameB == null) return null;
    final endLocal = LoweredPlane3D.fromOriginXNormal({x: kin.endLocalX, y: 0.0, z: kin.endLocalZ},
      {x: kin.endXAxisX, y: 0.0, z: kin.endXAxisZ},
      {x: kin.endZAxisX, y: 0.0, z: kin.endZAxisZ});
    return composePlanes(composePlanes(frameA, endLocal), invertPlane(frameB));
  }

  /** Outward X, edge tangent Y, Side-A normal Z (exact match with `Sheet.edgeFrame`). */
  static function edgeLocalFrame(start:LoweredPoint2D, end:LoweredPoint2D, isChild:Bool):Null<LoweredPlane3D> {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (!Math.isFinite(len) || len <= 1e-12) return null;
    final tx = dx / len;
    final ty = dy / len;
    final ox = isChild ? end.x : start.x;
    final oy = isChild ? end.y : start.y;
    // outward = tangent × Z = (ty, -tx, 0)
    final xx = isChild ? -ty : ty;
    final xy = isChild ? tx : -tx;
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: 0.0}, {x: xx, y: xy, z: 0.0},
      {x: 0.0, y: 0.0, z: 1.0});
  }

  static function composePlanes(parent:LoweredPlane3D, local:LoweredPlane3D):LoweredPlane3D {
    final ox = parent.ox + parent.xx * local.ox + parent.yx * local.oy + parent.nx * local.oz;
    final oy = parent.oy + parent.xy * local.ox + parent.yy * local.oy + parent.ny * local.oz;
    final oz = parent.oz + parent.xz * local.ox + parent.yz * local.oy + parent.nz * local.oz;
    final xx = parent.xx * local.xx + parent.yx * local.xy + parent.nx * local.xz;
    final xy = parent.xy * local.xx + parent.yy * local.xy + parent.ny * local.xz;
    final xz = parent.xz * local.xx + parent.yz * local.xy + parent.nz * local.xz;
    final nx = parent.xx * local.nx + parent.yx * local.ny + parent.nx * local.nz;
    final ny = parent.xy * local.nx + parent.yy * local.ny + parent.ny * local.nz;
    final nz = parent.xz * local.nx + parent.yz * local.ny + parent.nz * local.nz;
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: oz}, {x: xx, y: xy, z: xz}, {x: nx, y: ny, z: nz});
  }

  static function invertPlane(p:LoweredPlane3D):LoweredPlane3D {
    // R^T columns are rows of R; origin' = -R^T * origin.
    final ox = -(p.xx * p.ox + p.xy * p.oy + p.xz * p.oz);
    final oy = -(p.yx * p.ox + p.yy * p.oy + p.yz * p.oz);
    final oz = -(p.nx * p.ox + p.ny * p.oy + p.nz * p.oz);
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: oz}, {x: p.xx, y: p.yx, z: p.nx},
      {x: p.xz, y: p.yz, z: p.nz});
  }

  static function projectPointBetweenPlanes(pt:LoweredPoint2D, src:LoweredPlane3D,
      dst:LoweredPlane3D):LoweredPoint2D {
    final wx = src.ox + src.xx * pt.x + src.yx * pt.y;
    final wy = src.oy + src.xy * pt.x + src.yy * pt.y;
    final wz = src.oz + src.xz * pt.x + src.yz * pt.y;
    final rx = wx - dst.ox;
    final ry = wy - dst.oy;
    final rz = wz - dst.oz;
    return {
      x: rx * dst.xx + ry * dst.xy + rz * dst.xz,
      y: rx * dst.yx + ry * dst.yy + rz * dst.yz
    };
  }

  static function findWallIndex(walls:Array<LoweredSheetWall>, wallId:Int):Int {
    for (i in 0...walls.length) {
      if (walls[i].id == wallId) return i;
    }
    return -1;
  }

  static function findEdgeIndex(edgeIds:Array<String>, edgeId:String):Int {
    for (i in 0...edgeIds.length) {
      if (edgeIds[i] == edgeId) return i;
    }
    final prefixed = "sketch:" + edgeId;
    for (i in 0...edgeIds.length) {
      if (edgeIds[i] == prefixed) return i;
    }
    return -1;
  }

  /** Offset a single straight edge `edgeIdx` of a CCW polygon outward by `shift` and re-intersect neighbors. */
  static function offsetPolygonEdge(pts:Array<LoweredPoint2D>, edgeIdx:Int, shift:Float):Null<Array<LoweredPoint2D>> {
    final n = pts.length;
    if (n < 3) return null;
    final prevIdx = (edgeIdx - 1 + n) % n;
    final nextIdx = (edgeIdx + 1) % n;
    final next2Idx = (edgeIdx + 2) % n;

    final p0 = pts[edgeIdx];
    final p1 = pts[nextIdx];
    final dx = p1.x - p0.x;
    final dy = p1.y - p0.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len <= 1e-12) return null;
    // Outward normal for CCW edge: (dy/len, -dx/len).
    final nx = dy / len;
    final ny = -dx / len;
    final s0:LoweredPoint2D = {x: p0.x + nx * shift, y: p0.y + ny * shift};
    final s1:LoweredPoint2D = {x: p1.x + nx * shift, y: p1.y + ny * shift};

    final newStart = intersectLines2D(pts[prevIdx], p0, s0, s1);
    final newEnd = intersectLines2D(s0, s1, p1, pts[next2Idx]);
    if (newStart == null || newEnd == null) return null;

    final out = pts.copy();
    out[edgeIdx] = newStart;
    out[nextIdx] = newEnd;
    return HxonSketchLowerer.isValidSimpleLoop(out) ? out : null;
  }

  static function intersectLines2D(a0:LoweredPoint2D, a1:LoweredPoint2D, b0:LoweredPoint2D,
      b1:LoweredPoint2D):Null<LoweredPoint2D> {
    final dax = a1.x - a0.x;
    final day = a1.y - a0.y;
    final dbx = b1.x - b0.x;
    final dby = b1.y - b0.y;
    final denom = dax * dby - day * dbx;
    if (Math.abs(denom) <= 1e-12) return null;
    final t = ((b0.x - a0.x) * dby - (b0.y - a0.y) * dbx) / denom;
    final ix = a0.x + t * dax;
    final iy = a0.y + t * day;
    return (Math.isFinite(ix) && Math.isFinite(iy)) ? {x: ix, y: iy} : null;
  }
}
