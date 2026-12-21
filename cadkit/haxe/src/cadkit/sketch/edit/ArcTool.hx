package cadkit.sketch.edit;

import cadkit.parametric.ParameterKind;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;

/**
	Arcs: in mode "center", click the centre, the start and the end (the arc goes the way the pointer travelled round the
	centre between the start and the end click); in mode "threePoint", click the start, the end and a point the arc
	passes through. M switches. The end of a centre arc is placed on the circle through the start.
*/
class ArcTool implements SketchHudTool {
  public var mode:String = "center";
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;
  /** Signed angle the pointer has travelled round the centre since the start click (centre mode, third step). */
  private var travelled:Float = 0;
  private var lastAngle:Null<Float> = null;
  /** Numbers the user typed and locked (centre mode): the radius in the sketch's unit, and the sweep in radians (always positive; the pointer gives the direction). */
  private var lockedRadius:Null<Float> = null;
  private var lockedSweep:Null<Float> = null;

  public function new(mode:String = "center") {
    this.mode = mode;
  }

  public function name():String return "arc";

  /** The snap with the locked radius (start point) or sweep (end point) applied, in centre mode. */
  private function locked(snap:SketchSnap):SketchSnap {
    if (mode != "center")
      return snap;
    if (clicks.length == 1 && lockedRadius != null) {
      var dx = snap.x - clicks[0].x, dy = snap.y - clicks[0].y, length = Math.sqrt(dx * dx + dy * dy);
      var radius:Float = cast lockedRadius;
      return length < 1e-12 ? new SketchSnap("free", clicks[0].x + radius, clicks[0].y)
        : new SketchSnap("free", clicks[0].x + dx / length * radius, clicks[0].y + dy / length * radius);
    }
    if (clicks.length == 2 && lockedSweep != null) {
      var radius = Math.sqrt((clicks[1].x - clicks[0].x) * (clicks[1].x - clicks[0].x) + (clicks[1].y - clicks[0].y)
        * (clicks[1].y - clicks[0].y));
      var sweep:Float = cast lockedSweep;
      var turn = travelled < 0 ? -sweep : sweep;
      var from = Math.atan2(clicks[1].y - clicks[0].y, clicks[1].x - clicks[0].x);
      return new SketchSnap("free", clicks[0].x + radius * Math.cos(from + turn),
        clicks[0].y + radius * Math.sin(from + turn));
    }
    return snap;
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    if (mode != "center" || current == null)
      return [];
    var now = locked(cast current);
    if (clicks.length == 1) {
      var radius =
        Math.sqrt((now.x - clicks[0].x) * (now.x - clicks[0].x) + (now.y - clicks[0].y) * (now.y - clicks[0].y));
      return [new HudField("radius", "Radius", ParameterKind.Length, radius, lockedRadius != null)];
    }
    if (clicks.length == 2) {
      var from = Math.atan2(clicks[1].y - clicks[0].y, clicks[1].x - clicks[0].x),
        to = Math.atan2(now.y - clicks[0].y, now.x - clicks[0].x);
      var sweep = travelled < 0 ? from - to : to - from;
      while (sweep <= 0) sweep += 2 * Math.PI;
      while (sweep > 2 * Math.PI) sweep -= 2 * Math.PI;
      return [new HudField("sweep", "Sweep", ParameterKind.Angle,
        (lockedSweep != null ? cast(lockedSweep, Float) : sweep) * 180 / Math.PI, lockedSweep != null)];
    }
    return [];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (clicks.length == 1 && input.shown > 0)
      lockedRadius = input.shown;
    else if (clicks.length == 2 && input.canonical > 0 && input.canonical <= 2 * Math.PI)
      lockedSweep = input.canonical;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (clicks.length == 1)
      lockedRadius = null;
    else
      lockedSweep = null;
  }

  /** Acts as the next click at the cursor: the start point after the centre, the end point after that. */
  public function commitFromHud(editor:SketchEditor):Bool {
    if (mode != "center" || current == null || clicks.length < 1)
      return false;
    var snap = locked(cast current);
    advance(editor, snap);
    return true;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    var snap = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    advance(editor, snap);
  }

  private function advance(editor:SketchEditor, snap:SketchSnap):Void {
    current = snap;
    clicks.push(snap);
    if (mode == "center" && clicks.length == 2) {
      travelled = 0;
      lastAngle = angleOf(clicks[0], clicks[1].x, clicks[1].y);
    }
    if (clicks.length < 3)
      return;
    create(editor);
    clicks = [];
    lastAngle = null;
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    current = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    if (mode == "center" && clicks.length == 2) {
      var angle = angleOf(clicks[0], event.x, event.y);
      if (lastAngle != null) {
        var delta = angle - lastAngle;
        while (delta > Math.PI) delta -= 2 * Math.PI;
        while (delta < -Math.PI) delta += 2 * Math.PI;
        travelled += delta;
      }
      lastAngle = angle;
    }
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "m" || key == "M") {
      mode = mode == "center" ? "threePoint" : "center";
      clicks = [];
      return true;
    }
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    if (clicks.length == 0)
      return false;
    lockedRadius = null;
    lockedSweep = null;
    clicks = [];
    lastAngle = null;
    return true;
  }

  private static function angleOf(center:SketchSnap, x:Float, y:Float):Float
    return Math.atan2(y - center.y, x - center.x);

  /**
		The arc the clicks and `extra` describe: centre x, y, radius, start x, y, end x, y and whether it runs clockwise;
		or null. In centre mode the end is `extra` pulled onto the circle through the start.
	*/
  private function shape(point:Null<SketchSnap>):Null<Array<Float>> {
    if (point == null || clicks.length < 2)
      return null;
    var extra:SketchSnap = cast point;
    if (mode == "center") {
      var cx = clicks[0].x, cy = clicks[0].y, sx = clicks[1].x, sy = clicks[1].y;
      var radius = Math.sqrt((sx - cx) * (sx - cx) + (sy - cy) * (sy - cy));
      var along = Math.sqrt((extra.x - cx) * (extra.x - cx) + (extra.y - cy) * (extra.y - cy));
      if (radius <= 0 || along <= 0)
        return null;
      var ex = cx + (extra.x - cx) / along * radius, ey = cy + (extra.y - cy) / along * radius;
      return [cx, cy, radius, sx, sy, ex, ey, travelled < 0 ? 1.0 : 0.0];
    }
    var circle = CircleTool.circumcircle(clicks[0].x, clicks[0].y, clicks[1].x, clicks[1].y, extra.x, extra.y);
    if (circle == null)
      return null;
    // Start, through-point, end counterclockwise means the arc runs counterclockwise.
    var cross = (extra.x - clicks[0].x) * (clicks[1].y - clicks[0].y) - (extra.y - clicks[0].y)
      * (clicks[1].x - clicks[0].x);
    return [circle[0], circle[1], circle[2], clicks[0].x, clicks[0].y, clicks[1].x, clicks[1].y, cross > 0 ? 0.0 : 1.0];
  }

  public function preview():SketchPreview {
    var result = new SketchPreview();
    result.snap = current;
    if (current != null) {
      var now:SketchSnap = cast current;
      result.hint = now.hint();
      for (guide in now.guides)
        result.guides.push(guide);
      if (mode == "center" && clicks.length == 1)
        result.line(clicks[0].x, clicks[0].y, now.x, now.y);
    }
    var found = shape(current);
    if (found != null) {
      var arc:Array<Float> = cast found;
      var start = Math.atan2(arc[4] - arc[1], arc[3] - arc[0]), end = Math.atan2(arc[6] - arc[1], arc[5] - arc[0]);
      var sweep = end - start;
      if (arc[7] > 0.5) {
        while (sweep >= 0) sweep -= 2 * Math.PI;
      } else {
        while (sweep <= 0) sweep += 2 * Math.PI;
      }
      result.arcs.push(arc[0]);
      result.arcs.push(arc[1]);
      result.arcs.push(arc[2]);
      result.arcs.push(start);
      result.arcs.push(sweep);
    }
    return result;
  }

  private function create(editor:SketchEditor):Void {
    var found = shape(clicks[2]);
    if (found == null)
      return;
    var arc:Array<Float> = cast found;
    var held = clicks.copy();
    var asCenter = mode == "center";
    var clockwise = arc[7] > 0.5;
    var radiusLock = lockedRadius, sweepLock = lockedSweep;
    lockedRadius = null;
    lockedSweep = null;
    editor.hud.reset();
    editor.edit("Arc", function(draft:ConstrainedSketch):Void {
      var w = new SketchDraftWriter(draft);
      var center = asCenter ? w.snapped(held[0]) : w.point(arc[0], arc[1]);
      var start = asCenter ? w.snapped(held[1]) : w.snapped(held[0]);
      // The end is exactly on the circle in centre mode; in three-point mode it is where it was clicked.
      var end = asCenter ? w.point(arc[5], arc[6]) : w.snapped(held[1]);
      var made = w.arc(center, start, end, clockwise);
      var lockedRadiusValue = radiusLock;
      if (lockedRadiusValue != null)
        w.radius(made, lockedRadiusValue);
      var lockedSweepValue = sweepLock;
      if (lockedSweepValue != null) {
        // The sweep is measured between two construction radii.
        var first = w.line(center, start, true), second = w.line(center, end, true);
        w.add(SketchConstraint.angle(w.fresh("angle"), first, second,
          clockwise ? -lockedSweepValue : lockedSweepValue));
      }
    });
  }
}
