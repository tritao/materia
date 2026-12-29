package materia.cad.ui;

import materia.cad.Shape;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.FeatureGraphLowerer.SolvedSketchProfile;
import materia.cad.ir.FeatureGraphOpBuilders;
import materia.cad.ir.FeatureGraphOpBuilders.FeatureGraphBuildState;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Vector;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FaceTopologyQuery.FaceLoop;
import materia.cad.parametric.FaceTopologyQuery.FaceProfileInfo;
import materia.cad.parametric.FeatureGraph;
import materia.cad.parametric.FeatureGraph.ManifoldPreview;
import materia.cad.parametric.FeatureGraph.ManifoldPreviewSession;
import materia.cad.parametric.FeatureGraphLowerer;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.PreparedManifoldGraph;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.ui.FastPreviewController.LatestWinsAsyncWorker;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

/** A closed outline on a plane, extruded by `heightMm` along the normal and fused, or cut when `cut`. */
private typedef PreviewPrism = {
  final origin:Vec3;
  final xAxis:Vec3;
  final normal:Vec3;
  final loops:Array<Array<LoweredPoint2D>>;
  final heightMm:Float;
  final cut:Bool;
}

/** The solid a draft works on, meshed once for as long as the draft is open. */
private struct FrozenParent {
  public final draft:PartFeatureDraft;
  public final mesh:FeatureGraphImportedMesh;
}

/**
 * Live Manifold previews of the open feature draft of an `HxonPartProject`, off-thread with latest-wins coalescing when
 * `previewScheduler != null`.
 *
 * Each tick lowers the source the draft would commit into a whole FeatureGraph program and hands it to one
 * `ManifoldPreviewSession`, which runs only the ops from the first changed one on. Where that source does not lower, or
 * would not show what is being dragged, the program is the draft's own ops on a mesh of the solid it works on. Anything
 * else is previewed exactly.
 */
internal class HxonPartFastPreview {
  /** Vertices of a round corner-relief tool in the preview; the committed relief is an exact arc. */
  static inline final RELIEF_SEGMENTS:Int = 32;
  /** How deep a face offset's outline is marked into the preview. */
  static inline final IMPRINT_DEPTH_MM:Float = 0.2;
  /** How far a tool reaches past the face it starts on, so that no skin is left between the two. */
  static inline final CUT_OVERLAP_MM:Float = 0.02;
  static inline final FUSE_OVERLAP_MM:Float = 0.01;

  final fastWorker = LatestWinsAsyncWorker<Result<ManifoldPreview, String>>();
  final occtWorker = LatestWinsAsyncWorker<Result<HxonDocumentSession, String>>();
  var frozen:Null<FrozenParent> = null;
  var cachedSolvedProfiles:Null<Map<String, SolvedSketchProfile>> = null;
  var cachedSolvedProfilesRevision:Int = -1;
  /** Keeps the results of the ops that a drag leaves alone from one tick to the next. */
  var previewSession:Null<ManifoldPreviewSession> = null;

  public function new() {}

  internal function cancelWorkers():Void {
    fastWorker.cancel();
    occtWorker.cancel();
  }

  internal function clearCache(part:HxonPartProject):Void {
    cancelWorkers();
    frozen = null;
    previewSession?.clear();
    part.setExactReconciling(false);
  }

  /** Stop the workers and free the native cache. A run still in flight finishes on its own. */
  internal function close():Void {
    cancelWorkers();
    previewSession?.close();
    previewSession = null;
  }

  function solvedProfiles(part:HxonPartProject, doc:DocumentHxon):Map<String, SolvedSketchProfile> {
    final known = cachedSolvedProfiles;
    if (known != null && cachedSolvedProfilesRevision == part.revision) return known;
    final profiles = FeatureGraphLowerer.solvedProfilesFromDocument(doc, PreparedManifoldGraph.LOD_PREVIEW_SEGMENTS);
    cachedSolvedProfiles = profiles;
    cachedSolvedProfilesRevision = part.revision;
    return profiles;
  }

  /** The program of the whole part as `source` has it, up to the drafted feature; null when it does not lower. */
  function loweredProgram(part:HxonPartProject, doc:DocumentHxon, source:String,
      id:String):Null<FeatureGraphProgramData> {
    final lowered = FeatureGraphLowerer.tryLowerSource(source, solvedProfiles(part, doc), id).unwrapOr(null);
    if (lowered == null) return null;
    return switch FeatureGraphProgram.fromFeatures(lowered.features, PreparedManifoldGraph.LOD_PREVIEW_SEGMENTS,
      lowered.tagPrefix, lowered.outputFeatureId, part.objectId, lowered.importedMeshes) {
        case Ok(program): program;
        case Err(_): null;
      };
  }

  // --- The draft's own ops on a frozen parent --------------------------------------------------

  /** Whether the lowered source would not show the drag: an outline, a relief at its seam, a hole on any face. */
  static function drawnOnParent(draft:PartFeatureDraft):Bool
    return draft.pushPull != null || draft.faceOffset != null || draft.sheetCorner != null || draft.emboss != null
      || draft.hole?.placementPlane != null;

  /** The solid that `draft` works on, or null when it cannot be previewed on a mesh of it. */
  @:borrowed static function parentShape(doc:DocumentHxon, draft:PartFeatureDraft,
      sketch:Null<ConstrainedSketchFeature>):Null<Shape> {
    if (draft.pushPull != null || draft.faceOffset != null || draft.emboss != null) return doc.result();
    if (draft.length != null) return sketch?.support?.currentShape();
    final target = draft.sheetCorner?.sourceId ?? draft.hole?.targetId ?? draft.split?.targetId
      ?? draft.mirror?.sourceId ?? draft.rib?.targetId;
    if (target == null) return null;
    final shape = target == "" ? null : doc.featureByBlockId(target)?.currentShape();
    if (shape != null) return shape;
    return doc.blockById(draft.input.id) == null ? doc.result() : null;
  }

  /** The sketch that a drafted pad or pocket extrudes. */
  static function sketchOf(part:HxonPartProject, doc:DocumentHxon,
      length:PartLengthDraft):Null<ConstrainedSketchFeature> {
    if (length.kind != "pad" && length.kind != "pocket") return null;
    final named = switch doc.blockById(length.id)?.field("source")?.expression {
      case Text(id) | Reference(id): id;
      default: null;
    };
    final id = named ?? part.activeSketch?.id ?? part.selectedSketch?.id;
    return id == null ? null : doc.featureByBlockId(id) as? ConstrainedSketchFeature;
  }

  function frozenMesh(part:HxonPartProject, doc:DocumentHxon, draft:PartFeatureDraft,
      sketch:Null<ConstrainedSketchFeature>):Null<FeatureGraphImportedMesh> {
    final known = frozen;
    if (known != null && known.draft == draft) return known.mesh;
    final shape = parentShape(doc, draft, sketch);
    if (shape == null) return null;
    final tessellated:Null<materia.cad.Mesh> = try shape.tessellate(0.12, 0.45) catch (_:Exception) null;
    if (tessellated == null) return null;
    final mesh = switch PreparedManifoldGraph.extractMeshBuffers(tessellated) {
      case Ok(buffers): FeatureGraphImportedMesh(part.objectId, buffers.xyz, buffers.indices);
      case Err(_): return null;
    };
    frozen = FrozenParent(draft, mesh);
    part.recordPrefixCacheHit();
    return mesh;
  }

  function parentProgram(part:HxonPartProject, doc:DocumentHxon,
      draft:PartFeatureDraft):Null<FeatureGraphProgramData> {
    final length = draft.length;
    final sketch = length == null ? null : sketchOf(part, doc, length);
    final mesh = frozenMesh(part, doc, draft, sketch);
    if (mesh == null) return null;
    final state = FeatureGraphBuildState(PreparedManifoldGraph.LOD_PREVIEW_SEGMENTS, [mesh]);
    state.idToOpIndex.set("parent",
      state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.IMPORT_MESH, {p1: 1.0})));
    final hole = draft.hole;
    final rib = draft.rib;
    final split = draft.split;
    final mirror = draft.mirror;
    final drawn = if (hole != null) addHole(state, hole, mesh)
      else if (rib != null) addRib(state, rib)
      else if (split != null) addSplit(state, split)
      else if (mirror != null) addMirror(state, mirror)
      else addPrism(state, prismOf(draft, sketch));
    if (!drawn) return null;
    final output = state.ops.length - 1;
    state.idToOpIndex.set(draft.featureId, output);
    return FeatureGraphProgramData(state.ops, state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      state.pathXyz, state.pathPointCounts, output, state.idToOpIndex, state.consumed, state.importedMeshes);
  }

  static function xyz(v:Vector):Vec3 return {x: v.x, y: v.y, z: v.z};

  static function prismOf(draft:PartFeatureDraft, sketch:Null<ConstrainedSketchFeature>):Null<PreviewPrism> {
    final pull = draft.pushPull;
    if (pull != null) {
      final profile = pull.face.profile;
      // Run past the far side, or the two coincident faces leave a skin.
      final height = pull.signedDistanceMm - (pull.throughAll ? 0.05 : 0.0);
      return facePrism(profile, [profile.outer].concat([for (hole in profile.holes) hole]), height);
    }
    final offset = draft.faceOffset;
    if (offset != null) {
      final contour = offset.contour;
      // The sketch it commits leaves the solid as it is, so the outline is only marked.
      return contour == null ? null
        : facePrism(offset.face.profile, [contour], offset.signedOffsetMm < 0.0 ? -IMPRINT_DEPTH_MM : IMPRINT_DEPTH_MM);
    }
    final emboss = draft.emboss;
    if (emboss != null) {
      return switch emboss.loops() {
        case Ok(loops): facePrism(emboss.face.profile, loops, emboss.signedDepthMm);
        case Err(_): null;
      };
    }
    final corner = draft.sheetCorner;
    if (corner != null) return reliefPrism(corner);
    final length = draft.length;
    final amount = length == null ? null : PartDraftFields.lengthMm(length.text);
    if (length == null || sketch == null || amount == null || amount <= 0.0) return null;
    final solved = FeatureGraphLowerer.profileFromSolvedSketch(sketch, null,
      PreparedManifoldGraph.LOD_PREVIEW_SEGMENTS);
    if (solved == null) return null;
    final plane = solved.profile.plane;
    final cut = length.kind == "pocket";
    return {
      origin: {x: plane.ox, y: plane.oy, z: plane.oz},
      xAxis: {x: plane.xx, y: plane.xy, z: plane.xz},
      normal: {x: plane.nx, y: plane.ny, z: plane.nz},
      loops: [solved.profile.outer].concat(solved.profile.holes),
      heightMm: cut != length.reversed ? -amount : amount,
      cut: cut
    };
  }

  static function facePrism(face:FaceProfileInfo, loops:Array<FaceLoop>, heightMm:Float):PreviewPrism return {
    origin: {x: face.origin.x, y: face.origin.y, z: face.origin.z},
    xAxis: {x: face.xAxis.x, y: face.xAxis.y, z: face.xAxis.z},
    normal: {x: face.normal.x, y: face.normal.y, z: face.normal.z},
    loops: [for (loop in loops) [for (point in loop.points) {x: point.x, y: point.y}]],
    heightMm: heightMm,
    cut: heightMm < 0.0
  };

  /**
   * A corner relief through the parent wall. The lowered graph notches the flange wall, while the exact kernel notches
   * the parent wall where the seams meet, so the preview always cuts at the draft's own corner.
   */
  static function reliefPrism(corner:SheetCornerReliefDraft):Null<PreviewPrism> {
    final radius = PartDraftFields.lengthMm(corner.radiusText);
    if (radius == null || radius <= 0.0) return null;
    final frame = corner.frame;
    final margin = Math.max(0.05, corner.thicknessMm * 0.05);
    final outline:Array<LoweredPoint2D> = if (corner.reliefKind == "rectangular") {
      [{x: -radius, y: -radius}, {x: radius, y: -radius}, {x: radius, y: radius}, {x: -radius, y: radius}];
    } else {
      [for (i in 0...RELIEF_SEGMENTS) {
        x: radius * Math.cos(2.0 * Math.PI * i / RELIEF_SEGMENTS),
        y: radius * Math.sin(2.0 * Math.PI * i / RELIEF_SEGMENTS)
      }];
    };
    return {
      origin: xyz(frame.cornerMm.add(frame.wallNormal.scale(margin))),
      xAxis: xyz(frame.seam),
      normal: xyz(frame.wallNormal),
      loops: [outline],
      heightMm: -(corner.thicknessMm + 2.0 * margin),
      cut: true
    };
  }

  static function addPrism(state:FeatureGraphBuildState, prism:Null<PreviewPrism>):Bool {
    if (prism == null || Math.abs(prism.heightMm) <= 1e-6) return false;
    for (loop in prism.loops) {
      if (loop.length < 3) return false;
      addLoop(state, loop);
    }
    final overlap = (prism.cut ? CUT_OVERLAP_MM : FUSE_OVERLAP_MM) * (prism.heightMm < 0.0 ? -1.0 : 1.0);
    final normal = prism.normal;
    final tool = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.EXTRUDE, {
      a: {
        x: prism.origin.x - normal.x * overlap,
        y: prism.origin.y - normal.y * overlap,
        z: prism.origin.z - normal.z * overlap
      },
      b: prism.xAxis,
      c: normal,
      p0: prism.heightMm + overlap,
      profileLoopCount: prism.loops.length
    }));
    _ = state.pushOp(FeatureGraphOpBuilders.makeOp(prism.cut ? FeatureGraphOpCode.CUT : FeatureGraphOpCode.FUSE,
      {target: 0, tool: tool}));
    return true;
  }

  static function addLoop(state:FeatureGraphBuildState, loop:ReadonlyArray<LoweredPoint2D>):Void {
    for (point in loop) {
      state.profileXy.push(point.x);
      state.profileXy.push(point.y);
    }
    state.profileLoopCounts.push(loop.length);
    state.profileLoopZ.push(0.0);
  }

  static function addMirror(state:FeatureGraphBuildState, mirror:PartMirrorDraft):Bool {
    _ = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.MIRROR, {
      target: 0,
      a: xyz(mirror.planeOriginMm()),
      b: xyz(mirror.normal),
      flags: mirror.merge ? FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL : 0
    }));
    return true;
  }

  static function addSplit(state:FeatureGraphBuildState, split:PartSplitDraft):Bool {
    _ = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.SPLIT, {
      target: 0,
      a: xyz(split.baseOriginMm.add(split.normal.scale(split.offsetMm()))),
      b: xyz(split.normal),
      flags: split.keep == "negative" ? FeatureGraphOpCode.SPLIT_FLAG_KEEP_NEGATIVE
        : FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE
    }));
    return true;
  }

  /** A web along one straight path; its sketch may sit on a face, which never lowers. */
  static function addRib(state:FeatureGraphBuildState, rib:PartRibDraft):Bool {
    final frame = rib.frame;
    if (!rib.openWeb || frame.straightMm <= 0.0) return false;
    final half = frame.straightMm * 0.5;
    addLoop(state, [{x: -half, y: 0.0}, {x: half, y: 0.0}]);
    final side = switch rib.side {
      case "both": FeatureGraphOpCode.RIB_FLAG_NONE;
      case "negative": FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE;
      default: FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE;
    };
    _ = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.RIB, {
      target: 0,
      a: xyz(frame.originMm),
      b: xyz(frame.tangent),
      c: xyz(frame.normal),
      p0: rib.thicknessMm(),
      p1: rib.reversed ? -rib.depthMm() : rib.depthMm(),
      p2: rib.draftAngleDeg(),
      profileLoopCount: 1,
      flags: FeatureGraphOpCode.RIB_FLAG_OPEN_WEB | side
    }));
    return true;
  }

  /** The hole, or each hole of its bolt circle, drilled in from its own plane. */
  static function addHole(state:FeatureGraphBuildState, hole:PartHoleDraft, parent:FeatureGraphImportedMesh):Bool {
    final plane = hole.placementPlane;
    if (plane == null) return false;
    function length(key:String):Float return PartDraftFields.lengthMm(hole.field(key)?.text ?? "") ?? Math.NaN;
    function angle(key:String):Float return PartDraftFields.angleDeg(hole.field(key)?.text ?? "") ?? Math.NaN;
    final span = extentAlong(parent.xyz, plane.normal);
    final margin = Math.max(0.25, 1e-3 * Math.max(1.0, span));
    final depth = hole.throughAll ? span : length("depth");
    final radius = length("diameter") * 0.5;
    final x = length("x");
    final y = length("y");
    if (!Math.isFinite(x + y)) return false;
    final recess = switch PartFeatureSemantics.resolveHoleRecess(radius, depth, {
      style: hole.style,
      recessDiameter: length("recess_diameter"),
      recessDepth: length("recess_depth"),
      includedAngleDeg: angle("included_angle")
    }) {
      case Ok(value): value;
      case Err(_): return false;
    };
    var flags = FeatureGraphOpCode.HOLE_FLAG_NONE;
    var recessRadius = 0.0;
    var recessSize = 0.0;
    switch recess {
      case HolePlain:
      case HoleCounterbore(wide, deep):
        flags = FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE;
        recessRadius = wide;
        recessSize = deep;
      case HoleCountersink(wide, degrees, _):
        flags = FeatureGraphOpCode.HOLE_FLAG_COUNTERSINK;
        recessRadius = wide;
        recessSize = degrees;
    }
    var centers = [{x: x, y: y}];
    if (hole.boltCircleEnabled) {
      final count = DimensionInput.parse(hole.field("count")?.text ?? "", ParameterKind.Count, "mm");
      switch PartFeatureSemantics.resolveBoltCircle(length("bolt_circle_diameter"), null,
        count.ok ? Math.fround(count.canonical) : Math.NaN, angle("start_angle"), angle("span_angle")) {
        case Ok(circle) if (circle != null): centers = PartFeatureSemantics.boltCircleHoleCenters(x, y, circle);
        default: return false;
      }
    }
    for (center in centers) {
      _ = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.HOLE, {
        target: state.ops.length - 1,
        a: xyz(plane.toWorld(Vector(center.x, center.y, 0.0)).add(plane.normal.scale(margin))),
        b: xyz(plane.normal.scale(-1.0).normalized()),
        c: {x: recessSize, y: margin, z: 0.0},
        p1: depth + margin * (hole.throughAll ? 2.0 : 1.0),
        p2: radius,
        p3: recessRadius,
        flags: flags
      }));
    }
    return true;
  }

  static function extentAlong(xyz:ReadonlyArray<Float>, axis:Vector):Float {
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (vertex in 0...Math.floor(xyz.length / 3)) {
      final at = xyz[vertex * 3] * axis.x + xyz[vertex * 3 + 1] * axis.y + xyz[vertex * 3 + 2] * axis.z;
      low = Math.min(low, at);
      high = Math.max(high, at);
    }
    return high - low;
  }

  // --- Running ---------------------------------------------------------------------------------

  internal function previewFast(part:HxonPartProject):Bool {
    final draft = part.featureDraft;
    final doc = part.current.partDocument;
    if (
      draft == null || doc == null || part.pickingEdges || draft.replacement
        != null // The mesh backend skips face stretches and shaped fillets, so only the exact kernel can show them.
        || draft.brep != null
    ) {
      return part.previewFeature();
    }
    if (doc.part.length_unit != "mm") {
      part.recordExactFallbackCount();
      return part.previewFeature();
    }
    HxonPartDraftSupport.clearFailure(part);
    occtWorker.cancel();
    part.setExactReconciling(false);
    // Refuse here what would be refused on commit, so that the preview never shows it.
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        HxonPartDraftSupport.failEdit(part, draft.featureId, reason);
        return false;
    };
    final whole = drawnOnParent(draft) ? null : loweredProgram(part, doc, source, draft.input.id);
    final program = whole ?? parentProgram(part, doc, draft);
    if (program == null) {
      part.recordExactFallback();
      return part.previewFeature();
    }
    final session = previewSession ?? ManifoldPreviewSession();
    previewSession = session;
    var shown = true;
    fastWorker.submit(part.previewScheduler, () -> session.execute(program, {flags: FeatureGraph.LOD_PREVIEW}),
      result -> shown = applyResult(part, result, draft, source), null, "manifold-preview");
    return shown;
  }

  /**
   * Show a finished run of what `source` commits. The draft is not left pending: the exact preview that would follow drops
   * everything the next tick can reuse.
   */
  static function applyResult(part:HxonPartProject, result:Result<ManifoldPreview, String>, draft:PartFeatureDraft,
      source:String):Bool {
    if (part.featureDraft != draft) return false;
    switch result {
      case Ok(run):
        final id = part.objectId;
        final key = id + ":fast:" + part.revision + ":" + part.nextPreviewSerial();
        final mesh = FastPreviewMesh(id, "preview", id, run.mesh, run.bounds, run.volume, run.triangleCount,
          run.skippedBrepOps, run.watertight, run.faceOpMap);
        final built = FastPreviewController.buildScenePreview(id, part.current.sceneTree()[0].label, key, mesh,
          part.scene.sceneObject(id), LengthUnit.METRES_PER_MM);
        final doc = part.current.partDocument;
        if (doc != null) HxonPartDraftSupport.paintMaterial(built.item, doc);
        part.scene.replacePartGeometry(built.item, [key => built.geometry]);
        draft.validSource = source;
        if (run.reusedOps > 0) part.recordFastTemplateHit();
        part.recordFastPreview();
        return true;
      case Err(_):
        part.recordExactFallback();
        return part.previewFeature();
    }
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
        HxonPartDraftSupport.failEdit(part, draft.featureId, reason);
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
              HxonPartDraftSupport.showFeature(part, trial, draft.featureId);
              draft.validSource = source;
              part.setFastPreviewActive(false);
              if (onDone != null) onDone(true);
            } catch (failure:Exception) {
              HxonPartDraftSupport.failEdit(part, draft.featureId, failure.message);
              if (onDone != null) onDone(false);
            }
          case Err(reason):
            if (part.featureDraft == draft) HxonPartDraftSupport.failEdit(part, draft.featureId, reason);
            if (onDone != null) onDone(false);
        }
      },
        null, "occt-reconcile");
  }
}
