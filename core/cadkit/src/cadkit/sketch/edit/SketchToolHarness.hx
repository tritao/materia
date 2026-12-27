package cadkit.sketch.edit;

/**
  Scripted pointer and key input for a `SketchEditor`, with no viewport: the way tools are tested, and the way
  app tests can drive a sketch. Coordinates are sketch coordinates; `pixel` is the sketch units one screen pixel
  covers (so a 3 px drag threshold is `3 * pixel`).
 */
class SketchToolHarness {
  public final editor:SketchEditor;
  public var pixel:Float;
  /** Whether Ctrl is held for the events that follow (it turns snapping off). */
  public var ctrl:Bool = false;

  public function new(editor:SketchEditor, pixel:Float = 0.05) {
    this.editor = editor;
    this.pixel = pixel;
  }

  private function event(x:Float, y:Float, shift:Bool = false, clicks:Int = 1):SketchPointerEvent
    return new SketchPointerEvent(x, y, pixel, shift, ctrl, clicks);

  public function click(x:Float, y:Float, shift:Bool = false):SketchToolHarness {
    editor.pointerDown(event(x, y, shift));
    editor.pointerUp(event(x, y, shift));
    return this;
  }

  public function doubleClick(x:Float, y:Float, shift:Bool = false):SketchToolHarness {
    click(x, y, shift);
    editor.pointerDown(event(x, y, shift, 2));
    editor.pointerUp(event(x, y, shift, 2));
    return this;
  }

  /** Press at the first point, move through `steps` intermediate points, release at the last. */
  public function drag(x0:Float, y0:Float, x1:Float, y1:Float, steps:Int = 5, shift:Bool = false):SketchToolHarness {
    editor.pointerDown(event(x0, y0, shift));
    for (step in 1...steps + 1)
      editor.pointerMove(event(x0 + (x1 - x0) * step / steps, y0 + (y1 - y0) * step / steps, shift));
    editor.pointerUp(event(x1, y1, shift));
    return this;
  }

  public function move(x:Float, y:Float):SketchToolHarness {
    editor.pointerMove(event(x, y));
    return this;
  }

  public function key(name:String):SketchToolHarness {
    editor.keyDown(name);
    return this;
  }
}
