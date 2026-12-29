import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchBuilder;
import materia.cad.sketch.edit.LineTool;
import materia.cad.sketch.edit.RectangleTool;
import materia.cad.sketch.edit.SelectTool;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchPointerEvent;

/**
  What a sketch costs the user while editing: the work done per pointer move and per click as the sketch grows. Prints one line
  per operation and size (milliseconds per call). Run with `scripts/benchmark-sketch-editor`.
 */
class SketchEditorBenchmark {
  static function grid(rectangles:Int):ConstrainedSketch {
    final s = SketchBuilder();
    final columns = Math.ceil(Math.sqrt(rectangles));
    for (index in 0...rectangles) {
      final x = (index % columns) * 12.0;
      final y = (index / columns).toInt() * 12.0;
      final lines = s.rectangle(x, y, x + 8, y + 6);
      s.horizontal(lines[0]).vertical(lines[1]).horizontal(lines[2]).vertical(lines[3]);
    }
    return s.sketch();
  }

  static function time(label:String, size:Int, repeats:Int, work:(Int) -> Void):Void {
    final started = std.time.Clock.unixTime();
    for (index in 0...repeats)
      work(index);
    final each = (std.time.Clock.unixTime() - started) * 1000.0 / repeats;
    println("editor " + label + " entities=" + size + " ms=" + each.roundTo(3));
  }

  static function event(x:Float, y:Float, clicks:Int = 1):SketchPointerEvent
    return SketchPointerEvent(x, y, 0.05, false, false, clicks);

  public static function main():Void {
    for (rectangles in [12, 50, 250]) {
      final size = rectangles * 4;
      final editor = SketchEditor(grid(rectangles));
      final extent = Math.ceil(Math.sqrt(rectangles)) * 12.0;
      final at = (index:Int) -> [((index * 37) % 1000) / 1000.0 * extent, ((index * 91) % 1000) / 1000.0 * extent];

      time("snap", size, 200, index -> {
        final p = at(index);
        editor.snap(p[0], p[1], 0.05);
      });
      editor.setTool(LineTool());
      editor.pointerDown(event(-5, -5));
      time("line-move", size, 200, index -> {
        final p = at(index);
        editor.pointerMove(event(p[0], p[1]));
      });
      editor.cancel();
      editor.cancel();
      editor.setTool(RectangleTool());
      editor.pointerDown(event(-5, -5));
      time("rectangle-move", size, 200, index -> {
        final p = at(index);
        editor.pointerMove(event(p[0], p[1]));
      });
      editor.cancel();
      editor.cancel();
      editor.setTool(SelectTool());
      time("select-click", size, 100, index -> {
        final p = at(index);
        editor.pointerDown(event(p[0], p[1]));
        editor.pointerUp(event(p[0], p[1]));
      });
      // Drag one corner a long way in small steps.
      editor.selection.clear();
      editor.pointerDown(event(8, 6));
      time("drag-step", size, 50, index -> editor.pointerMove(event(8 + index * 0.2, 6 + index * 0.1)));
      editor.pointerUp(event(18, 11));
      time("rectangle-draw", size, 5, index -> {
        editor.setTool(RectangleTool());
        editor.pointerDown(event(-20 - index * 15, -20));
        editor.pointerDown(event(-10 - index * 15, -10));
        editor.setTool(SelectTool());
      });
      time("undo", size, 5, index -> editor.undo());
      time("check", size, 3, index -> editor.check());
      time("hud-fields", size, 200, index -> editor.hud.fields());
      editor.close();
    }
  }
}
