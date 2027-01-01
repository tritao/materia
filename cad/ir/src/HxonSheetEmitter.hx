package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetBend;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetCutRecord;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetModel;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetWall;
import materia.cad.ir.PartFeatureSemantics.SheetReliefKind;
import materia.component.Blueprint.BlueprintFeature;
import std.expression.Value;

/** Cohesive flange/hem/jog attachment inputs passed to `HxonSheetEmitter.appendFlangeToModel`. */
internal typedef SheetFlangeAppendSpec = {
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

/** The feature a bend attaches to, the feature it makes, and the wall edge it attaches at. */
internal typedef SheetBendAttachment = {
  sourceId:String,
  featId:String,
  wallId:Int,
  edgeId:String
}

/** Writes the walls, bends and cuts of a sheet model as `FeatureGraph` features. */
internal class HxonSheetEmitter {
  /** A bend with no position shift, edge gaps, extensions or relief, as hems and jogs attach. */
  public static function plainBendSpec(at:SheetBendAttachment, leg:Float, angleRad:Float, innerRadius:Float,
      kFactor:Float, bendDeduction:Null<Float>):SheetFlangeAppendSpec {
    return {
      sourceId: at.sourceId,
      featId: at.featId,
      wallId: at.wallId,
      edgeId: at.edgeId,
      leg: leg,
      angleRad: angleRad,
      innerRadius: innerRadius,
      kFactor: kFactor,
      bendDeduction: bendDeduction,
      shift: 0.0,
      gap1: 0.0,
      gap2: 0.0,
      extend1: 0.0,
      extend2: 0.0,
      relief: SheetReliefKind.SheetReliefNone,
      reliefWidth: 0.0,
      reliefDepth: 0.0
    };
  }

  /** Record `cutRec` on `srcModel` and subtract its tool `toolId` from the solid `sourceId`, as feature `featId`. */
  public static function appendSheetCut(state:HxonLowererState, srcModel:LoweredSheetModel,
      cutRec:LoweredSheetCutRecord, wallFrame:LoweredPlane3D, sourceId:String, featId:String, toolId:String):Void {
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

    emitWallCutTool(state, cutRec, wallFrame, srcModel.thickness, toolId);
    state.loweredFeatures.push(BlueprintFeature(featId, "cut", [
      "first" => Text(sourceId),
      "second" => Text(toolId)
    ]));
    state.consumed.set(sourceId, true);
    state.consumed.set(toolId, true);
    state.sheetMetaById.set(featId, nextModel);
    registerSheetBoxMeta(state, featId);
  }

  public static function appendFlangeToModel(state:HxonLowererState, srcModel:LoweredSheetModel,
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
    final targetWallIdx = HxonSheetGeometry.findWallIndex(srcModel.walls, wallId);
    if (targetWallIdx < 0) return false;
    final parentWall = srcModel.walls[targetWallIdx];
    final edgeIdx = HxonSheetGeometry.findEdgeIndex(parentWall.edgeIds, edgeId);
    if (edgeIdx < 0) return false;

    final n = parentWall.outer.length;
    var updatedOuter = parentWall.outer.copy();
    var updatedEdgeIds = parentWall.edgeIds.copy();
    var parentModified = false;

    if (Math.abs(shift) > 1e-9) {
      final shifted = HxonSheetGeometry.offsetPolygonEdge(updatedOuter, edgeIdx, shift);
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

    final frames = HxonSheetGeometry.evaluateFoldedFrames(nextModel);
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

  public static function emitFullSheetSolid(state:HxonLowererState, model:LoweredSheetModel,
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

  public static function emitWallExtrude(state:HxonLowererState, wall:LoweredSheetWall, plane:LoweredPlane3D,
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
   * `materia.cad.sheetmetal.BendZone` / `SheetSolid.bendSolid` to 15 decimal places.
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

  public static function registerSheetBoxMeta(state:HxonLowererState, featId:String):Void {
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
}
