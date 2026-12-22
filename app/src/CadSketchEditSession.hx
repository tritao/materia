package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchSession;
import app.editor.SketchDraft;

/** Isolated constrained-sketch draft attached to a persistent editor CAD session. */
class CadSketchEditSession {
  public final feature:Null<ConstrainedSketchFeature>;
  public final draft:SketchDraft;
  public final isNew:Bool;
  public var editor(get, never):cadkit.sketch.edit.SketchEditor;
  function get_editor():cadkit.sketch.edit.SketchEditor return draft.editor;
  public var active(get, never):Bool;
  function get_active():Bool return draft.active;
  public var sketch(get, never):SketchSession;
  function get_sketch():SketchSession return draft.sketch;

  final owner:CadDocumentSession;

  public function new(owner:CadDocumentSession, ?feature:ConstrainedSketchFeature, ?initialSketch:ConstrainedSketch) {
    if (owner == null || (feature == null
      && initialSketch == null)) throw "CAD sketch edit sessions require an owner and a feature or draft";
    if (feature != null
      && feature.document != owner.document) throw "constrained sketch feature belongs to a different CAD session";
    this.owner = owner;
    this.feature = feature;
    isNew = feature == null;
    var source = initialSketch;
    if (source == null && feature != null) source = feature.sketch();
    if (source == null) throw "CAD sketch edit sessions require an authored sketch";
    draft = new SketchDraft(source);
  }

  /** Solve an isolated edit while leaving the published document untouched. */
  public function edit(change:ConstrainedSketch->Void):Bool {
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
