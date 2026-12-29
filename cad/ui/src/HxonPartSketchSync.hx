package materia.cad.ui;

import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import materia.cad.modeling.Plane;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.parametric.HxonFaceSupport;
import materia.cad.parametric.HxonSketch;
import materia.cad.parametric.HxonSketchPatch;
import materia.cad.scene.PartSketch;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.edit.SketchPointerEvent;
import materia.cad.ui.HxonDocumentSession.HxonSceneNode;
import std.document.StructureEdit;
import std.expression.Value;

/** One face region ready to be extruded: `source` gives the part's HXON for a depth in millimetres. */
internal typedef RegionExtrude = {
  final id:String;
  final operation:String;
  final draft:HxonSketchDraft;
  final patch:HxonSketchPatch;
  final source:(Float) -> Result<String, String>;
}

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
    if (part.current.partDocument == null || part.rolledBack || part.editingFeature || index < 0) return false;
    try {
      return openDraft(part, draftOnFace(part, index));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** A new sketch draft on flat face `index`, bound to its persistent name but not opened. Throws when it has none. */
  internal static function draftOnFace(part:HxonPartProject, index:Int):HxonSketchDraft {
    final doc = part.current.partDocument ?? throw Exception("Missing part");
    final output = doc.document.outputFeature();
    final node = part.current.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
    if (node == null) throw Exception("Give the supporting solid a persistent ID first");
    final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
    final alloc = HxonBlockWriter.nextId(doc, "f", part.current.sceneTree().map(n -> n.label), "Face sketch");
    final block = HxonBlockWriter.block("constrained", 'Face sketch ${alloc.number}', alloc.id)
      .ref("support", node.id).rawFields(support.fields()).build(true);
    final view = PartSketch(alloc.id, ConstrainedSketch(support.plane), doc.part.length_unit, part.revision, true);
    return HxonSketchDraft(part, view, block, node.id);
  }

  /**
   * Projects every boundary loop of the draft's own support face, through the draft's Project face tool: the tool looks
   * straight down the face at `inside`, where that face is the nearest. Returns why it could not, or null.
   */
  internal static function projectSupport(pending:HxonSketchDraft, index:Int, inside:Array<Float>):Null<String> {
    final project = pending.draft.projectGeometry;
    if (project == null) return "This face has no solid to project";
    final editor = pending.draft.editor;
    final tool = project(true);
    final space = pending.view.space;
    _ = tool.pick(inside[0], inside[1], v -> {
      final local = space.toLocal(v);
      PerspectiveScreenPoint(local.x, local.y, Math.abs(local.offset));
    });
    if (tool.hovered != index) return "Could not find the face's outline";
    tool.pointerDown(editor, SketchPointerEvent(inside[0], inside[1], 1.0));
    editor.selection.clear();
    return editor.peek().viewEntities().length == 0 ? tool.message : null;
  }

  /** Continues an unopened face draft in the full sketch editor. */
  internal static function openFaceDraft(part:HxonPartProject, pending:HxonSketchDraft):Bool
    return part.current.partDocument != null && !part.rolledBack && !part.editingFeature && openDraft(part, pending);

  /**
   * The HXON of a region pull: the face sketch once `isolate` has reduced it to the region, and an extrusion of it. The
   * draft itself is left as it was, so a refused or cancelled pull goes on from the same drawing.
   */
  internal static function regionExtrude(part:HxonPartProject, pending:HxonSketchDraft, operation:String,
      isolate:(ConstrainedSketch) -> Void):Result<RegionExtrude, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.binding != null) return Err("Finish the current sketch first");
    final editor = pending.draft.editor;
    editor.tool().cancel(editor);
    try {
      final isolated = editor.apply("Region", isolate);
      if (!isolated.ok) return Err(isolated.message);
    } catch (problem:Exception) {
      return Err(problem.message);
    }
    defer editor.undo();
    part.binding = pending;
    defer part.binding = null;
    final patch = try pending.patch(part);
    final label = operation == "pad" ? "Pad" : "Pocket";
    final alloc = HxonBlockWriter.nextId(doc, "b", part.current.sceneTree().map(n -> n.label), label);
    final sketched = try doc.hxon.rebindSource(patch.source, false);
    return Ok({id: alloc.id,
      operation: operation,
      draft: pending,
      patch: patch,
      source: amount -> {
        final block = HxonBlockWriter.block("extrude", '$label ${alloc.number}', alloc.id).ref("source",
          pending.view.id).text("operation", operation).lengthMm("amount", amount).build();
        final staged = try sketched.restructure([StructureEdit.Insert(sketched.document.roots[0], block)]);
        final output = staged.document.roots[0].field("output");
        if (output == null) return Ok(staged.source);
        return switch output.expression {
          case Text(_), Reference(_): Ok((try staged.edit([{field: output, value: Value.Text(alloc.id)}])).source);
          default: Err("Edit the part output expression before adding a feature");
        };
      }
    });
  }

  /** Publishes the sketch and the extrusion together as one undoable edit. */
  internal static function commitRegionExtrude(part:HxonPartProject, extrude:RegionExtrude,
      amountMm:Float):Result<Bool, String> {
    final source = try extrude.source(amountMm);
    // Bound while it installs, so that the saved sketch is checked against the drawn one.
    part.binding = extrude.draft;
    defer part.binding = null;
    final result = part.publishEdit((extrude.operation == "pad" ? "Pad" : "Pocket") + " face region", source,
      extrude.patch, extrude.id);
    if (result is Err(_)) HxonPartDraftSupport.clearFailure(part);
    return result;
  }

  /** Opens the pull as a depth draft with a live preview; applying it publishes sketch and extrusion together. */
  internal static function beginRegionDraft(part:HxonPartProject, extrude:RegionExtrude):Void {
    final length = PartLengthDraft(part.current, extrude.id, extrude.operation, extrude.source);
    length.setInput("5 mm", false);
    _ = part.focusStep(-1);
    HxonPartDraftSupport.holdFailure(part);
    part.setFeatureDraft(PartFeatureDraft(length));
    _ = part.previewFeature();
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
