package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;

/**
  Ellipses: click the centre, then the end of the major semi-axis (which also sets its direction), then a point the ellipse passes
  through, whose distance from the major axis is the minor semi-axis. A centre or major end that snaps to a point uses it.
 */
class EllipseTool implements SketchTool {
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;

  public function new() {}

  public function name():String return "ellipse";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    current = snap;
    if (clicks.length == 1 && distance(clicks[0], snap) < 1e-9)
      return;
    clicks.push(snap);
    if (clicks.length < 3)
      return;
    final minor = minorRadius(snap);
    if (minor == null) {
      clicks.pop();
      return;
    }
    final radius:Float = minor;
    if (radius < 1e-9) {
      clicks.pop();
      return;
    }
    final held = clicks.copy();
    clicks = [];
    editor.hud.reset();
    editor.edit("Ellipse", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final centre = w.snapped(held[0]);
      final major = w.snapped(held[1]);
      w.ellipse(centre, major, radius);
    });
  }

  private static function distance(a:SketchSnap, b:SketchSnap):Float
    return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  /** How far a point is from the major axis line, once the centre and major end are chosen. */
  private function minorRadius(at:SketchSnap):Null<Float> {
    if (clicks.length < 2)
      return null;
    final dx = clicks[1].x - clicks[0].x;
    final dy = clicks[1].y - clicks[0].y;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-12)
      return null;
    return Math.abs((at.x - clicks[0].x) * dy - (at.y - clicks[0].y) * dx) / length;
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;

  public function cancel(editor:SketchEditor):Bool {
    if (clicks.length == 0)
      return false;
    clicks = [];
    return true;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    if (now == null)
      return result;
    result.hint = now.hint();
    for (guide in now.guides)
      result.guides.push(guide);
    if (clicks.length == 1) {
      result.line(clicks[0].x, clicks[0].y, now.x, now.y);
    } else if (clicks.length == 2) {
      final minor = minorRadius(now);
      final dx = clicks[1].x - clicks[0].x;
      final dy = clicks[1].y - clicks[0].y;
      if (minor != null && minor > 1e-9) {
        result.ellipses.push(clicks[0].x);
        result.ellipses.push(clicks[0].y);
        result.ellipses.push(Math.sqrt(dx * dx + dy * dy));
        result.ellipses.push(minor);
        result.ellipses.push(Math.atan2(dy, dx));
      }
    }
    return result;
  }
}
