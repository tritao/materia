package cadkit.ui;

import cadkit.modeling.Plane;
import cadkit.parametric.HxonBlockWriter;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.HxonSketch;
import cadkit.scene.PartSketch;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.FaceWorkplane;
import cadkit.ui.HxonDocumentSession.HxonSceneNode;

/** Sketch selection, creation, drafting, and inline dimension editing for `HxonPartProject`. */
internal class HxonPartSketchSync {
  internal static function sketches(part:HxonPartProject):Array<HxonSceneNode>
    return part.current.sceneTree().filter(node -> node.kind == "constrained"
      && HxonPartDraftSupport.solvedFeature(part.current, node.id) != null);

  internal static function selectSketch(part:HxonPartProject, id:String):Bool {
    if (part.rolledBack || part.editingFeature || !activateSketch(part, id)) return false;
    if (part.focusedStep != null && part.focusedStep?.id != id) {
      part.setFocusedStep(part.timeline.find(step -> step.id == id));
      part.scene.partFocusChanged();
    }
    return true;
  }

  internal static function activateSketch(part:HxonPartProject, id:String):Bool {
    final doc = part.current.partDocument;
    final feature = HxonPartDraftSupport.solvedFeature(part.current, id);
    if (feature == null || doc == null) return false;
    if (part.activeSketch?.id == id) return true;
    part.report("");
    part.selectedSketch = PartSketch.fromFeature(id, feature, doc.part.length_unit, part.revision);
    return true;
  }

  internal static function beginPlaneSketch(part:HxonPartProject, plane:String, openPath:Bool):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack) return false;
    final frame = switch plane {
      case "XY": Plane.XY();
      case "XZ": Plane.XZ();
      case "YZ": Plane.YZ();
      default: return false;
    };
    final label = openPath ? "Path" : "Sketch";
    final labels = part.current.sceneTree().map(n -> n.label);
    final alloc = HxonBlockWriter.nextId(doc, "f", labels, label);
    final w = HxonBlockWriter.block("constrained", '$label ${alloc.number}', alloc.id);
    if (openPath) w.bool("open_path", true);
    final block = w.text("plane", plane).build(true);
    final view = PartSketch(alloc.id, ConstrainedSketch(frame), doc.part.length_unit, part.revision, false,
      openPath:);
    return openDraft(part, HxonSketchDraft(part, view, block));
  }

  internal static function beginDatumPlaneSketch(part:HxonPartProject, datumId:String, openPath:Bool):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack) return false;
    final frame = doc.datumPlane(datumId);
    if (frame == null) return false;
    final label = openPath ? "Path" : "Sketch";
    final alloc = HxonBlockWriter.nextId(doc, "f", part.current.sceneTree().map(n -> n.label), label);
    final w = HxonBlockWriter.block("constrained", '$label ${alloc.number}', alloc.id);
    if (openPath) w.bool("open_path", true);
    final block = w.ref("datum_plane", datumId).build(true);
    final view = PartSketch(alloc.id, ConstrainedSketch(frame), doc.part.length_unit, part.revision, false,
      openPath:);
    return openDraft(part, HxonSketchDraft(part, view, block));
  }

  internal static function beginFaceSketch(part:HxonPartProject, index:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.rolledBack || part.editingFeature || index < 0) return false;
    try {
      final output = doc.document.outputFeature();
      final node = part.current.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
      final alloc = HxonBlockWriter.nextId(doc, "f", part.current.sceneTree().map(n -> n.label), "Face sketch");
      final block = HxonBlockWriter.block("constrained", 'Face sketch ${alloc.number}', alloc.id)
        .ref("support", node.id).rawFields(support.fields()).build(true);
      final view = PartSketch(alloc.id, ConstrainedSketch(support.plane), doc.part.length_unit, part.revision, true);
      return openDraft(part, HxonSketchDraft(part, view, block, node.id));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  internal static function editActiveSketch(part:HxonPartProject):Bool {
    final sketch = part.activeSketch;
    return sketch != null && part.beginFeature(part.timeline.map(step -> step.id).indexOf(sketch.id));
  }

  internal static function beginSketch(part:HxonPartProject):Bool {
    final view = part.activeSketch;
    if (view == null || view.revision != part.revision) return false;
    if (part.binding != null) return true;
    return openDraft(part, HxonSketchDraft(part, view));
  }

  static function openDraft(part:HxonPartProject, next:HxonSketchDraft):Bool {
    if (part.sheetFlatView) _ = part.setSheetFlatView(false);
    HxonPartDraftSupport.holdFailure(part);
    if (part.scene.partEdgeSegments != null) part.scene.partFocusChanged();
    final space = next.view.space;
    part.scene.sketchControllerRef().open(next.draft, () -> space);
    part.binding = next;
    part.report("");
    return true;
  }

  internal static function beginDimension(part:HxonPartProject, id:String):Bool {
    final view = part.activeSketch;
    if (view == null) return false;
    final node = part.current.sceneNode(id);
    if (node != null) {
      final field = HxonSketch.dimensionField(node.kind);
      if (node.parentId != view.id || field == null) return false;
      if (part.current.isReferenceDimension(id)) {
        part.report("Reference dimensions are measured");
        return false;
      }
      if (part.current.inspectorRow(id, field)?.isEditableLiteral != true) {
        part.report(part.current.drivenDimensionProblem());
        return false;
      }
    } else if (part.binding == null) {
      return false;
    }
    part.report("");
    final idle = part.binding == null;
    if (!beginSketch(part)) return false;
    if (!part.scene.sketchControllerRef().beginDimensionEdit(id)) {
      if (idle) cancelSketch(part);
      return false;
    }
    part.dimensionOnly = idle;
    part.typedFrom = part.scene.sketchControllerRef().dimensionText();
    return true;
  }

  /** Enters the number being typed, if any. False leaves it open with the reason in `sketchDimensionError`. */
  internal static function commitDimension(part:HxonPartProject):Bool {
    final controller = part.scene.sketchControllerRef();
    if (controller.editingDimension() == null) return true;
    if (controller.dimensionText() == part.typedFrom) {
      _ = part.scene.sketchKey("Escape");
    } else {
      _ = part.scene.sketchKey("Enter");
    }
    return controller.editingDimension() == null;
  }

  internal static function finishDimension(part:HxonPartProject, apply:Bool):Void {
    if (!part.editingOnlyDimension) return;
    if (!apply) {
      cancelSketch(part);
    } else if (commitDimension(part)) {
      _ = applySketch(part);
    }
  }

  internal static function cancelSketch(part:HxonPartProject):Void {
    if (part.binding == null) return;
    part.scene.sketchControllerRef().close();
    part.binding = null;
    part.dimensionOnly = false;
    HxonPartDraftSupport.clearFailure(part);
    HxonPartDraftSupport.restoreOutput(part);
    HxonPartDraftSupport.restoreFailure(part);
  }

  internal static function applySketch(part:HxonPartProject):Result<Bool, String> {
    final pending = part.binding;
    if (pending == null) return Err("No sketch draft");
    HxonPartDraftSupport.clearFailure(part);
    final result = switch pending.patch(part) {
      case Ok(patch):
        var label = "Edit sketch";
        if (part.creatingSketch) {
          label = if (pending.view.openPath) "Sketch path" else if (pending.view.onOutput) "Sketch on face"
            else "Sketch profile";
        }
        part.publishEdit(label, patch.source, patch);
      case Err(reason): Err(reason);
    };
    switch result {
      case Ok(_): cancelSketch(part);
      case Err(reason):
        HxonPartDraftSupport.failEdit(part, pending.view.id, reason);
        final refused = part.scene.onSketchRefused;
        if (refused != null) refused(part.sketchMessage);
    }
    return result;
  }

  internal static function hasDraftChanges(part:HxonPartProject):Bool {
    final feature = part.featureDraft;
    if (feature != null) return feature.pending || feature.validSource != part.current.source;
    if (!part.editingSketch) return false;
    // The sketch editor changes in place. Subscribe views to its revision.
    final _ = part.scene.sketchRevision();
    final controller = part.scene.sketchControllerRef();
    return controller.editor()?.canUndo() == true
      || (controller.editingDimension() != null && controller.dimensionText() != part.typedFrom);
  }

  internal static function draftLabel(part:HxonPartProject):Null<String> {
    final sketch = part.binding;
    final feature = part.featureDraft;
    if (sketch == null && feature == null) return null;
    final step = sketch == null ? part.historyStep : part.timeline.find(item -> item.id == sketch.view.id);
    if (step != null) return step.label;
    return feature == null ? "new sketch" : "new " + feature.input.kind;
  }
}
