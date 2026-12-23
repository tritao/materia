package cadkit.sketch.edit;

import std.collections.ReadonlyArray;

/** Pull a point or the two ends of a construction line. Shift relocates fixed anchors. */
class MoveTool implements SketchTool {
  var move:Null<SketchMove>;
  var x:Float = 0;
  var y:Float = 0;
  public var message(default, null):String = "";

  public function new() {}
  public function name():String return "move";
  public function pose():Null<cadkit.sketch.SolvedSketch> return move?.pose;

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    cancel(editor);
    final hit = editor.picker()?.pick(event.x, event.y, event.pixel);
    final solved = editor.solution();
    if (hit == null || solved == null) return;
    final sketch = editor.peek();
    var ids:ReadonlyArray<String> = [hit.id];
    if (hit.kind != "point") {
      final edge = sketch.entities().find(e -> e.id == hit.id);
      if (edge == null || !edge.construction || edge.kind != "line") {
        message = "Pick a point or dashed guide";
        return;
      }
      ids = edge.pointIds();
    }
    x = event.x;
    y = event.y;
    try move = new SketchMove(sketch, solved, ids, x, y, event.shift)
    catch (failure:Exception) message = failure.message;
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    final drag = move;
    if (drag == null) return;
    message = "";
    final small = Math.abs(event.x - x) < 3 * event.pixel && Math.abs(event.y - y) < 3 * event.pixel;
    try drag.update(small ? x : event.x, small ? y : event.y)
    catch (failure:Exception) message = failure.message;
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {
    pointerMove(editor, event);
    final drag = move;
    move = null;
    if (drag != null && drag.pose != null) message = drag.commit(editor).message;
  }

  public function cancel(editor:SketchEditor):Bool {
    final pending = move != null;
    move = null;
    message = "";
    return pending;
  }
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function preview():SketchPreview return new SketchPreview();
}
