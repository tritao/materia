package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;

/**
  Circles: click the centre, then a point on the rim (mode "center"), or click three points the circle passes
  through (mode "threePoint"; press M to switch). A centre that snaps to a point uses it; a rim click on an existing
  point holds that point on the circle. The radius is left for a dimension.
 */
class CircleTool implements SketchHudTool {
  public var mode:String = "center";
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;
  /** The radius the user typed and locked (sketch units); null while the cursor decides. */
  private var lockedRadius:Null<Float> = null;

  public function new(mode:String = "center", final dimensioned:Bool = false) {
    this.mode = mode;
  }

  public function name():String return "circle";

  /** The rim point for a cursor snap, with a locked radius applied along the cursor's direction. */
  private function rim(snap:SketchSnap):SketchSnap {
    final radius = lockedRadius;
    if (mode != "center" || clicks.length != 1 || radius == null)
      return snap;
    final dx = snap.x - clicks[0].x;
    final dy = snap.y - clicks[0].y;
    final length = Math.sqrt(dx * dx + dy * dy);
    return length < 1e-12 ? SketchSnap("free", clicks[0].x + radius, clicks[0].y) : SketchSnap("free",
      clicks[0].x + dx / length * radius, clicks[0].y + dy / length * radius);
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    final currentSnap = current;
    if (mode != "center" || clicks.length != 1 || currentSnap == null)
      return [];
    final edge = rim(currentSnap);
    final radius =
      Math.sqrt((edge.x - clicks[0].x) * (edge.x - clicks[0].x) + (edge.y - clicks[0].y) * (edge.y - clicks[0].y));
    return [HudField("radius", "Radius", ParameterKind.Length, radius, lockedRadius != null)];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (index == 0 && input.shown > 0)
      lockedRadius = input.shown;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void
    lockedRadius = null;

  public function commitFromHud(editor:SketchEditor):Bool {
    final currentSnap = current;
    if (mode != "center" || clicks.length != 1 || currentSnap == null)
      return false;
    clicks.push(rim(currentSnap));
    current = clicks[1];
    create(editor);
    clicks = [];
    return true;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = rim(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    current = snap;
    clicks.push(snap);
    final needed = mode == "threePoint" ? 3 : 2;
    if (clicks.length < needed)
      return;
    create(editor);
    clicks = [];
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = rim(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));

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
    clicks = [];
    return true;
  }

  /** The circle the clicks so far and the cursor describe: centre x, y and radius, or null. */
  private function shape(point:Null<SketchSnap>):Null<Array<Float>> {
    if (point == null)
      return null;
    final extra = point;
    if (mode == "center") {
      if (clicks.length == 0)
        return null;
      final radius = Math.sqrt((extra.x - clicks[0].x) * (extra.x - clicks[0].x) + (extra.y - clicks[0].y)
        * (extra.y - clicks[0].y));
      return radius > 0 ? [clicks[0].x, clicks[0].y, radius] : null;
    }
    if (clicks.length < 2)
      return null;
    return circumcircle(clicks[0].x, clicks[0].y, clicks[1].x, clicks[1].y, extra.x, extra.y);
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    if (now != null) {
      result.hint = now.hint();
      for (guide in now.guides)
        result.guides.push(guide);
      if (mode == "center" && clicks.length > 0)
        result.line(clicks[0].x, clicks[0].y, now.x, now.y);
    }
    final circle = shape(current);
    if (circle != null) {
      for (value in circle)
        result.circles.push(value);
    }
    return result;
  }

  private function create(editor:SketchEditor):Void {
    final last = clicks[clicks.length - 1];
    final circle = shape(last);
    if (circle == null)
      return;
    final held = clicks.copy();
    final centerSnap = held[0];
    final asCenter = mode == "center";
    final radiusLock = lockedRadius;
    lockedRadius = null;
    editor.hud.reset();
    editor.edit("Circle", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final center = asCenter ? w.snapped(centerSnap) : w.point(circle[0], circle[1]);
      final id = w.circle(center, circle[2]);
      final locked = radiusLock;
      if (locked != null)
        w.radius(id, locked);
      if (dimensioned && asCenter) {
        w.fixFree(center, centerSnap);
        if (radiusLock == null && held[1].pointId == null) w.radius(id, circle[2]);
      }
      // Points the circle was drawn through, if they were existing points, stay on it.
      for (index in (asCenter ? 1 : 0)...held.length) {
        final through = held[index].pointId;
        if (through != null && through != center)
          w.pointOn(through, id);
      }
    });
  }

  /** The circle through three points as centre x, y and radius, or null when they are in line. */
  public static function circumcircle(ax:Float, ay:Float, bx:Float, by:Float, cx:Float, cy:Float):Null<Array<Float>> {
    final d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
    if (Math.abs(d) < 1e-12)
      return null;
    final a2 = ax * ax + ay * ay;
    final b2 = bx * bx + by * by;
    final c2 = cx * cx + cy * cy;
    final ux = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d;
    final uy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d;
    return [ux, uy, Math.sqrt((ax - ux) * (ax - ux) + (ay - uy) * (ay - uy))];
  }
}
