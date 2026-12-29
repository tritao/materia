package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;

/**
  Offset: click a curve (it and everything joined to it is the chain), then click the side to offset to; the distance is how far that
  second click is from the chain, unless `distance` is set (or locked in the HUD). Press F to flip the offset side. Escape drops the chosen chain.
 */
class OffsetTool implements SketchHudTool implements SketchOperationTool {
  public var distance:Float = 0;
  public var flip:Bool = false;
  public var lastResult:Null<SketchActionResult> = null;
  private var pickedX:Float = 0;
  private var pickedY:Float = 0;
  private var picked:Bool = false;
  private var cursorX:Float = 0;
  private var cursorY:Float = 0;
  private var lockedDistance:Null<Float> = null;
  private var measuredDistance:Float = 0;

  public function new(distance:Float = 0) {
    this.distance = distance;
  }

  public function name():String return "offset";

  public function toggleFlip():Void {
    flip = !flip;
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    if (!picked) return [];
    final fallback = distance > 0 ? distance : measuredDistance;
    final shown = lockedDistance ?? fallback;
    return [HudField("distance", "Distance", ParameterKind.Length, shown, lockedDistance != null)];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (index == 0 && input.shown > 0) lockedDistance = input.shown;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (index == 0) lockedDistance = null;
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    if (!picked) return false;
    return applyOffset(editor, cursorX, cursorY, 0.05);
  }

  private function applyOffset(editor:SketchEditor, sideX:Float, sideY:Float, pixel:Float):Bool {
    final targetX = flip ? 2 * pickedX - sideX : sideX;
    final targetY = flip ? 2 * pickedY - sideY : sideY;
    final amount = lockedDistance ?? distance;
    picked = false;
    lockedDistance = null;
    editor.hud.reset();
    lastResult = SketchOperations.offset(editor, pickedX, pickedY, pixel, amount, targetX, targetY);
    return lastResult?.ok == true;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (!picked) {
      pickedX = event.x;
      pickedY = event.y;
      cursorX = event.x;
      cursorY = event.y;
      measuredDistance = 0;
      picked = true;
      lastResult = null;
      return;
    }
    _ = applyOffset(editor, event.x, event.y, event.pixel);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    cursorX = event.x;
    cursorY = event.y;
    if (picked) {
      final dx = event.x - pickedX;
      final dy = event.y - pickedY;
      measuredDistance = Math.sqrt(dx * dx + dy * dy);
    }
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (picked && (key == "f" || key == "F")) {
      flip = !flip;
      return true;
    }
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    final was = picked;
    picked = false;
    lockedDistance = null;
    flip = false;
    return was;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    if (!picked) {
      result.hint = "Click a curve or closed loop to offset";
      return result;
    }
    final targetX = flip ? 2 * pickedX - cursorX : cursorX;
    final targetY = flip ? 2 * pickedY - cursorY : cursorY;
    result.guides.push(pickedX);
    result.guides.push(pickedY);
    result.guides.push(targetX);
    result.guides.push(targetY);
    result.hint = flip ? "Offset flipped (F to flip back)" : "Click offset side (F to flip)";
    return result;
  }
}
