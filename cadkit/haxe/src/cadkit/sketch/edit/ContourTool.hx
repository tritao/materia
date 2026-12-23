package cadkit.sketch.edit;

/** Confirm a complete contour or guide before removing it in one draft edit. */
class ContourTool implements SketchTool {
  public var removal(default, null):Null<ContourRemoval>;
  public var message(default, null):String = "";
  var original:Null<cadkit.sketch.ConstrainedSketch>;

  public function new() {}
  public function name():String return "contour";
  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    cancel(editor);
    final solved = editor.solution();
    if (solved == null) return;
    final sketch = editor.peek();
    final geometry = cadkit.sketch.SketchGeometry.build(sketch, solved);
    defer geometry.close();
    final hit = geometry.nearest(event.x, event.y, event.pixel * SketchPicker.TOLERANCE_PIXELS);
    if (hit == null) return;
    switch ContourRemoval.plan(sketch, hit.entity) {
      case Err(reason): message = reason;
      case Ok(plan):
        original = sketch;
        removal = plan;
        message =
          'Remove ${plan.edges.length} curve(s), ${plan.points.length} point(s), ${plan.constraints.length} constraint(s)?';
    }
  }
  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool {
    final plan = removal;
    if (key != "Enter" || plan == null) return false;
    final valid = original == editor.peek();
    cancel(editor);
    message = valid ? editor.apply("Remove contour", plan.remove).message : "Pick the contour again";
    return true;
  }
  public function cancel(editor:SketchEditor):Bool {
    final pending = removal != null;
    removal = null;
    original = null;
    message = "";
    return pending;
  }
  public function preview():SketchPreview return new SketchPreview();
}
