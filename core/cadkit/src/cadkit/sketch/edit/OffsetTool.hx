package cadkit.sketch.edit;

/**
  Offset: click a curve (it and everything joined to it is the chain), then click the side to offset to; the distance is how far that
  second click is from the chain, unless `distance` is set. Escape drops the chosen chain.
 */
class OffsetTool implements SketchOperationTool {
  public var distance:Float = 0;
  public var lastResult:Null<SketchActionResult> = null;
  private var pickedX:Float = 0;
  private var pickedY:Float = 0;
  private var picked:Bool = false;

  public function new(distance:Float = 0) {
    this.distance = distance;
  }

  public function name():String return "offset";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (!picked) {
      pickedX = event.x;
      pickedY = event.y;
      picked = true;
      lastResult = null;
      return;
    }
    picked = false;
    lastResult = SketchOperations.offset(editor, pickedX, pickedY, event.pixel, distance, event.x, event.y);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;

  public function cancel(editor:SketchEditor):Bool {
    var was = picked;
    picked = false;
    return was;
  }

  public function preview():SketchPreview return new SketchPreview();
}
