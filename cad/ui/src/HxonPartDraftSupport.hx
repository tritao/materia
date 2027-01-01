package materia.cad.ui;

import materia.cad.Shape;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxon.HxonTimelineStep;
import materia.cad.parametric.HxonReferenceRepair;
import materia.cad.parametric.HxonReferenceRepair.HxonPickTarget;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.PartSketch;
import materia.project.Appearance;
import materia.material.MaterialLibrary;
import materia.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import std.document.Block;

internal typedef PartProjectionOptions = {
  ?preferred:String,
  ?withSketch:Bool,
  ?historyId:String,
  ?serial:Int,
  ?support:DocumentHxon,
  ?overrideShape:Shape
}

/** A refused edit, kept until it is repaired, replaced or discarded. */
internal class PartFailure {

  public function new(public final step:String, public final reason:String, public final source:Null<String>,
      public final picks:Array<HxonPickTarget>,
      public final affected:Array<String>) {}
}

/**
 * Projection, recovery, reference repair, failure tracking, and feature-draft lifecycle support
 * for `HxonPartProject`.
 */
internal class HxonPartDraftSupport {
  /** The side of the square a view frames while a part has no geometry, in metres. */
  static inline final EMPTY_VIEW_SIZE:Float = 0.1;

  internal static function loadPart(source:String, ?onFailure:(String) -> Void):HxonDocumentSession {
    return switch HxonDocumentSession.openPart(source, onFailure:) {
      case Ok(session): session;
      case Err(reason): throw Exception(reason);
    };
  }

  internal static function openSupport(source:String, issues:Array<HxonPickTarget>):HxonDocumentSession {
    final support = switch HxonReferenceRepair.preview(source, issues[0].producer,
      HxonDocumentSession.activePartExtensions()) {
        case Ok(part): part;
        case Err(reason): throw Exception('Could not open the part before ${issues[0].producer}: $reason');
      };
    return HxonDocumentSession.adoptPart(support);
  }

  internal static function solvedFeature(session:HxonDocumentSession, id:String):Null<ConstrainedSketchFeature> {
    final feature = session.partDocument?.featureByBlockId(id);
    if (!(feature is ConstrainedSketchFeature) || !feature.active) return null;
    return feature.solvedSketch() == null ? null : feature;
  }

  internal static function meshCenter(shape:Shape):Array<Float> {
    final bounds = shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return [(low.get_x() + high.get_x()) / 2, (low.get_y() + high.get_y()) / 2, (low.get_z() + high.get_z()) / 2];
  }

  internal static function project(session:HxonDocumentSession, revision:Int, ?options:PartProjectionOptions) {
    final preferred = options?.preferred;
    final withSketch = options?.withSketch ?? true;
    final historyId = options?.historyId;
    final serial = options?.serial ?? 0;
    final support = options?.support;
    final overrideShape = options?.overrideShape;
    final part = support ?? session.partDocument ?? throw Exception("Missing part projection");
    final root = session.sceneTree()[0];
    final id = "part:" + root.id;
    final key = id + ":" + revision + ":" + part.document.rollbackIndex + ":" + serial;
    if (overrideShape == null && part.document.featureCount() == 0) {
      final empty = SceneObjectData {
        id, label = root.label, type = "cad-preview", meshSnapshot = key, x = 0.0, y = 0.0, z = 0.0,
        width = EMPTY_VIEW_SIZE, height = EMPTY_VIEW_SIZE, depth = CadSceneGeometry.MIN_SCENE_SIZE,
        red = 0.54, green = 0.62, blue = 0.71, visible = false, mass = 0.0, dynamicBody = false,
        collisionEnabled = false
      };
      return {item: empty, meshes: [key => GeometryData()], activeSketch: null};
    }
    var visible = true;
    final shape = if (overrideShape != null) overrideShape else {
      var feature = historyId == null ? part.document.displayedFeature() : part.featureByBlockId(historyId);
      if (historyId != null && feature is ConstrainedSketchFeature) {
        // The shared sketch editor draws the evolving profile. Only show its supporting geometry.
        visible = feature.support != null;
        feature = feature.support ?? feature;
      }
      feature?.currentShape() ?? throw Exception("Feature has no evaluated shape");
    };
    final scale = part.document.metresPerUnit;
    final center = meshCenter(shape);
    final size = CadSceneGeometry.dimensionsOf(shape, scale);
    final meshes = Map<String, GeometryData>();
    // A guide has no triangles. Its exact sketch curves are drawn by the shared overlay.
    final wire = shape.kind() == CadKit.ShapeKind.Wire;
    if (wire) visible = false;
    meshes.set(key, wire ? GeometryData() : CadSceneGeometry.fromMesh(shape.tessellate(0.00008 / scale, 0.4), shape,
      center, scale));
    final item = SceneObjectData {
      id, label = root.label, type = "cad-preview", meshSnapshot = key,
      x = center[0] * scale, y = center[1] * scale, z = center[2] * scale,
      width = size.width, height = size.height, depth = size.depth,
      red = 0.54, green = 0.62, blue = 0.71, visible, mass = 0.0, dynamicBody = false, collisionEnabled = false
    };
    paintMaterial(item, part);
    var activeSketch:Null<PartSketch> = null;
    if (withSketch) {
      for (node in session.sceneTree()) {
        if (node.kind != "constrained" || (preferred != null && preferred != node.id)) continue;
        final solved = solvedFeature(session, node.id);
        if (solved == null) continue;
        activeSketch = PartSketch.fromFeature(node.id, solved, part.part.length_unit, revision);
        break;
      }
    }
    if (preferred != null && activeSketch == null) throw Exception("The active sketch is no longer solved");
    return {item: item, meshes: meshes, activeSketch: activeSketch};
  }

  /** Shows the material of the part's displayed solid. A part without one, or with an unknown one, keeps its colour. */
  internal static function paintMaterial(item:SceneObjectData, doc:DocumentHxon):Void {
    final output = doc.document.outputFeature();
    final body = doc.bodies.find(entry -> entry.output == output);
    final authored = PartMaterialDropper.authoredMaterial(doc, body?.name);
    final material = authored == null ? null : MaterialLibrary.resolve(authored);
    if (material == null) return;
    final color = material.visual.baseColor;
    item.red = color[0];
    item.green = color[1];
    item.blue = color[2];
    item.appearance = Appearances.forMaterial(material.id);
    item.materialId = material.id;
  }

  /** Shows the committed solid again for a draft that was brought back to doing nothing. */
  internal static function showAtRest(part:HxonPartProject):Bool {
    final draft = part.featureDraft;
    if (draft == null) return false;
    part.fastPreview.clearCache(part);
    part.setFastPreviewActive(false);
    clearFailure(part);
    draft.validSource = null;
    final shown = project(part.current, part.revision, {withSketch: false, serial: part.nextPreviewSerial()});
    part.scene.replacePartGeometry(shown.item, shown.meshes);
    return true;
  }

  internal static function enterRecovery(part:HxonPartProject, issues:Array<HxonPickTarget>):Void {
    part.recovery = issues;
    final doc = part.current.partDocument ?? throw Exception("Missing support");
    final steps:Array<HxonTimelineStep> = [];
    function add(block:Block):Void {
      final id = block.id ?? doc.hxon.blockPath(block);
      final active = block.field("active") == null
        || !doc.hxon.model.resolve(doc.hxon.blockPath(block) + ".active").match(Ok(Boolean(false)));
      steps.push({id: id, label: block.labels[0] ?? id, kind: block.kind, active: active, nativeIndex: -1});
    }
    for (block in doc.hxon.binding.document.roots[0].children) {
      if (block.kind == "body") {
        for (child in block.children) add(child);
      } else if (block.kind != "param") {
        add(block);
      }
    }
    part.setTimeline(steps);
    resetRecovery(part);
  }

  internal static function resetRecovery(part:HxonPartProject):Void {
    part.setFocusedStep(null);
    part.setBrokenPicks(part.recovery.copy());
    part.failedSource = part.current.source;
    part.setFailedStep(part.recovery[0].owner);
    part.report("Repair named references to restore the part");
  }

  internal static function referenceTargets(part:HxonPartProject):Array<HxonPickTarget> {
    if (part.rolledBack || part.editingSketch || part.featureDraft?.pending == true || part.pickingReference) {
      return [];
    }
    if (part.brokenPicks.length > 0) return part.brokenPicks;
    if (part.featureDraft?.replacement != null) return [];
    final id = if (part.failedSource != null) part.failedStep else if (part.editingFeature) null
      else part.focusedStep?.id;
    final doc = part.current.partDocument;
    if (doc == null || id == null) return [];
    final block = doc.blockById(id);
    return block == null ? [] : HxonReferenceRepair.targets(block);
  }

  static function showReferenceSource(part:HxonPartProject, input:PartReferenceDraft):Void {
    final preview = project(part.current, part.revision, {
      withSketch: false,
      serial: part.nextPreviewSerial(),
      support: input.repair.support
    });
    part.scene.replacePartGeometry(preview.item, preview.meshes);
    input.index = -1;
    input.picking = true;
    part.setBrokenPicks(input.before);
    part.setFailedStep(part.brokenPicks.length == 0 ? null : input.id);
    part.failedSource = null;
    part.failureReason = "";
    part.report("");
  }

  internal static function beginReferenceRepair(part:HxonPartProject, id:String):Bool {
    final target = referenceTargets(part).find(t -> t.id == id);
    if (target == null) return false;
    final repair = switch HxonReferenceRepair.open(part.failedSource ?? part.current.source, target.owner, id,
      HxonDocumentSession.activePartExtensions()) {
        case Ok(value): value;
        case Err(reason):
          part.report(reason);
          return false;
      };
    final input = PartReferenceDraft(repair, part.brokenPicks);
    final kept = part.featureDraft == null ? currentFailure(part) : part.heldFailure;
    try showReferenceSource(part, input) catch (problem:Exception) {
      repair.close();
      part.report(problem.message);
      return false;
    }
    part.releaseDraft();
    part.heldFailure = kept;
    final step = part.timeline.find(item -> item.id == target.owner);
    part.setHistoryStep(step);
    part.setFocusedStep(step);
    part.setFeatureDraft(PartFeatureDraft(input));
    part.scene.partFocusChanged();
    return true;
  }

  internal static function previewReplacement(part:HxonPartProject):Bool {
    final input = part.featureDraft?.replacement;
    if (input == null || !input.picking || part.scene.selectedId != part.objectId) return false;
    input.index = input.repair.edge ? part.scene.selectedCadEdgeIndex : (part.scene.pickedFaceInfo()?.index ?? -1);
    return previewFeature(part);
  }

  internal static function repickReference(part:HxonPartProject):Void {
    final draft = part.featureDraft;
    final input = draft?.replacement;
    if (draft == null || input == null || input.picking) return;
    showReferenceSource(part, input);
    draft.validSource = null;
  }

  internal static function rememberFailure(part:HxonPartProject, source:String):Void {
    part.failedSource = source;
    part.setBrokenPicks(HxonReferenceRepair.broken(source, HxonDocumentSession.activePartExtensions()));
  }

  internal static function clearFailure(part:HxonPartProject):Void {
    part.setBrokenPicks([]);
    part.failedSource = null;
    part.setFailedStep(null);
    part.failureReason = "";
    part.setAffected([]);
    part.report("");
  }

  static function currentFailure(part:HxonPartProject):Null<PartFailure> {
    final step = part.failedStep;
    return step == null ? null : PartFailure(step, part.failureReason, part.failedSource, part.brokenPicks,
      part.affected);
  }

  internal static function holdFailure(part:HxonPartProject):Void {
    part.renameStep = null;
    if (part.heldFailure == null) part.heldFailure = currentFailure(part);
    clearFailure(part);
  }

  internal static function restoreFailure(part:HxonPartProject):Void {
    final held = part.heldFailure;
    if (held == null) return;
    part.heldFailure = null;
    part.setFailedStep(held.step);
    part.failureReason = held.reason;
    part.failedSource = held.source;
    part.setBrokenPicks(held.picks);
    part.setAffected(held.affected);
  }

  internal static function markFailure(part:HxonPartProject, id:String):Void {
    part.setFailedStep(id);
    part.failureReason = "";
    part.setAffected(part.current.partDocument?.affectedSteps(id) ?? []);
  }

  internal static function failEdit(part:HxonPartProject, id:String, reason:String):Void {
    if (part.failedStep == null) markFailure(part, id);
    part.report(describeFailure(part, reason));
  }

  internal static function stepFailure(part:HxonPartProject, id:String):Null<String> {
    final picks = part.brokenPicks.filter(pick -> pick.owner == id);
    if (part.failedStep != id && picks.length == 0) return null;
    // Recovery reports what to do in general; the picks say what this step lost.
    var reason = "";
    if (part.failedStep == id && !part.recovering) {
      reason = part.failureReason == "" ? part.sketchMessage : part.failureReason;
    }
    if (reason != "") {
      final step = part.timeline.find(item -> item.id == id);
      final prefix = step == null ? "" : step.label + " • ";
      return prefix != "" && reason.startsWith(prefix) ? reason.removePrefix(prefix) : reason;
    }
    return picks.length == 0 ? "This feature could not be rebuilt"
      : "Lost reference: " + picks.map(pick -> pick.label).join(", ");
  }

  internal static function describeFailure(part:HxonPartProject, reason:String):String {
    final failed = part.timeline.find(step -> part.failedStep == step.id);
    return failed == null ? reason : failed.label + " • " + reason;
  }

  /** Only the mesh is temporary. Keep the live CAD document and undo stack at the committed tip. */
  internal static function showFeature(part:HxonPartProject, session:HxonDocumentSession, id:String):Void {
    final preview = project(session, part.revision, {
      withSketch: false,
      historyId: id,
      serial: part.nextPreviewSerial()
    });
    part.scene.replacePartGeometry(preview.item, preview.meshes);
  }

  internal static function editingBlock(part:HxonPartProject, step:HxonTimelineStep):Null<String> {
    if (part.rolledBack) return "Return to the end of history to edit " + step.label;
    if (!step.active) return "Restore " + step.label + " to edit it";
    if (PartSolidDraft.title(step.kind) != "") return null;
    if (step.kind == "fillet" && part.current.partDocument?.blockById(step.id)?.field("center_face") != null)
      return step.label + " rounds a whole face • it has no dimensions";
    return switch step.kind {
      case "constrained", "extrude", "pad", "pocket", "fillet", "chamfer", "hole", "split", "thread", "rib",
        "sheetFlange",
        "sheetJog", "sheetHem", "sheetCorner", "offset_face":
        null;
      default: step.label + " has no edit form • change its dimensions in the Inspector";
    };
  }

  internal static function beginFeature(part:HxonPartProject, index:Int):Bool {
    if (part.editingFeature || index < 0 || index >= part.timeline.length || part.current.isDisposed) return false;
    final step = part.timeline[index];
    final blocked = editingBlock(part, step);
    if (blocked != null) {
      part.report(blocked);
      return false;
    }
    if (!part.focusStep(index)) return false;
    holdFailure(part);
    try {
      if (step.kind == "constrained") {
        showFeature(part, part.current, step.id);
        part.setHistoryStep(step);
        if (!part.beginSketch()) {
          cancelFeature(part);
          return false;
        }
      } else {
        final reopened = HxonPartFaceAuthoring.reopenDraft(part.current, step.kind, step.id);
        final draft = if (reopened != null) {
          PartFeatureDraft(reopened, part.current.source);
        } else if (step.kind == "hole") {
          PartFeatureDraft(PartHoleDraft(part.current, step.id), part.current.source);
        } else if (step.kind == "split") {
          PartFeatureDraft(PartSplitDraft(part.current, step.id), part.current.source);
        } else if (step.kind == "thread") {
          PartFeatureDraft(PartThreadDraft(part.current, step.id), part.current.source);
        } else if (step.kind == "sheetFlange") {
          final doc = part.current.partDocument;
          final frameOpts = doc == null ? null : HxonPartSheetAuthoring.flangeDraftFrameOptions(doc, step.id);
          PartFeatureDraft(SheetFlangeDraft(part.current, step.id, frameOpts), part.current.source);
        } else if (PartSolidDraft.title(step.kind) != "") {
          PartFeatureDraft(PartSolidDraft(part.current, part.timeline, step.id, step.kind), part.current.source);
        } else {
          PartFeatureDraft(PartLengthDraft(part.current, step.id, step.kind), part.current.source);
        };
        showFeature(part, part.current, step.id);
        part.setHistoryStep(step);
        part.setFeatureDraft(draft);
      }
      return true;
    } catch (failure:Exception) {
      if (part.historyStep != null) cancelFeature(part);
      restoreFailure(part);
      part.report(failure.message);
      return false;
    }
  }

  internal static function previewFeature(part:HxonPartProject):Bool {
    part.fastPreview.clearCache(part);
    part.setFastPreviewActive(false);
    final draft = part.featureDraft;
    final doc = part.current.partDocument;
    if (draft == null || doc == null || part.pickingEdges) return false;
    clearFailure(part);
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        part.setBrokenPicks(draft.replacement?.before ?? []);
        failEdit(part, draft.featureId, reason);
        return false;
    };
    try {
      final trial = loadPart(source, id -> markFailure(part, id));
      defer trial.dispose();
      final solid = draft.solid;
      solid?.validate(trial.partDocument ?? throw Exception("Missing preview"));
      final replacement = draft.replacement;
      if (replacement == null) {
        showFeature(part, trial, draft.featureId);
      } else {
        final preview = project(trial, part.revision, {withSketch: false, serial: part.nextPreviewSerial()});
        part.scene.replacePartGeometry(preview.item, preview.meshes);
        replacement.picking = false;
      }
      draft.validSource = source;
      return true;
    } catch (failure:Exception) {
      final replacement = draft.replacement;
      if (part.failedStep != null && replacement == null) rememberFailure(part, source);
      if (replacement != null) {
        final remaining = HxonReferenceRepair.broken(source, HxonDocumentSession.activePartExtensions());
        if (remaining.find(t -> t.owner == part.failedStep) != null
          && remaining.find(t -> t.id == replacement.repair.target.id) == null) {
          // Other picks on this same feature can still prevent even a partial preview.
          final shown = showRepairedFeature(part, source, replacement.id);
          part.setBrokenPicks(remaining);
          part.failedSource = source;
          replacement.picking = false;
          part.report((shown ? "Feature preview" : "Showing support") + " • " + remaining.length + " remaining");
          return true;
        }
        part.setBrokenPicks(replacement.before);
      }
      failEdit(part, draft.featureId, failure.message);
      return false;
    }
  }

  static function showRepairedFeature(part:HxonPartProject, source:String, id:String):Bool {
    final doc = switch HxonReferenceRepair.preview(source, id, HxonDocumentSession.activePartExtensions()) {
      case Ok(value): value;
      case Err(_): return false;
    };
    defer doc.close();
    try {
      final preview = project(part.current, part.revision, {
        withSketch: false,
        serial: part.nextPreviewSerial(),
        support: doc
      });
      part.scene.replacePartGeometry(preview.item, preview.meshes);
      return true;
    } catch (_:Exception) return false;
  }

  internal static function applyFeature(part:HxonPartProject):Result<Bool, String> {
    final draft = part.featureDraft;
    if (draft == null) return Err("No feature draft");
    if (draft.pending) _ = previewFeature(part);
    final source = draft.validSource;
    if (source == null) return Err(part.sketchMessage);
    var label = "Replace reference";
    if (draft.replacement == null) {
      label = (part.historyStep == null ? "Add " : "Edit ") + draft.input.kind;
    }
    final result = part.publishEdit(label, source, null, draft.featureId);
    switch result {
      case Ok(false): cancelFeature(part);
      case Ok(true): clearFailure(part);
      case Err(reason): failEdit(part, draft.featureId, reason);
    }
    return result;
  }

  internal static function restoreOutput(part:HxonPartProject):Void {
    part.fastPreview.clearCache(part);
    part.setFastPreviewActive(false);
    if (part.historyStep == null && part.featureDraft == null) return;
    final preview = project(part.current, part.revision, {preferred: null, withSketch: false});
    part.scene.replacePartGeometry(preview.item, preview.meshes);
    part.setHistoryStep(null);
    part.releaseDraft();
    clearFailure(part);
    restoreFailure(part);
  }

  internal static function applyDraft(part:HxonPartProject):Result<Bool, String> {
    if (part.editingSketch) {
      if (!HxonPartSketchSync.commitDimension(part)) return Err(part.scene.sketchControllerRef().dimensionError());
      return part.applySketch();
    }
    return switch applyFeature(part) {
      case Err(""): Err("Finish or cancel this edit first");
      case result: result;
    };
  }

  internal static function cancelFeature(part:HxonPartProject):Void {
    if (part.editingSketch) {
      part.cancelSketch();
    } else {
      restoreOutput(part);
    }
    if (part.recovering) resetRecovery(part);
  }
}
