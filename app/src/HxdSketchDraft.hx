package app;

import app.editor.SketchDraft;
import cadkit.parametric.HxdSketchPatch;

/** Binds one shared editor draft to its original HXD projection. */
class HxdSketchDraft {
  public final draft:SketchDraft;
  final base:String;
  final view:PartSketch;

  public function new(part:HxdPartProject, view:PartSketch) {
    this.view = view;
    base = part.current.source;
    draft = new SketchDraft(view.sketch, true);
  }

  public function patch(part:HxdPartProject):Result<HxdSketchPatch, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.activeSketch != view || part.revision != view.revision || part.current.source != base)
      return Err("The part changed while editing");
    if (part.scene.sketchRemoval() != null) return Err("Confirm or cancel the removal first");
    if (draft.editor.editingDimension != null) return Err("Press Enter or Escape to finish typing");
    final solved = draft.sketch.solution;
    if (!draft.active || !draft.sketch.isSolved || solved == null) return Err("Resolve the sketch before applying");
    return HxdSketchPatch.build(doc, view.id, view.sketch, draft.sketch.snapshot(), solved);
  }
}
