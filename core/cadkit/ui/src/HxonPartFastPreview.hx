package cadkit.ui;

import cadkit.Geometry;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.FeatureGraphLowerer.SolvedSketchProfile;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.PreparedManifoldGraph;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import cadkit.ui.FastPreviewController.LatestWinsAsyncWorker;
import spatialkit.LengthUnit;

private typedef FastTemplateSpec = {
  final draftId:String;
  final draftKind:String;
  final prepared:PreparedManifoldGraph;
  final toolOpIndex:Int;
  final isPrefixCache:Bool;
  final symmetric:Bool;
  final planeOrigin:Vector;
  final planeNormal:Vector;
  final nudge:Float;
  ?flangeX1Idx:Int,
  ?flangeX2Idx:Int,
  ?cachedAngleDeg:Float,
  ?cachedRadiusMm:Float
}

/** Cached reusable Manifold op template for zero-reparse live drag ticks. */
private class CachedFastTemplate {
  public final draftId:String;
  public final draftKind:String;
  public final prepared:PreparedManifoldGraph;
  public final toolOpIndex:Int;
  public final isPrefixCache:Bool;
  public final symmetric:Bool;
  public final planeOrigin:Vector;
  public final planeNormal:Vector;
  public final nudge:Float;
  public final flangeX1Idx:Int;
  public final flangeX2Idx:Int;
  public final cachedAngleDeg:Float;
  public final cachedRadiusMm:Float;

  public function new(spec:FastTemplateSpec) {
    draftId = spec.draftId;
    draftKind = spec.draftKind;
    prepared = spec.prepared;
    toolOpIndex = spec.toolOpIndex;
    isPrefixCache = spec.isPrefixCache;
    symmetric = spec.symmetric;
    planeOrigin = spec.planeOrigin;
    planeNormal = spec.planeNormal;
    nudge = spec.nudge;
    flangeX1Idx = spec.flangeX1Idx ?? -1;
    flangeX2Idx = spec.flangeX2Idx ?? -1;
    cachedAngleDeg = spec.cachedAngleDeg ?? 0.0;
    cachedRadiusMm = spec.cachedRadiusMm ?? 0.0;
  }
}

/** Cached parent mesh + placement plane for zero-reparse hole (plain/CBore/CSink/bolt-circle) Manifold drags. */
private class CachedHolePrefix {
  public var prepared:Null<PreparedManifoldGraph> = null;

  public function new(public final draftId:String, public final xyz:Array<Float>, public final indices:Array<Int>,
      public final plane:Plane, public final spanMm:Float) {}
}

/**
 * Manifold fast-preview cache and latest-wins async workers for `HxonPartProject`.
 *
 * Accelerates live feature drags with:
 *  1. Zero-reparse `PreparedManifoldGraph` template mutation on drag ticks #2..#N (extrude/pad/pocket,
 *     split offset/flip, hole plain/CBore/CSink/bolt-circle/through_all, sheetFlange length/angle, thread).
 *  2. `OP_MESH_INPUT` frozen-parent prefix caching downstream of B-Rep ops (`fillet`, `chamfer`, `face_name`).
 *  3. Serialized off-thread execution with latest-wins coalescing when `previewScheduler != null`.
 */
internal class HxonPartFastPreview {
  static inline final HOLE_FLAG_NONE:Int = 0;
  static inline final HOLE_FLAG_COUNTERBORE:Int = 1;
  static inline final HOLE_FLAG_COUNTERSINK:Int = 2;
  static inline final SPLIT_FLAG_KEEP_POSITIVE:Int = 0;
  static inline final SPLIT_FLAG_KEEP_NEGATIVE:Int = 1;

  final fastWorker = LatestWinsAsyncWorker<Result<FastPreviewMesh, String>>();
  final occtWorker = LatestWinsAsyncWorker<Result<HxonDocumentSession, String>>();
  var cachedTemplate:Null<CachedFastTemplate> = null;
  var cachedHolePrefix:Null<CachedHolePrefix> = null;
  var cachedSolvedProfiles:Null<Map<String, SolvedSketchProfile>> = null;
  var cachedSolvedProfilesRevision:Int = -1;

  public function new() {}

  internal function cancelWorkers():Void {
    fastWorker.cancel();
    occtWorker.cancel();
  }

  internal function clearCache(part:HxonPartProject):Void {
    fastWorker.cancel();
    occtWorker.cancel();
    cachedTemplate = null;
    cachedHolePrefix = null;
    part.setExactReconciling(false);
  }

  function solvedProfiles(part:HxonPartProject):Map<String, SolvedSketchProfile> {
    if (cachedSolvedProfiles != null && cachedSolvedProfilesRevision == part.revision) {
      return cachedSolvedProfiles;
    }
    final doc = part.current.partDocument;
    final profiles = doc != null
      ? FeatureGraphLowerer.solvedProfilesFromDocument(doc, 32)
      : Map<String, SolvedSketchProfile>();
    cachedSolvedProfiles = profiles;
    cachedSolvedProfilesRevision = part.revision;
    return profiles;
  }

  @:borrowed static function parentSolidShape(doc:DocumentHxon, targetId:String, draftId:String):Null<Shape> {
    if (targetId != "") {
      final featShape = doc.featureByBlockId(targetId)?.currentShape();
      if (featShape != null) return featShape;
    }
    return doc.blockById(draftId) == null ? doc.result() : null;
  }

  static function projectedSpanMm(shape:Shape, normal:Vector):Float {
    final bounds = shape.bounds();
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    return Math.abs(normal.x) * (hi.get_x() - lo.get_x())
      + Math.abs(normal.y) * (hi.get_y() - lo.get_y())
      + Math.abs(normal.z) * (hi.get_z() - lo.get_z());
  }

  function tryPreparePrefixCache(part:HxonPartProject, doc:DocumentHxon,
      draft:PartFeatureDraft):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length != null && (length.kind == "pad" || length.kind == "pocket")) {
      return tryPrepareExtrudePrefix(part, doc, length);
    }
    final split = draft.split;
    if (split != null) {
      return tryPrepareSplitPrefix(part, doc, split);
    }
    return null;
  }

  function tryPrepareExtrudePrefix(part:HxonPartProject, doc:DocumentHxon,
      length:PartLengthDraft):Null<CachedFastTemplate> {
    final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
    if (!parsed.ok || !Math.isFinite(parsed.canonical) || parsed.canonical <= 0.0) return null;
    var sketchId:Null<String> = null;
    final block = doc.blockById(length.id);
    if (block != null) {
      final srcField = block.field("source");
      if (srcField != null) {
        sketchId = switch srcField.expression {
          case Text(s): s;
          case Reference(ref): ref;
          default: null;
        };
      }
    }
    if (sketchId == null) sketchId = part.activeSketch?.id ?? part.selectedSketch?.id;
    if (sketchId == null) return null;
    final sketchFeat = doc.featureByBlockId(sketchId) as? ConstrainedSketchFeature;
    if (sketchFeat == null || sketchFeat.support == null) return null;
    final parentShape = sketchFeat.support.currentShape();
    if (parentShape == null) return null;
    final solvedProf = FeatureGraphLowerer.profileFromSolvedSketch(sketchFeat, null,
      FastPreviewController.MOVING_CIRCULAR_SEGMENTS);
    if (solvedProf == null) return null;
    var parentMesh:Null<cadkit.Mesh> = null;
    try parentMesh = parentShape.tessellate(0.12, 0.45) catch (_:Exception) return null;
    if (parentMesh == null) return null;
    final isPocket = length.kind == "pocket";
    final prepared = switch PreparedManifoldGraph.forPrefixExtrude(part.objectId, parentMesh, solvedProf.profile,
      parsed.canonical, isPocket, length.reversed, false) {
        case Ok(p): p;
        case Err(_): return null;
      };
    part.recordPrefixCacheHit();
    final lp = solvedProf.profile.plane;
    return CachedFastTemplate({
      draftId: length.id,
      draftKind: length.kind,
      prepared: prepared,
      toolOpIndex: 1,
      isPrefixCache: true,
      symmetric: false,
      planeOrigin: Vector(lp.ox, lp.oy, lp.oz),
      planeNormal: Vector(lp.nx, lp.ny, lp.nz),
      nudge: isPocket ? 0.02 : 0.01
    });
  }

  function tryPrepareSplitPrefix(part:HxonPartProject, doc:DocumentHxon,
      split:PartSplitDraft):Null<CachedFastTemplate> {
    final parentShape = parentSolidShape(doc, split.targetId, split.id);
    if (parentShape == null) return null;
    var parentMesh:Null<cadkit.Mesh> = null;
    try parentMesh = parentShape.tessellate(0.12, 0.45) catch (_:Exception) return null;
    if (parentMesh == null) return null;
    final buffers = switch PreparedManifoldGraph.extractMeshBuffers(parentMesh) {
      case Ok(b): b;
      case Err(_): return null;
    };
    final off = split.offsetMm(doc.part.length_unit);
    final pos = split.baseOriginMm.add(split.normal.scale(off));

    final opParent = CadKit.FeatureOp();
    opParent.set_opcode(PreparedManifoldGraph.OP_MESH_INPUT);
    opParent.set_flags(0);
    opParent.set_target(PreparedManifoldGraph.NO_INPUT);
    opParent.set_tool(PreparedManifoldGraph.NO_INPUT);

    final opSplit = CadKit.FeatureOp();
    opSplit.set_opcode(PreparedManifoldGraph.OP_SPLIT);
    opSplit.set_flags(split.keep == "negative" ? SPLIT_FLAG_KEEP_NEGATIVE : SPLIT_FLAG_KEEP_POSITIVE);
    opSplit.set_target(0);
    opSplit.set_tool(PreparedManifoldGraph.NO_INPUT);
    opSplit.set_a(Geometry.vec3(pos.x, pos.y, pos.z));
    opSplit.set_b(Geometry.vec3(split.normal.x, split.normal.y, split.normal.z));

    final prepared = PreparedManifoldGraph({
      componentId: part.objectId,
      version: "preview",
      hash: part.objectId + ":prefix-split",
      ops: [opParent, opSplit],
      idToOpIndex: ["parent" => 0, split.id => 1],
      profileXy: [],
      profileLoops: [],
      pathXyz: [],
      inputMeshXyz: buffers.xyz,
      inputMeshIndices: buffers.indices,
      outputOpIndex: 1,
      flags: 0
    });
    part.recordPrefixCacheHit();
    return CachedFastTemplate({
      draftId: split.id,
      draftKind: "split",
      prepared: prepared,
      toolOpIndex: 1,
      isPrefixCache: true,
      symmetric: false,
      planeOrigin: split.baseOriginMm,
      planeNormal: split.normal,
      nudge: 0.0
    });
  }

  function tryPreviewHoleFast(part:HxonPartProject, doc:DocumentHxon, draft:PartFeatureDraft,
      hole:PartHoleDraft):Null<Bool> {
    final plane = hole.placementPlane;
    if (plane == null) return null;
    var prefix = cachedHolePrefix;
    var isCold = false;
    if (prefix == null || prefix.draftId != hole.id) {
      final parentShape = parentSolidShape(doc, hole.targetId, hole.id);
      if (parentShape == null) return null;
      var parentMesh:Null<cadkit.Mesh> = null;
      try parentMesh = parentShape.tessellate(0.12, 0.45) catch (_:Exception) return null;
      if (parentMesh == null) return null;
      final buffers = switch PreparedManifoldGraph.extractMeshBuffers(parentMesh) {
        case Ok(b): b;
        case Err(_): return null;
      };
      final spanMm = projectedSpanMm(parentShape, plane.normal);
      if (!Math.isFinite(spanMm) || spanMm <= 1e-6) return null;
      prefix = CachedHolePrefix(hole.id, buffers.xyz, buffers.indices, plane, spanMm);
      cachedHolePrefix = prefix;
      isCold = true;
    }

    final unit = doc.part.length_unit;
    final parsed = parseHoleFastParams(hole, unit, prefix.spanMm);
    if (parsed == null) return null;

    final drillAxis = plane.normal.scale(-1.0).normalized();
    final margin = parsed.margin;
    final centers = parsed.centers;

    if (prefix.prepared != null && prefix.prepared.ops.length == 1 + centers.length) {
      final prepared = prefix.prepared;
      for (k in 0...centers.length) {
        final c = centers[k];
        final worldOrigin = plane.toWorld(Vector(c.x, c.y, 0.0)).add(plane.normal.scale(margin));
        final op = prepared.ops[1 + k];
        op.set_flags(parsed.flags);
        op.set_a(Geometry.vec3(worldOrigin.x, worldOrigin.y, worldOrigin.z));
        op.set_b(Geometry.vec3(drillAxis.x, drillAxis.y, drillAxis.z));
        op.set_c(Geometry.vec3(parsed.cx, margin, 0.0));
        op.set_p0(0.0);
        op.set_p1(parsed.boreLength);
        op.set_p2(parsed.boreRadius);
        op.set_p3(parsed.recessRadius);
      }
      part.recordFastTemplateHit();
    } else {
      final opParent = CadKit.FeatureOp();
      opParent.set_opcode(PreparedManifoldGraph.OP_MESH_INPUT);
      opParent.set_flags(0);
      opParent.set_target(PreparedManifoldGraph.NO_INPUT);
      opParent.set_tool(PreparedManifoldGraph.NO_INPUT);

      final ops:Array<CadKit.FeatureOp> = [opParent];
      final idToOp = Map<String, Int>();
      idToOp.set("parent", 0);
      for (k in 0...centers.length) {
        final c = centers[k];
        final worldOrigin = plane.toWorld(Vector(c.x, c.y, 0.0)).add(plane.normal.scale(margin));
        final opHole = CadKit.FeatureOp();
        opHole.set_opcode(PreparedManifoldGraph.OP_HOLE);
        opHole.set_flags(parsed.flags);
        opHole.set_target(k);
        opHole.set_tool(PreparedManifoldGraph.NO_INPUT);
        opHole.set_a(Geometry.vec3(worldOrigin.x, worldOrigin.y, worldOrigin.z));
        opHole.set_b(Geometry.vec3(drillAxis.x, drillAxis.y, drillAxis.z));
        opHole.set_c(Geometry.vec3(parsed.cx, margin, 0.0));
        opHole.set_p0(0.0);
        opHole.set_p1(parsed.boreLength);
        opHole.set_p2(parsed.boreRadius);
        opHole.set_p3(parsed.recessRadius);
        ops.push(opHole);
        idToOp.set(k + 1 == centers.length ? hole.id : '${hole.id}__bc$k', k + 1);
      }
      prefix.prepared = PreparedManifoldGraph({
        componentId: part.objectId,
        version: "preview",
        hash: part.objectId + ":prefix-hole",
        ops: ops,
        idToOpIndex: idToOp,
        profileXy: [],
        profileLoops: [],
        pathXyz: [],
        inputMeshXyz: prefix.xyz,
        inputMeshIndices: prefix.indices,
        outputOpIndex: ops.length - 1,
        flags: 0
      });
      if (isCold) part.recordPrefixCacheHit() else part.recordFastTemplateHit();
    }

    final activePrepared = prefix.prepared;
    if (activePrepared == null) return null;
    final snapshot = activePrepared.clone();
    var syncOk = true;
    fastWorker.submit(part.previewScheduler,
      () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
      res -> syncOk = applyResult(part, res, draft, null),
      null, "manifold-preview");
    return syncOk;
  }

  static function parseHoleFastParams(hole:PartHoleDraft, unit:String, spanMm:Float):Null<{
    boreRadius:Float,
    boreLength:Float,
    flags:Int,
    recessRadius:Float,
    cx:Float,
    margin:Float,
    centers:Array<{x:Float, y:Float}>
  }> {
    final xF = hole.field("x");
    final yF = hole.field("y");
    final dF = hole.field("diameter");
    if (xF == null || yF == null || dF == null) return null;
    final px = DimensionInput.parse(xF.text, ParameterKind.Length, unit);
    final py = DimensionInput.parse(yF.text, ParameterKind.Length, unit);
    final pd = DimensionInput.parse(dF.text, ParameterKind.Length, unit);
    if (!px.ok || !py.ok || !pd.ok || !Math.isFinite(px.canonical) || !Math.isFinite(py.canonical)
      || !Math.isFinite(pd.canonical) || pd.canonical <= 0.0) {
      return null;
    }
    final boreRadius = pd.canonical * 0.5;
    final margin = Math.max(0.25, 1e-3 * Math.max(1.0, spanMm));
    final availableDepth = if (hole.throughAll) {
      spanMm;
    } else {
      final depF = hole.field("depth");
      if (depF == null) return null;
      final pDep = DimensionInput.parse(depF.text, ParameterKind.Length, unit);
      if (!pDep.ok || !Math.isFinite(pDep.canonical) || pDep.canonical <= 0.0) return null;
      pDep.canonical;
    };
    final boreLength = hole.throughAll ? (spanMm + 2.0 * margin) : (availableDepth + margin);

    var flags = HOLE_FLAG_NONE;
    var recessRadius = 0.0;
    var cx = 0.0;
    if (hole.style == "counterbore") {
      final rdF = hole.field("recess_diameter");
      final rDepF = hole.field("recess_depth");
      if (rdF == null || rDepF == null) return null;
      final pRd = DimensionInput.parse(rdF.text, ParameterKind.Length, unit);
      final pRdep = DimensionInput.parse(rDepF.text, ParameterKind.Length, unit);
      if (!pRd.ok || !pRdep.ok || pRd.canonical <= pd.canonical || pRdep.canonical <= 0.0
        || pRdep.canonical >= availableDepth - 1e-3) {
        return null;
      }
      flags = HOLE_FLAG_COUNTERBORE;
      recessRadius = pRd.canonical * 0.5;
      cx = pRdep.canonical;
    } else if (hole.style == "countersink") {
      final rdF = hole.field("recess_diameter");
      final angF = hole.field("included_angle");
      if (rdF == null || angF == null) return null;
      final pRd = DimensionInput.parse(rdF.text, ParameterKind.Length, unit);
      final pAng = DimensionInput.parse(angF.text, ParameterKind.Angle, unit);
      if (!pRd.ok || !pAng.ok || pRd.canonical <= pd.canonical || pAng.shown <= 1.0 || pAng.shown >= 179.0) {
        return null;
      }
      final sinkDep = (pRd.canonical * 0.5 - boreRadius) / Math.tan(pAng.canonical * 0.5);
      if (!Math.isFinite(sinkDep) || sinkDep <= 0.0 || sinkDep >= availableDepth - 1e-3) return null;
      flags = HOLE_FLAG_COUNTERSINK;
      recessRadius = pRd.canonical * 0.5;
      cx = pAng.shown;
    }

    final centers:Array<{x:Float, y:Float}> = [];
    if (hole.boltCircleEnabled) {
      final bcdF = hole.field("bolt_circle_diameter");
      final cntF = hole.field("count");
      final stF = hole.field("start_angle");
      final spF = hole.field("span_angle");
      if (bcdF == null || cntF == null || stF == null || spF == null) return null;
      final pBcd = DimensionInput.parse(bcdF.text, ParameterKind.Length, unit);
      final pCnt = DimensionInput.parse(cntF.text, ParameterKind.Count, unit);
      final pSt = DimensionInput.parse(stF.text, ParameterKind.Angle, unit);
      final pSp = DimensionInput.parse(spF.text, ParameterKind.Angle, unit);
      if (!pBcd.ok || !pCnt.ok || !pSt.ok || !pSp.ok || pBcd.canonical <= 0.0 || pCnt.canonical < 1.0
        || pSp.shown <= 0.0 || pSp.shown > 360.0 + 1e-6) {
        return null;
      }
      final count = Math.round(pCnt.canonical);
      final bcRadius = pBcd.canonical * 0.5;
      final spanDeg = pSp.shown > 360.0 ? 360.0 : pSp.shown;
      final fullCircle = Math.abs(spanDeg - 360.0) <= 1e-9;
      final stepDeg = if (count <= 1) 0.0 else if (fullCircle) 360.0 / count else spanDeg / (count - 1);
      for (k in 0...count) {
        final rad = (pSt.shown + stepDeg * k) * (Math.PI / 180.0);
        centers.push({
          x: px.canonical + bcRadius * Math.cos(rad),
          y: py.canonical + bcRadius * Math.sin(rad)
        });
      }
    } else {
      centers.push({x: px.canonical, y: py.canonical});
    }

    return {
      boreRadius: boreRadius,
      boreLength: boreLength,
      flags: flags,
      recessRadius: recessRadius,
      cx: cx,
      margin: margin,
      centers: centers
    };
  }

  static function tryCacheLoweredTemplate(doc:DocumentHxon, draft:PartFeatureDraft,
      prepared:PreparedManifoldGraph):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length != null && (length.kind == "extrude" || length.kind == "pad" || length.kind == "pocket")) {
      final isPadOrPocket = length.kind == "pad" || length.kind == "pocket";
      final toolIdx = isPadOrPocket ? prepared.opIndex(length.id + "__tool") : prepared.opIndex(length.id);
      if (toolIdx < 0 || prepared.ops[toolIdx].get_opcode() != PreparedManifoldGraph.OP_EXTRUDE) return null;
      final ext = doc.featureByBlockId(length.id) as? ExtrudeFeature;
      final symmetric = ext != null && ext.symmetric;
      final nudge = if (length.kind == "pocket") 0.02 else if (length.kind == "pad") 0.01 else 0.0;
      final op = prepared.ops[toolIdx];
      final normVec = op.get_c();
      final normal = Vector(normVec.get_x(), normVec.get_y(), normVec.get_z()).normalized();
      final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
      final amt = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : Math.abs(op.get_p0());
      final sign = (length.kind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
      final opOrig = op.get_a();
      final opOriginVec = Vector(opOrig.get_x(), opOrig.get_y(), opOrig.get_z());
      final baseOrigin = symmetric
        ? opOriginVec.add(normal.scale(amt * 0.5))
        : opOriginVec.add(normal.scale(sign * nudge));
      return CachedFastTemplate({
        draftId: length.id,
        draftKind: length.kind,
        prepared: prepared,
        toolOpIndex: toolIdx,
        isPrefixCache: false,
        symmetric: symmetric,
        planeOrigin: baseOrigin,
        planeNormal: normal,
        nudge: nudge
      });
    }

    final split = draft.split;
    if (split != null) {
      final splitIdx = prepared.opIndex(split.id);
      if (splitIdx < 0 || prepared.ops[splitIdx].get_opcode() != PreparedManifoldGraph.OP_SPLIT) return null;
      return CachedFastTemplate({
        draftId: split.id,
        draftKind: "split",
        prepared: prepared,
        toolOpIndex: splitIdx,
        isPrefixCache: false,
        symmetric: false,
        planeOrigin: split.baseOriginMm,
        planeNormal: split.normal,
        nudge: 0.0
      });
    }

    final flange = draft.sheetFlange;
    if (flange != null) {
      final wallIdx = prepared.opIndex(flange.id + "__wall");
      if (wallIdx >= 0 && prepared.ops[wallIdx].get_opcode() == PreparedManifoldGraph.OP_EXTRUDE) {
        final wallOp = prepared.ops[wallIdx];
        final loopOff = wallOp.get_profileLoopOffset();
        if (loopOff >= 0 && loopOff < prepared.profileLoops.length
          && prepared.profileLoops[loopOff].get_vertexCount() >= 4) {
          var floatOff = 0;
          for (k in 0...loopOff) floatOff += prepared.profileLoops[k].get_vertexCount() * 2;
          if (floatOff + 6 <= prepared.profileXy.length) {
            return CachedFastTemplate({
              draftId: flange.id,
              draftKind: "sheetFlange",
              prepared: prepared,
              toolOpIndex: wallIdx,
              isPrefixCache: false,
              symmetric: false,
              planeOrigin: flange.edgeMidpointMm,
              planeNormal: flange.wallNormal,
              nudge: 0.0,
              flangeX1Idx: floatOff + 2,
              flangeX2Idx: floatOff + 4,
              cachedAngleDeg: flange.signedAngleDeg(),
              cachedRadiusMm: flange.radiusMm(doc.part.length_unit)
            });
          }
        }
      }
    }

    return null;
  }

  static function applyResult(part:HxonPartProject, result:Result<FastPreviewMesh, String>,
      draft:PartFeatureDraft, candidateSource:Null<String>):Bool {
    if (part.featureDraft != draft) return false;
    switch result {
      case Ok(fp):
        final root = part.current.sceneTree()[0];
        final key = part.objectId + ":fast:" + part.revision + ":" + part.nextPreviewSerial();
        final built = FastPreviewController.buildScenePreview(part.objectId, root.label, key, fp,
          part.scene.sceneObject(part.objectId), LengthUnit.METRES_PER_MM);
        part.scene.replacePartGeometry(built.item, [key => built.geometry]);
        if (candidateSource != null) {
          draft.validSource = candidateSource;
        } else {
          draft.queue(0.0);
        }
        part.recordFastPreview();
        return true;
      case Err(_):
        part.recordExactFallback();
        return part.previewFeature();
    }
  }

  internal function previewFast(part:HxonPartProject):Bool {
    final draft = part.featureDraft;
    final doc = part.current.partDocument;
    if (draft == null || doc == null || part.pickingEdges || draft.replacement != null) {
      return part.previewFeature();
    }
    if (doc.part.length_unit != "mm") {
      part.recordExactFallbackCount();
      return part.previewFeature();
    }
    HxonPartDraftSupport.clearFailure(part);
    occtWorker.cancel();
    part.setExactReconciling(false);

    // 1a. Zero-reparse hole prefix fast path (handles plain, CBore, CSink, through_all, and bolt-circle!).
    final hole = draft.hole;
    if (hole != null) {
      final holeResult = tryPreviewHoleFast(part, doc, draft, hole);
      if (holeResult != null) return holeResult;
    }

    // 1b. Zero-reparse template fast path for extrude/pad/pocket, split, and sheetFlange length.
    final tmpl = cachedTemplate;
    final length = draft.length;
    if (length != null && tmpl != null && tmpl.draftId == length.id) {
      final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
      if (parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0) {
        final amt = parsed.canonical;
        final sign = (tmpl.draftKind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
        final origin = tmpl.symmetric
          ? tmpl.planeOrigin.add(tmpl.planeNormal.scale(-amt * 0.5))
          : tmpl.planeOrigin.add(tmpl.planeNormal.scale(-sign * tmpl.nudge));
        final height = tmpl.symmetric ? amt : (amt + tmpl.nudge) * sign;
        if (tmpl.prepared.setExtrudeDepth(tmpl.toolOpIndex, height, origin)) {
          part.recordFastTemplateHit();
          final snapshot = tmpl.prepared.clone();
          var syncOk = true;
          fastWorker.submit(part.previewScheduler,
            () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
            res -> syncOk = applyResult(part, res, draft, null),
            null, "manifold-preview");
          return syncOk;
        }
      }
    }

    final split = draft.split;
    if (split != null && tmpl != null && tmpl.draftId == split.id && tmpl.draftKind == "split") {
      final parsed = DimensionInput.parse(split.offsetText, ParameterKind.Length, doc.part.length_unit);
      if (parsed.ok && Math.isFinite(parsed.canonical)) {
        final pos = tmpl.planeOrigin.add(tmpl.planeNormal.scale(parsed.canonical));
        final op = tmpl.prepared.ops[tmpl.toolOpIndex];
        op.set_a(Geometry.vec3(pos.x, pos.y, pos.z));
        op.set_flags(split.keep == "negative" ? SPLIT_FLAG_KEEP_NEGATIVE : SPLIT_FLAG_KEEP_POSITIVE);
        part.recordFastTemplateHit();
        final snapshot = tmpl.prepared.clone();
        var syncOk = true;
        fastWorker.submit(part.previewScheduler,
          () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
          res -> syncOk = applyResult(part, res, draft, null),
          null, "manifold-preview");
        return syncOk;
      }
    }

    final flange = draft.sheetFlange;
    if (flange != null && tmpl != null && tmpl.draftId == flange.id && tmpl.draftKind == "sheetFlange"
      && tmpl.flangeX1Idx >= 0 && tmpl.flangeX2Idx >= 0) {
      final curAngle = flange.signedAngleDeg();
      final curRad = flange.radiusMm(doc.part.length_unit);
      if (Math.abs(curAngle - tmpl.cachedAngleDeg) < 1e-4 && Math.abs(curRad - tmpl.cachedRadiusMm) < 1e-4) {
        final newLen = flange.lengthMm(doc.part.length_unit);
        if (Math.isFinite(newLen) && newLen > 0.1) {
          final nextProfileXy = tmpl.prepared.profileXy.copy();
          nextProfileXy[tmpl.flangeX1Idx] = newLen;
          nextProfileXy[tmpl.flangeX2Idx] = newLen;
          final cloned = tmpl.prepared.clone();
          final snapshot = PreparedManifoldGraph({
            componentId: cloned.componentId,
            version: cloned.version,
            hash: cloned.hash,
            ops: cloned.ops,
            idToOpIndex: cloned.idToOpIndex,
            profileXy: nextProfileXy,
            profileLoops: cloned.profileLoops,
            pathXyz: cloned.pathXyz,
            inputMeshXyz: cloned.inputMeshXyz,
            inputMeshIndices: cloned.inputMeshIndices,
            outputOpIndex: cloned.outputOpIndex,
            flags: cloned.flags
          });
          part.recordFastTemplateHit();
          var syncOk = true;
          fastWorker.submit(part.previewScheduler,
            () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
            res -> syncOk = applyResult(part, res, draft, null),
            null, "manifold-preview");
          return syncOk;
        }
      }
    }

    // 2. Cold path: lower graph once into PreparedManifoldGraph (or prefix-cache downstream of B-Rep ops).
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        HxonPartDraftSupport.failEdit(part, draft.input.id, reason);
        return false;
    };
    var prepared:Null<PreparedManifoldGraph> = null;
    final lowered = switch FeatureGraphLowerer.tryLowerSource(source, solvedProfiles(part), draft.input.id) {
      case Ok(l): l;
      case Err(_): null;
    };
    if (lowered != null) {
      if (BlueprintCompiler.prepareLoweredFastPreview(part.objectId, lowered,
        FastPreviewController.MOVING_CIRCULAR_SEGMENTS, false) is Ok(p)) {
        prepared = p;
        cachedTemplate = tryCacheLoweredTemplate(doc, draft, p);
      }
    } else {
      final prefix = tryPreparePrefixCache(part, doc, draft);
      if (prefix != null) {
        cachedTemplate = prefix;
        prepared = prefix.prepared;
      }
    }

    if (prepared == null) {
      part.recordExactFallback();
      return part.previewFeature();
    }
    final snapshot = prepared.clone();
    var syncOk = true;
    fastWorker.submit(part.previewScheduler,
      () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
      res -> syncOk = applyResult(part, res, draft, source),
      null, "manifold-preview");
    return syncOk;
  }

  internal function previewAsync(part:HxonPartProject, ?onDone:(Bool) -> Void):Void {
    final draft = part.featureDraft;
    final doc = part.current.partDocument;
    if (draft == null || doc == null || part.pickingEdges) {
      if (onDone != null) onDone(false);
      return;
    }
    if (part.previewScheduler == null) {
      final ok = part.previewFeature();
      if (onDone != null) onDone(ok);
      return;
    }
    fastWorker.cancel();
    HxonPartDraftSupport.clearFailure(part);
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        part.setBrokenPicks(draft.replacement?.before ?? []);
        HxonPartDraftSupport.failEdit(part, draft.input.id, reason);
        if (onDone != null) onDone(false);
        return;
    };
    part.setExactReconciling(true);
    occtWorker.submit(part.previewScheduler,
      () -> try Ok(HxonPartDraftSupport.loadPart(source)) catch (failure:Exception) Err(failure.message),
      outcome -> {
        part.setExactReconciling(false);
        switch outcome {
          case Ok(trial):
            defer trial.dispose();
            if (part.featureDraft != draft) {
              if (onDone != null) onDone(false);
              return;
            }
            try {
              final solid = draft.solid;
              solid?.validate(trial.partDocument ?? throw Exception("Missing preview"));
              HxonPartDraftSupport.showFeature(part, trial, draft.input.id);
              draft.validSource = source;
              part.setFastPreviewActive(false);
              if (onDone != null) onDone(true);
            } catch (failure:Exception) {
              HxonPartDraftSupport.failEdit(part, draft.input.id, failure.message);
              if (onDone != null) onDone(false);
            }
          case Err(reason):
            if (part.featureDraft == draft) HxonPartDraftSupport.failEdit(part, draft.input.id, reason);
            if (onDone != null) onDone(false);
        }
      },
        null, "occt-reconcile");
  }
}
