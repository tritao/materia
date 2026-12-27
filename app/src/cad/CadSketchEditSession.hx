package app.cad;

import app.editor.sketch.SketchDraft;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchSession;

/** Isolated constrained-sketch draft attached to a persistent editor CAD session. */
class CadSketchEditSession {
  public final feature:Null<ConstrainedSketchFeature>;
  public final draft:SketchDraft;
  public final isNew:Bool;
  public var editor:cadkit.sketch.edit.SketchEditor {
    get return draft.editor;
  }
  public var active:Bool {
    get return draft.active;
  }
  public var sketch:SketchSession {
    get return draft.sketch;
  }

  final owner:CadDocumentSession;

  public function new(owner:CadDocumentSession, ?feature:ConstrainedSketchFeature, ?initialSketch:ConstrainedSketch) {
    if (owner == null || (feature == null
      && initialSketch == null)) {
      throw "CAD sketch edit sessions require an owner and a feature or draft";
    }
    if (feature != null
      && feature.document != owner.document) {
      throw "constrained sketch feature belongs to a different CAD session";
    }
    this.owner = owner;
    this.feature = feature;
    isNew = feature == null;
    var source = initialSketch;
    if (source == null && feature != null) source = feature.sketch();
    if (source == null) throw "CAD sketch edit sessions require an authored sketch";
    draft = new SketchDraft(source);
  }

  /** Solve an isolated edit while leaving the published document untouched. */
  public function edit(change:(ConstrainedSketch) -> Void):Bool {
    return draft.edit(change);
  }

  /** Apply the current solved draft through document recompute and result publication. */
  public function apply():Void {
    ensureActive();
    var target = feature;
    if (target == null) throw "new sketch drafts must be applied through the editor document history";
    final targetFeature = target;
    if (!sketch.isSolved) throw "cannot apply a sketch draft with conflicting or invalid constraints";
    owner.perform(_ -> {
      targetFeature.replaceSketch(sketch.snapshot());
      owner.document.recompute();
    });
    draft.close();
  }

  /** Discard the isolated draft without changing the authored document. */
  public function cancel():Void {
    ensureActive();
    draft.close();
  }

  function ensureActive():Void {
    if (!active) throw "CAD sketch edit session is no longer active";
  }
}
