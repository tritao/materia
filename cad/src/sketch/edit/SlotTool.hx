package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;

/**
  Slots: click the two centres, then a point on the edge to give the width. It draws two lines and two semicircular
  arcs that meet at shared points, the lines tangent to both arcs and the arcs equal, so the slot stays a slot whatever
  is dimensioned. A centre that snaps to a point uses it.
 */
class SlotTool implements SketchHudTool {
  public var mode:String = "center";
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;
  /** Numbers the user typed and locked, in the sketch's unit: centre-to-centre (or overall) length, and overall width. */
  private var lockedLength:Null<Float> = null;
  private var lockedWidth:Null<Float> = null;

  public function new(mode:String = "center") {
    this.mode = mode == "overall" ? "overall" : "center";
  }

  public function name():String return "slot";

  /** Switches between center-to-center length and overall end-to-end length. */
  public function toggleMode():Void {
    mode = mode == "overall" ? "center" : "overall";
  }

  /** The snap with the locked length (second centre) or width (the edge point) applied. */
  private function locked(snap:SketchSnap):SketchSnap {
    final along = lockedLength;
    if (clicks.length == 1 && along != null && mode == "center") {
      final dx = snap.x - clicks[0].x;
      final dy = snap.y - clicks[0].y;
      final length = Math.sqrt(dx * dx + dy * dy);
      return length < 1e-12 ? SketchSnap("free", clicks[0].x + along, clicks[0].y)
        : SketchSnap("free", clicks[0].x + dx / length * along, clicks[0].y + dy / length * along);
    }
    final width = lockedWidth;
    if (clicks.length == 2 && width != null) {
      final ax = clicks[1].x - clicks[0].x;
      final ay = clicks[1].y - clicks[0].y;
      final length = Math.sqrt(ax * ax + ay * ay);
      if (length < 1e-12)
        return snap;
      final side = ((snap.x - clicks[0].x) * ay - (snap.y - clicks[0].y) * ax) >= 0 ? 1.0 : -1.0;
      final half = width / 2;
      return SketchSnap("free", clicks[0].x - ay / length * half * side, clicks[0].y + ax / length * half * side);
    }
    return snap;
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    final currentSnap = current;
    if (currentSnap == null)
      return [];
    final now = locked(currentSnap);
    if (clicks.length == 1) {
      final lengthLabel = mode == "overall" ? "Overall" : "Length";
      return [HudField("length", lengthLabel, ParameterKind.Length, distance(clicks[0], now), lockedLength != null)];
    }
    if (clicks.length == 2)
      return [HudField("width", "Width", ParameterKind.Length, 2 * halfWidth(now), lockedWidth != null)];
    return [];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (input.shown <= 0)
      return;
    if (clicks.length == 1)
      lockedLength = input.shown;
    else if (clicks.length == 2)
      lockedWidth = input.shown;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (clicks.length == 1)
      lockedLength = null;
    else
      lockedWidth = null;
  }

  /** Acts as the next click at the cursor: the second centre, then the width. */
  public function commitFromHud(editor:SketchEditor):Bool {
    final currentSnap = current;
    if (currentSnap == null || clicks.length < 1)
      return false;
    final snap = locked(currentSnap);
    if (clicks.length == 1 && distance(clicks[0], snap) < 1e-9)
      return false;
    push(editor, snap);
    return true;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    current = snap;
    if (clicks.length == 1 && distance(clicks[0], snap) < event.pixel)
      return;
    push(editor, snap);
  }

  private function push(editor:SketchEditor, snap:SketchSnap):Void {
    current = snap;
    clicks.push(snap);
    if (clicks.length < 3)
      return;
    create(editor);
    clicks = [];
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void
    current = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    if (key == "m" || key == "M") {
      toggleMode();
      return true;
    }
    return false;
  }

  public function cancel(editor:SketchEditor):Bool {
    if (clicks.length == 0)
      return false;
    lockedLength = null;
    lockedWidth = null;
    clicks = [];
    return true;
  }

  private static function distance(a:SketchSnap, b:SketchSnap):Float
    return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  /** The half-width a third point gives: its distance from the line through the centres. */
  private function halfWidth(point:SketchSnap):Float {
    final dx = clicks[1].x - clicks[0].x;
    final dy = clicks[1].y - clicks[0].y;
    final length = Math.sqrt(dx * dx + dy * dy);
    return length < 1e-12 ? 0 : Math.abs((point.x - clicks[0].x) * dy - (point.y - clicks[0].y) * dx) / length;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    if (now == null)
      return result;
    if (clicks.length == 1) {
      result.hint = mode == "overall"
        ? "Overall length (M for center-to-center)"
        : "Center distance (M for overall length)";
    } else {
      result.hint = now.hint();
    }
    for (guide in now.guides)
      result.guides.push(guide);
    if (clicks.length == 1)
      result.line(clicks[0].x, clicks[0].y, now.x, now.y);
    if (clicks.length == 2) {
      final half = halfWidth(now);
      final dx = clicks[1].x - clicks[0].x;
      final dy = clicks[1].y - clicks[0].y;
      final length = Math.sqrt(dx * dx + dy * dy);
      if (length > 1e-12 && half > 0) {
        final nx = -dy / length * half;
        final ny = dx / length * half;
        result.line(clicks[0].x + nx, clicks[0].y + ny, clicks[1].x + nx, clicks[1].y + ny);
        result.line(clicks[0].x - nx, clicks[0].y - ny, clicks[1].x - nx, clicks[1].y - ny);
        final angle = Math.atan2(dy, dx);
        result.arcs.push(clicks[1].x);
        result.arcs.push(clicks[1].y);
        result.arcs.push(half);
        result.arcs.push(angle + Math.PI / 2);
        result.arcs.push(-Math.PI);
        result.arcs.push(clicks[0].x);
        result.arcs.push(clicks[0].y);
        result.arcs.push(half);
        result.arcs.push(angle - Math.PI / 2);
        result.arcs.push(-Math.PI);
      }
    }
    return result;
  }

  private function create(editor:SketchEditor):Void {
    final half = halfWidth(clicks[2]);
    final width = lockedWidth ?? (2 * half);
    final rawDx = clicks[1].x - clicks[0].x;
    final rawDy = clicks[1].y - clicks[0].y;
    final rawLength = Math.sqrt(rawDx * rawDx + rawDy * rawDy);
    if (half < 1e-9 || rawLength < 1e-9)
      return;
    final overall = mode == "overall";
    final lengthLock = lockedLength;
    final targetCenterDist:Null<Float> = if (lengthLock != null && overall) lengthLock - width
      else lengthLock;
    if (targetCenterDist != null && targetCenterDist <= 1e-9)
      return;
    final ux = rawDx / rawLength;
    final uy = rawDy / rawLength;
    final actualHalf = width / 2;
    final nx = -uy * actualHalf;
    final ny = ux * actualHalf;
    final c1 = clicks[0];
    final c2Raw = clicks[1];
    final c2 = if (overall && targetCenterDist != null && c2Raw.pointId == null && c2Raw.entityId == null)
      SketchSnap("free", c1.x + ux * targetCenterDist, c1.y + uy * targetCenterDist) else c2Raw;
    final widthLock = lockedWidth;
    lockedLength = null;
    lockedWidth = null;
    editor.hud.reset();
    editor.edit("Slot", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final centerA = w.snapped(c1), centerB = w.snapped(c2);
      // Left of the axis, then right: the ends of the two straight sides.
      final a1 = w.point(c1.x + nx, c1.y + ny), a2 = w.point(c2.x + nx, c2.y + ny);
      final b1 = w.point(c1.x - nx, c1.y - ny), b2 = w.point(c2.x - nx, c2.y - ny);
      final top = w.line(a1, a2), bottom = w.line(b2, b1);
      // Round the far end from the left side to the right side, and the near end back, both clockwise about their centres.
      final farArc = w.arc(centerB, a2, b2, true), nearArc = w.arc(centerA, b1, a1, true);
      w.tangent(top, farArc);
      w.tangent(bottom, farArc);
      w.tangent(top, nearArc);
      w.tangent(bottom, nearArc);
      w.equal(farArc, nearArc);
      final lockedLen = targetCenterDist;
      if (lockedLen != null)
        w.distance(centerA, centerB, lockedLen);
      final lockedW = widthLock;
      if (lockedW != null)
        w.add(materia.cad.sketch.SketchConstraint.diameter(w.fresh("diameter"), farArc, lockedW));
    });
    editor.selection.clear();
  }
}
