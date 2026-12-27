package cadkit.ui;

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
  }
}

/**
 * Manifold fast-preview cache and latest-wins async workers for `HxonPartProject`.
 *
 * Accelerates live feature drags with:
 *  1. Zero-reparse `PreparedManifoldGraph` template mutation on drag ticks #2..#N.
 *  2. `OP_MESH_INPUT` frozen-parent prefix caching for pads/pockets downstream of B-Rep ops.
 *  3. Serialized off-thread execution with latest-wins coalescing when `previewScheduler != null`.
 */
internal class HxonPartFastPreview {
  final fastWorker = LatestWinsAsyncWorker<Result<FastPreviewMesh, String>>();
  final occtWorker = LatestWinsAsyncWorker<Result<HxonDocumentSession, String>>();
  var cachedTemplate:Null<CachedFastTemplate> = null;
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

  function tryPreparePrefixCache(part:HxonPartProject, doc:DocumentHxon,
      draft:PartFeatureDraft):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length == null || (length.kind != "pad" && length.kind != "pocket")) return null;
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

  static function tryCacheLoweredTemplate(doc:DocumentHxon, draft:PartFeatureDraft,
      prepared:PreparedManifoldGraph):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length == null || (length.kind != "extrude" && length.kind != "pad" && length.kind != "pocket")) return null;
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

    // 1. Zero-reparse fast path: mutate scalar op slot in-place without rewriting/re-parsing HXON.
    final length = draft.length;
    final tmpl = cachedTemplate;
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
