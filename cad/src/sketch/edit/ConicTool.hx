package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConic;

/**
  Conic arcs: click the start, the end, then the apex (where the tangents at the two ends meet); a fourth click, near the curve, sets rho (how far the
  curve bulges towards the apex) by where it lies between the middle of the chord and the apex. Enter or a double click finishes with rho one half, a parabola.
 */
class ConicTool implements SketchTool {
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;

  public function new() {}

  public function name():String return "conic";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    current = snap;
    if (event.clicks >= 2 && clicks.length == 3) {
      create(editor, 0.5);
      return;
    }
    if (clicks.length > 0 && distance(clicks[clicks.length - 1], snap) < 1e-9)
      return;
    clicks.push(snap);
    if (clicks.length == 4) {
      final held = clicks.pop();
      if (held != null) create(editor, rhoFor(held));
    }
  }

  private static function distance(a:SketchSnap, b:SketchSnap):Float
    return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  /** Rho for a shoulder point: its place between the middle of the chord and the apex, as a fraction of that distance. */
  private function rhoFor(shoulder:SketchSnap):Float {
    final mx = (clicks[0].x + clicks[1].x) / 2;
    final my = (clicks[0].y + clicks[1].y) / 2;
    final dx = clicks[2].x - mx;
    final dy = clicks[2].y - my;
    final length2 = dx * dx + dy * dy;
    if (length2 < 1e-24)
      return 0.5;
    final along = ((shoulder.x - mx) * dx + (shoulder.y - my) * dy) / length2;
    return Math.min(0.99, Math.max(0.01, along));
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "Enter" && clicks.length == 3) {
      create(editor, 0.5);
      return true;
    }
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    if (clicks.length == 0)
      return false;
    clicks = [];
    return true;
  }

  private function create(editor:SketchEditor, rho:Float):Void {
    final held = clicks.copy();
    clicks = [];
    editor.hud.reset();
    editor.edit("Conic", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final start = w.snapped(held[0]), end = w.snapped(held[1]), apex = w.snapped(held[2]);
      final id = w.fresh("conic");
      draft.addEntity(materia.cad.sketch.SketchEntity.conic(id, start, apex, end, rho));
    });
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final points = clicks.copy();
    final now = current;
    if (now != null) {
      result.hint = now.hint();
      for (guide in now.guides)
        result.guides.push(guide);
      points.push(now);
    }
    if (points.length == 2) {
      result.line(points[0].x, points[0].y, points[1].x, points[1].y);
    } else if (points.length >= 3) {
      final rho = points.length == 4 ? rhoFor(points[3]) : 0.5;
      final w = SketchConic.weight(rho);
      final control = {
        sx: points[0].x,
        sy: points[0].y,
        px: points[2].x,
        py: points[2].y,
        ex: points[1].x,
        ey: points[1].y
      };
      var previous = SketchConic.point(control, w, 0);
      for (step in 1...49) {
        final next = SketchConic.point(control, w, step / 48);
        result.line(previous[0], previous[1], next[0], next[1]);
        previous = next;
      }
      result.line(points[0].x, points[0].y, points[2].x, points[2].y);
      result.line(points[1].x, points[1].y, points[2].x, points[2].y);
    }
    return result;
  }
}
