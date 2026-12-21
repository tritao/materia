package cadkit.sketch.edit;

/**
	The one Dimension tool: click what to dimension (a line, a circle or arc, two points, a point and a line, two lines),
	then click empty space to place it; the dimension starts at the measured value and is then ready to be typed over.
	M changes the kind where there is a choice (aligned, horizontal or vertical; radius or diameter; an arc's length).
	A dimension that would repeat what is already held is made a reference (measured) dimension.
*/
class DimensionTool implements SketchTool {
  /** The constraint just made, for the field that asks for its value; null until one is. */
  public var lastCreated:Null<String> = null;
  /** What the last attempt said (an error, or why a reference was made); empty when all is well. */
  public var message:String = "";
  private var mode:Int = 0;

  public function new() {}

  public function name():String return "dimension";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    var picker = editor.picker();
    var pick = picker == null ? null : picker.pick(event.x, event.y, event.pixel);
    if (pick != null) {
      // Picking adds to what will be dimensioned (up to two items).
      var chosen = editor.selection.points().length + editor.selection.entities().length;
      if (chosen >= 2)
        editor.selection.clear();
      if (pick.kind == "point")
        editor.selection.addPoint(pick.id);
      else
        editor.selection.addEntity(pick.id);
      return;
    }
    commit(editor);
  }

  /** Dimensions what is selected (a click on empty space does this, and so does Enter). */
  private function commit(editor:SketchEditor):Void {
    var result = SketchDimensions.create(editor, mode);
    message = result.message;
    lastCreated = result.ok ? result.created : null;
    mode = 0;
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    switch key {
      case "m", "M", "Tab":
        var count = SketchDimensions.modes(editor);
        mode = count <= 1 ? 0 : (mode + 1) % count;
        return true;
      case "Enter":
        commit(editor);
        return true;
      default:
        return false;
    }
  }

  public function cancel(editor:SketchEditor):Bool {
    if (editor.selection.isEmpty())
      return false;
    editor.selection.clear();
    mode = 0;
    return true;
  }

  public function preview():SketchPreview {
    var result = new SketchPreview();
    result.hint = message != "" ? message : "click what to dimension, then empty space to place it";
    return result;
  }
}
