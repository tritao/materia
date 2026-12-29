package materia.cad.sketch.edit;

/**
  Select, drag and delete. A click selects the point or curve under the pointer (Shift adds or removes); a double
  click on a curve takes the chain it belongs to; a press on a point and a move drags it (the constraints decide how
  far it goes); a press on empty space and a move draws a box, which takes what it encloses when drawn left to right
  and everything it touches when drawn right to left. Delete removes the selection.
 */
class SelectTool implements SketchTool {
  private static inline final DRAG_PIXELS:Float = 3.0;

  /** What the press landed on: "point", "entity", "empty", or null when no button is down. */
  private var pressed:Null<String> = null;
  private var pressedId:Null<String> = null;
  private var startX:Float = 0;
  private var startY:Float = 0;
  private var moved:Bool = false;
  private var currentX:Float = 0;
  private var currentY:Float = 0;

  public function new() {}

  public function name():String return "select";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    startX = event.x;
    currentX = event.x;
    startY = event.y;
    currentY = event.y;
    moved = false;
    final picker = editor.picker();
    final pick = picker?.pick(event.x, event.y, event.pixel);
    if (pick == null) {
      pressed = "empty";
      pressedId = null;
      return;
    }
    if (pick.kind == "entity" && event.clicks >= 2 && picker != null) {
      // A double click takes the whole chain.
      if (!event.shift)
        editor.selection.clear();
      for (id in picker.chain(pick.id))
        editor.selection.addEntity(id);
      pressed = null;
      return;
    }
    pressed = pick.kind;
    pressedId = pick.id;
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    currentX = event.x;
    currentY = event.y;
    if (pressed == null)
      return;
    if (!moved && Math.sqrt((event.x - startX) * (event.x - startX) + (event.y - startY) * (event.y - startY))
      < DRAG_PIXELS * event.pixel) {
      return;
    }
    moved = true;
    final id = pressedId;
    if (editor.dragOnSelect && pressed == "point" && id != null && !isExternalPoint(editor, id)) {
      // Dragging a point selects it, so it is clear what is moving.
      if (!editor.selection.hasPoint(id))
        editor.selection.selectPoint(id, event.shift);
      final targets = Map<String, Array<Float>>();
      targets.set(id, [event.x, event.y]);
      editor.dragTo(targets);
    }
  }

  static function isExternalPoint(editor:SketchEditor, id:String):Bool {
    for (c in editor.peek().viewConstraints()) {
      if (c.kind == "fixed" && c.first == id && c.id.startsWith("ext.")) return true;
    }
    return false;
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {
    final kind = pressed;
    final id = pressedId;
    pressed = null;
    pressedId = null;
    if (kind == null)
      return;
    if (editor.dragOnSelect && kind == "point" && moved) {
      editor.endDrag();
      return;
    }
    if (kind == "empty" && moved) {
      final picker = editor.picker();
      if (picker != null) {
        final crossing = event.x < startX;
        final found = picker.box(startX, startY, event.x, event.y, crossing, event.pixel);
        if (!event.shift)
          editor.selection.clear();
        for (point in found.points)
          editor.selection.addPoint(point);
        for (entity in found.entities)
          editor.selection.addEntity(entity);
      }
      return;
    }
    if (moved)
      return;
    if (kind == "point" && id != null)
      editor.selection.selectPoint(id, event.shift);
    else if (kind == "entity" && id != null)
      editor.selection.selectEntity(id, event.shift);
    else if (!event.shift)
      editor.selection.clear();
  }

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "Delete" || key == "Backspace")
      return editor.deleteSelected();
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    if (pressed == null)
      return false;
    if (editor.dragOnSelect && pressed == "point" && moved)
      editor.cancelDrag();
    pressed = null;
    pressedId = null;
    moved = false;
    return true;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    if (pressed == "empty" && moved) {
      result.box = [
        Math.min(startX, currentX),
        Math.min(startY, currentY),
        Math.max(startX, currentX),
        Math.max(startY, currentY)
      ];
      result.crossing = currentX < startX;
      result.hint = result.crossing ? "selects what the box touches" : "selects what the box encloses";
    }
    return result;
  }
}
