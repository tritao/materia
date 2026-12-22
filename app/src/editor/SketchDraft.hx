package app.editor;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchSession;
import cadkit.sketch.edit.SketchEditor;

/** One unpublished edit, including tools, local history and native picking resources. */
class SketchDraft {
  public final editor:SketchEditor;
  public var active(default, null):Bool = true;

  public function new(source:ConstrainedSketch) {
    editor = new SketchEditor(source);
  }

  /** Undo and redo can replace the editor's session. */
  public var sketch(get, never):SketchSession;
  function get_sketch():SketchSession return editor.session;

  public function edit(change:ConstrainedSketch->Void):Bool {
    if (!active) throw new Exception("Sketch draft is closed");
    return editor.edit("Edit", change);
  }

  public function close():Void {
    if (!active) return;
    active = false;
    editor.close();
  }
}
