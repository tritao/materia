package materia.cad.sketch.edit;

/** Split: each click applies `SketchOperations.split` at the pointer; the tool stays active. */
class SplitTool implements SketchOperationTool {
  public var lastResult:Null<SketchActionResult> = null;

  public function new() {}

  public function name():String return "split";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void
    lastResult = SketchOperations.split(editor, event.x, event.y, event.pixel);

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function cancel(editor:SketchEditor):Bool return false;
  public function preview():SketchPreview return SketchPreview();
}
