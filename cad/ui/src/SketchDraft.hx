package materia.cad.ui;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchSession;
import materia.cad.sketch.edit.SketchEditor;

/** One unpublished edit, including tools, local history and native picking resources. */
class SketchDraft {
  public final editor:SketchEditor;
  public var projectGeometry:Null<(Bool) -> ProjectGeometryTool>;
  public private(set) var active:Bool = true;

  /** Preserve constraints loaded from the source document during automatic repairs. */
  public final protectSourceConstraints:Bool;
  /** Auto-dimension newly drawn rectangles, circles and fillets. */
  public final dimensionedTools:Bool;
  final protectedConstraints = Map<String, Bool>();

  /** Automatic repairs must leave constraints from the opening source intact. */
  public function canRepair(ids:Array<String>):Bool {
    for (id in ids) {
      if (protectedConstraints.exists(id)) return false;
    }
    return true;
  }

  public function new(source:ConstrainedSketch, protectSourceConstraints:Bool = false) {
    this.protectSourceConstraints = protectSourceConstraints;
    this.dimensionedTools = protectSourceConstraints;
    if (protectSourceConstraints) {
      for (c in source.constraints()) protectedConstraints.set(c.id, true);
    }
    editor = SketchEditor(source);
    editor.dragOnSelect = true;
    editor.solveFromAuthored = protectSourceConstraints;
  }

  /** Undo and redo can replace the editor's session. */
  public var sketch:SketchSession {
    get return editor.session;
  }

  public function edit(change:(ConstrainedSketch) -> Void):Bool {
    if (!active) throw Exception("Sketch draft is closed");
    return editor.edit("Edit", change);
  }

  public function close():Void {
    if (!active) return;
    active = false;
    editor.close();
  }
}
