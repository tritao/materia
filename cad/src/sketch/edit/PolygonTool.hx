package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;

/**
  Regular polygons: click the centre, then a corner (mode "inscribed") or the middle of a side (mode "circumscribed";
  M switches). The sides are held equal and the corners on a construction circle, so the polygon stays regular whatever is
  dimensioned. `sides` is 6 until set.
 */
class PolygonTool implements SketchHudTool {
  public static inline final MIN_SIDES:Int = 3;
  public static inline final MAX_SIDES:Int = 24;

  public var sides:Int;
  public var mode:String = "inscribed";
  private var center:Null<SketchSnap> = null;
  private var current:Null<SketchSnap> = null;
  /** Numbers the user typed and locked: the circumradius (or apothem), across-flats flag, and side count. */
  private var lockedRadius:Null<Float> = null;
  private var lockedAcrossFlats:Bool = false;
  private var lockedSides:Null<Int> = null;

  public function new(sides:Int = 6, mode:String = "inscribed") {
    this.sides = clampSides(sides);
    this.mode = mode == "circumscribed" ? "circumscribed" : "inscribed";
  }

  public static function clampSides(value:Int):Int {
    if (value < MIN_SIDES) return MIN_SIDES;
    if (value > MAX_SIDES) return MAX_SIDES;
    return value;
  }

  public function name():String return "polygon";

  /** Switches between inscribed (corner radius) and circumscribed (apothem / across flats) sizing. */
  public function toggleMode():Void {
    mode = mode == "inscribed" ? "circumscribed" : "inscribed";
    lockedAcrossFlats = false;
  }

  /** Lock polygon size directly by across-flats distance (switches to circumscribed mode). */
  public function setAcrossFlats(value:Float):Void {
    if (!(value > 0)) return;
    mode = "circumscribed";
    lockedRadius = value / 2;
    lockedAcrossFlats = true;
  }

  /** The snap with the locked radius applied along the cursor's direction. */
  private function locked(snap:SketchSnap):SketchSnap {
    final first = center;
    final radius = lockedRadius;
    if (first == null || radius == null)
      return snap;
    final dx = snap.x - first.x;
    final dy = snap.y - first.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    return length < 1e-12 ? SketchSnap("free", first.x + radius, first.y) : SketchSnap("free",
      first.x + dx / length * radius, first.y + dy / length * radius);
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    final first = center;
    final currentSnap = current;
    if (first == null || currentSnap == null)
      return [];
    final now = locked(currentSnap);
    final distance = Math.sqrt((now.x - first.x) * (now.x - first.x) + (now.y - first.y) * (now.y - first.y));
    final fields = [
      HudField("radius", mode == "inscribed" ? "Radius" : "Apothem", ParameterKind.Length, distance,
        lockedRadius != null && !lockedAcrossFlats),
      HudField("sides", "Sides", ParameterKind.Count, sides, lockedSides != null),
    ];
    if (mode == "circumscribed") {
      fields.push(HudField("acrossFlats", "Across flats", ParameterKind.Length, distance * 2, lockedAcrossFlats));
    }
    return fields;
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (index == 0 && input.shown > 0) {
      lockedRadius = input.shown;
      lockedAcrossFlats = false;
    } else if (index == 1 && input.canonical >= MIN_SIDES) {
      final clamped = clampSides(input.canonical.toInt());
      lockedSides = clamped;
      sides = clamped;
    } else if (index == 2 && input.shown > 0) {
      lockedRadius = input.shown / 2;
      lockedAcrossFlats = true;
    }
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (index == 0) {
      lockedRadius = null;
      lockedAcrossFlats = false;
    } else if (index == 2) {
      lockedRadius = null;
      lockedAcrossFlats = false;
    } else {
      lockedSides = null;
    }
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    final first = center;
    final currentSnap = current;
    if (first == null || currentSnap == null)
      return false;
    final now = locked(currentSnap);
    if (Math.abs(now.x - first.x) + Math.abs(now.y - first.y) < 1e-9)
      return false;
    create(editor, first, now);
    center = null;
    return true;
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    current = snap;
    final first = center;
    if (first == null) {
      center = snap;
      return;
    }
    create(editor, first, snap);
    center = null;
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
    if (center == null)
      return false;
    lockedRadius = null;
    lockedAcrossFlats = false;
    lockedSides = null;
    center = null;
    return true;
  }

  /** The corners for a centre and the point clicked, as x, y pairs; empty when they coincide. */
  public function corners(cx:Float, cy:Float, x:Float, y:Float):Array<Float> {
    final dx = x - cx;
    final dy = y - cy;
    final distance = Math.sqrt(dx * dx + dy * dy);
    final result:Array<Float> = [];
    if (distance < 1e-9)
      return result;
    var angle = Math.atan2(dy, dx);
    var radius = distance;
    if (mode == "circumscribed") {
      // The click is the middle of a side: the corners are half a step round, and farther out.
      radius = distance / Math.cos(Math.PI / sides);
      angle -= Math.PI / sides;
    }
    for (index in 0...sides) {
      final at = angle + 2 * Math.PI * index / sides;
      result.push(cx + radius * Math.cos(at));
      result.push(cy + radius * Math.sin(at));
    }
    return result;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    if (now == null)
      return result;
    final first = center;
    result.hint = first == null ? now.hint() : sides + " sides, " + mode;
    for (guide in now.guides)
      result.guides.push(guide);
    if (first != null) {
      final points = corners(first.x, first.y, now.x, now.y);
      for (index in 0...(points.length / 2).toInt()) {
        final next = (index + 1) % sides;
        result.line(points[2 * index], points[2 * index + 1], points[2 * next], points[2 * next + 1]);
      }
    }
    return result;
  }

  private function create(editor:SketchEditor, middle:SketchSnap, at:SketchSnap):Void {
    final points = corners(middle.x, middle.y, at.x, at.y);
    if (points.length == 0)
      return;
    final count = sides;
    final radius =
      Math.sqrt((points[0] - middle.x) * (points[0] - middle.x) + (points[1] - middle.y) * (points[1] - middle.y));
    final radiusLock = lockedRadius;
    final apothem = mode == "circumscribed";
    lockedRadius = null;
    lockedAcrossFlats = false;
    lockedSides = null;
    editor.hud.reset();
    editor.edit("Polygon", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final centerId = w.snapped(middle);
      final ring = w.circle(centerId, radius, true);
      final corner:Array<String> = [];
      for (index in 0...count) {
        final id = w.point(points[2 * index], points[2 * index + 1]);
        corner.push(id);
        w.pointOn(id, ring);
      }
      final edges:Array<String> = [];
      for (index in 0...count)
        edges.push(w.line(corner[index], corner[(index + 1) % count]));
      for (index in 1...count)
        w.equal(edges[0], edges[index]);
      // The locked number is the circle's radius, or the distance from the centre to a side (the centre is left of each side, so negative).
      final lockedValue = radiusLock;
      if (lockedValue != null) {
        if (apothem)
          w.add(SketchConstraint.lineDistance(w.fresh("lineDistance"), centerId, edges[0], -lockedValue));
        else
          w.radius(ring, lockedValue);
      }
    });
    editor.selection.clear();
  }
}
