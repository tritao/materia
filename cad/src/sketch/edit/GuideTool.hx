package materia.cad.sketch.edit;

/** Two snapped points define one construction segment. */
class GuideTool implements SketchTool {
  var start:Null<SketchSnap>;
  var cursor:Null<SketchSnap>;

  public function new() {}
  public function name():String return "guide";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    cursor = snap;
    final first = start;
    if (first == null) {
      start = snap;
      return;
    }
    if (first.x == snap.x && first.y == snap.y) return;
    start = null;
    final origin:SketchSnap = first;
    editor.edit("Guide", draft -> {
      final w = SketchDraftWriter(draft);
      final a = w.snapped(origin), b = w.snapped(snap);
      w.line(a, b, true);
      w.fixFree(a, origin);
      w.fixFree(b, snap);
    });
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    cursor = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;

  public function cancel(editor:SketchEditor):Bool {
    final pending = start != null;
    start = null;
    cursor = null;
    return pending;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    final a = start;
    final b = cursor;
    result.snap = b;
    if (b != null) {
      result.hint = b.hint();
      for (value in b.guides) result.guides.push(value);
      if (a != null) result.line(a.x, a.y, b.x, b.y);
    }
    return result;
  }
}
