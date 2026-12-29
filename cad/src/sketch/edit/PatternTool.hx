package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;

/** Repeat a selection around a picked center or along a two-click displacement. */
class PatternTool implements SketchHudTool implements SketchOperationTool {
  public var lastResult:Null<SketchActionResult> = null;
  var start:Null<SketchSnap> = null;
  var cursor:Null<SketchSnap> = null;
  var count:Float;
  var locked:Bool = false;

  public function new(final circular:Bool) {
    count = circular ? 4 : 3;
  }

  public function name():String return circular ? "circular-pattern" : "linear-pattern";

  public function hudFields(editor:SketchEditor):Array<HudField>
    return start == null ? [] : [HudField("count", "Total", ParameterKind.Count, count, locked)];

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    // Limit interactive expansion before allocating geometry and solver rows.
    count = input.canonical;
    locked = true;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    count = circular ? 4 : 3;
    locked = false;
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    final origin = start;
    final at = cursor;
    if (origin == null || at == null) return false;
    if (count < 2 || count > 256) {
      lastResult = SketchActionResult.failure("choose a total between 2 and 256");
      return false;
    }
    final total = count.toInt();
    final result = circular
      ? SketchArrays.polar(editor, origin.x, origin.y, SketchArrays.fullTurn(total), total)
      : SketchArrays.linear(editor, at.x - origin.x, at.y - origin.y, total);
    lastResult = result;
    if (result.ok) {
      start = null;
      locked = false;
    }
    return result.ok;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (editor.selection.isEmpty()) {
      lastResult = SketchActionResult.failure("select geometry before choosing a pattern");
      return;
    }
    pointerMove(editor, event);
    if (start == null) {
      lastResult = null;
      start = cursor;
    } else {
      editor.hud.enter();
    }
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    cursor = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool {
    if (key != "Enter" || start == null) return false;
    editor.hud.enter();
    return true;
  }

  public function cancel(editor:SketchEditor):Bool {
    final active = start != null || editor.hud.hasInput();
    start = null;
    cursor = null;
    lastResult = null;
    unlockField(editor, 0);
    return active;
  }

  public function placements(editor:SketchEditor):Null<PatternPreview> {
    final origin = start;
    final at = cursor;
    if (origin == null || at == null || editor.selection.isEmpty()) return null;
    final typed = editor.hud.fields()[0].typed;
    var total = count;
    if (typed != "") {
      final input = DimensionInput.parse(typed, ParameterKind.Count, editor.peek().units, editor.hud.resolve);
      if (!input.ok) return null;
      total = input.canonical;
    }
    if (total < 2 || total > 256 || !Math.isFinite(total)) return null;
    if (!circular && origin.x == at.x && origin.y == at.y) return null;
    return PatternPreview(editor.selection.entities(), editor.selection.points(), total.toInt(),
      circular ? origin.x : at.x - origin.x, circular ? origin.y : at.y - origin.y,
      circular ? SketchArrays.fullTurn(total.toInt()) : 0);
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = cursor;
    final origin = start;
    final at = cursor;
    result.hint = if (origin == null)(if (circular) "Pick center" else "Pick step start") else if (circular)
      "Enter total and press Enter" else "Pick step end";
    if (circular && origin != null) {
      result.snap = origin;
      return result;
    }
    if (origin != null && at != null) result.line(origin.x, origin.y, at.x, at.y);
    return result;
  }
}
