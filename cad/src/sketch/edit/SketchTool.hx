package materia.cad.sketch.edit;

/**
  A sketch tool: pointer and key events in, edits to the editor out, with
  nothing about windows or rendering. The editor owns the draft, the selection and the undo history; a tool
  holds only what its gesture needs between events.
 */
interface SketchTool {
  public function name():String;
  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void;
  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void;
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void;
  /** A key by name ("Enter", "Delete", …); true when the tool used it. */
  public function key(editor:SketchEditor, key:String):Bool;
  /** Abandons a gesture in progress and returns true; false when there was nothing to abandon (the editor then steps back). */
  public function cancel(editor:SketchEditor):Bool;
  public function preview():SketchPreview;
}
