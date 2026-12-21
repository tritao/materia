package cadkit.sketch.edit;

/** Fillet: each click on a corner applies `SketchOperations.fillet` with `size` (<= 0: a quarter of the shorter line); the tool stays active. */
class FilletTool implements SketchTool {
  public var size:Float = 0;
  public var lastResult:Null<SketchActionResult> = null;

  public function new(size:Float = 0) {
    this.size = size;
  }

  public function name():String return "fillet";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void
    lastResult = SketchOperations.fillet(editor, event.x, event.y, event.pixel, size);

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function cancel(editor:SketchEditor):Bool return false;
  public function preview():SketchPreview return new SketchPreview();
}
