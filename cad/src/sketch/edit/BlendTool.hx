package materia.cad.sketch.edit;

/**
  Blend curve: click near the end of one curve, then near the end of another; a spline joins them leaving each smoothly (`SketchOperations.blend`).
  `continuity` is "g1" (same direction) or "g2" (same direction and curvature); press 2 to switch.
 */
class BlendTool implements SketchTool {
  public var continuity:String = "g1";
  public var lastResult:Null<SketchActionResult> = null;
  private var pickedX:Float = 0;
  private var pickedY:Float = 0;
  private var picked:Bool = false;

  public function new(continuity:String = "g1") {
    this.continuity = continuity;
  }

  public function name():String return "blend";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (!picked) {
      pickedX = event.x;
      pickedY = event.y;
      picked = true;
      lastResult = null;
      return;
    }
    picked = false;
    lastResult = SketchOperations.blend(editor, pickedX, pickedY, event.x, event.y, event.pixel, continuity);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "2") {
      continuity = continuity == "g1" ? "g2" : "g1";
      return true;
    }
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    final was = picked;
    picked = false;
    return was;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.hint = continuity == "g1" ? "G1 blend" : "G2 blend";
    return result;
  }
}
