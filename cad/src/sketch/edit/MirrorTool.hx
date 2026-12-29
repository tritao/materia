package materia.cad.sketch.edit;

/** Mirror: select what to mirror, choose this tool, then click the line to mirror across (`SketchTransforms.mirror`). */
class MirrorTool implements SketchOperationTool {
  public var lastResult:Null<SketchActionResult> = null;

  public function new() {}

  public function name():String return "mirror";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final pick = editor.picker();
    final hit = pick?.pick(event.x, event.y, event.pixel);
    lastResult = hit == null || hit.kind != "entity"
      ? SketchActionResult.failure("click the line to mirror across") : SketchTransforms.mirror(editor, hit.id);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function cancel(editor:SketchEditor):Bool return false;
  public function preview():SketchPreview return SketchPreview();
}
