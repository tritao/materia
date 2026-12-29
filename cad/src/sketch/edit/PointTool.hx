package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;

/** Points: each click puts one down (held on a midpoint or curve it snaps to) and selects it. */
class PointTool implements SketchTool {
  private var current:Null<SketchSnap> = null;

  public function new() {}

  public function name():String return "point";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    if (snap.pointId != null) {
      // A point is already there.
      editor.selection.selectPoint(snap.pointId);
      return;
    }
    final made:Array<String> = [];
    editor.edit("Point", function(draft:ConstrainedSketch):Void made.push(SketchDraftWriter(draft).snapped(snap)));
    editor.selection.clear();
    for (id in made)
      editor.selection.addPoint(id);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function cancel(editor:SketchEditor):Bool return false;

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    if (now != null) {
      result.hint = now.hint();
    }
    return result;
  }
}
