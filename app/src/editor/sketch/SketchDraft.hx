package app.editor.sketch;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchSession;
import cadkit.sketch.edit.SketchEditor;

/** One unpublished edit, including tools, local history and native picking resources. */
class SketchDraft {
  public final editor:SketchEditor;
  public var projectGeometry:Null<(Bool) -> ProjectGeometryTool>;
  public private(set) var active:Bool = true;

  /** Preserve constraints loaded from the source document during automatic repairs. */
  public final protectSourceConstraints:Bool;
  /** Auto-dimension newly drawn rectangles, circles and fillets. */
  public final dimensionedTools:Bool;
  final protectedConstraints = new Map<String, Bool>();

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
    editor = new SketchEditor(source);
    editor.dragOnSelect = true;
    editor.solveFromAuthored = protectSourceConstraints;
  }

  /** Undo and redo can replace the editor's session. */
  public var sketch:SketchSession {
    get return editor.session;
  }

  public function edit(change:(ConstrainedSketch) -> Void):Bool {
    if (!active) throw new Exception("Sketch draft is closed");
    return editor.edit("Edit", change);
  }

  public function close():Void {
    if (!active) return;
    active = false;
    editor.close();
  }
}
