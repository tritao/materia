package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchSpline;

/**
  Splines: click points, then press Enter or double-click to finish. In mode "control" the clicks are the control points of a cubic B-spline
  (it starts at the first and ends at the last, the others steer it); in mode "fit" (press M to switch) the curve passes through the clicks: the
  spline's control points are made to fit, and each click stays in the sketch as a point held on the curve. A click on an existing point uses it.
 */
class SplineTool implements SketchTool {
  public var mode:String = "control";
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;

  public function new(mode:String = "control") {
    this.mode = mode;
  }

  public function name():String return "spline";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    current = snap;
    if (event.clicks >= 2) {
      finish(editor);
      return;
    }
    if (clicks.length > 0 && distance(clicks[clicks.length - 1], snap) < 1e-9)
      return;
    clicks.push(snap);
  }

  private static function distance(a:SketchSnap, b:SketchSnap):Float
    return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "Enter") {
      return finish(editor);
    }
    if (key == "m" || key == "M") {
      mode = mode == "control" ? "fit" : "control";
      clicks = [];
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

  /** The degree the points so far allow: cubic when there are four or more, otherwise one less than their number. */
  private function degreeFor(count:Int):Int
    return count >= 4 ? 3 : count - 1;

  private function finish(editor:SketchEditor):Bool {
    if (clicks.length < 2)
      return false;
    final held = clicks.copy();
    clicks = [];
    final asFit = mode == "fit";
    final degree = degreeFor(held.length);
    final fitX = [for (snap in held) snap.x];
    final fitY = [for (snap in held) snap.y];
    final fitted = asFit ? SketchSpline.interpolate(fitX, fitY, degree) : null;
    if (asFit && fitted == null)
      return false;
    editor.hud.reset();
    editor.edit("Spline", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      if (!asFit) {
        final controls = [for (snap in held) w.snapped(snap)];
        w.spline(controls, degree);
        return;
      }
      // The fit points stay (an existing point is used as it is); the control points are new.
      final through = [for (snap in held) w.snapped(snap)];
      final spec = fitted;
      if (spec == null) return;
      final controls = [for (index in 0...spec[0].length) w.point(spec[0][index], spec[1][index])];
      final id = w.spline(controls, degree);
      for (index in 0...through.length) {
        // The ends are the curve's own ends: tie them to the end control points instead of searching the curve.
        if (index == 0)
          w.coincident(through[0], controls[0]);
        else if (index == through.length - 1)
          w.coincident(through[index], controls[controls.length - 1]);
        else
          w.pointOn(through[index], id);
      }
    });
    return true;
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
    if (points.length < 2)
      return result;
    var xs = [for (snap in points) snap.x];
    var ys = [for (snap in points) snap.y];
    final degree = degreeFor(points.length);
    if (mode == "control") {
      for (index in 1...points.length)
        result.line(xs[index - 1], ys[index - 1], xs[index], ys[index]);
      if (points.length < degree + 1)
        return result;
    } else {
      final fitted = SketchSpline.interpolate(xs, ys, degree);
      if (fitted == null)
        return result;
      xs = fitted[0];
      ys = fitted[1];
    }
    final steps = 48;
    var previous = SketchSpline.point(xs, ys, degree, 0);
    for (step in 1...steps + 1) {
      final next = SketchSpline.point(xs, ys, degree, step / steps);
      result.line(previous[0], previous[1], next[0], next[1]);
      previous = next;
    }
    return result;
  }
}
