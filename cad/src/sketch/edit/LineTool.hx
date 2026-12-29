package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;

/**
  Lines, chained: click the start, then each next click ends a segment and starts the next. A click on the first
  point closes the loop and ends the chain; Enter, a double click or Escape end it too. Snaps turn into constraints
  (a click on a point reuses it; on a midpoint or a curve it adds the matching constraint). A segment within 1.5
  degrees of horizontal or vertical is made so, and one within 1.5 degrees of parallel or perpendicular to the
  segment before it is made so. Press A for the next segment to be an arc tangent to the last one, L for a line again.
 */
class LineTool implements SketchHudTool {
  /** How near, in degrees, a segment must be to horizontal, vertical, parallel or perpendicular to be made so. */
  public static inline final ANGLE_TOLERANCE_DEGREES:Float = 1.5;

  private var startX:Float = 0;
  private var startY:Float = 0;
  private var startSnap:Null<SketchSnap> = null;
  /** The chain's current end point once it exists in the draft, else null (the very first point). */
  private var startId:Null<String> = null;
  private var firstId:Null<String> = null;
  private var lastEntity:Null<String> = null;
  private var chained:Int = 0;
  private var arcMode:Bool = false;
  private var currentSnap:Null<SketchSnap> = null;
  private var drawing:Bool = false;
  private var cursorX:Float = 0;
  private var cursorY:Float = 0;
  private var pixelSize:Float = 1;
  /** Numbers the user typed and locked, in the sketch's unit and in radians from the x axis; null while the cursor decides. */
  private var lockedLength:Null<Float> = null;
  private var lockedAngle:Null<Float> = null;
  /** The last line the cursor passed over while drawing: a segment can be made parallel or perpendicular to it. */
  private var awake:Null<String> = null;
  private var previewRelation:Null<String> = null;

  public function new() {}

  public function name():String return "line";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (event.clicks >= 2) {
      finish();
      return;
    }
    final exclude:Array<String> = startId == null ? [] : [startId];
    var snap = editor.snap(event.x, event.y, event.pixel, exclude, event.ctrl);
    cursorX = event.x;
    cursorY = event.y;
    pixelSize = event.pixel;
    if (drawing && hasLock())
      snap = SketchSnap("free", effectiveX(), effectiveY());
    if (!drawing) {
      startX = snap.x;
      startY = snap.y;
      startSnap = snap;
      startId = snap.pointId;
      firstId = snap.pointId;
      drawing = true;
      chained = 0;
      awake = null;
      // Starting on the end of a line or arc: a tangent arc can leave from there, and level/parallel/perpendicular are relative to it.
      lastEntity = null;
      final started = snap.pointId;
      if (started != null) {
        lastEntity = entityEndingAt(editor, started);
      }
      currentSnap = snap;
      return;
    }
    final length = Math.sqrt((snap.x - startX) * (snap.x - startX) + (snap.y - startY) * (snap.y - startY));
    if (length < event.pixel)
      return;
    create(editor, snap, event.pixel);
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    final exclude:Array<String> = startId == null ? [] : [startId];
    currentSnap = editor.snap(event.x, event.y, event.pixel, exclude, event.ctrl);
    cursorX = event.x;
    cursorY = event.y;
    pixelSize = event.pixel;
    if (drawing && hasLock())
      currentSnap = SketchSnap("free", effectiveX(), effectiveY());
    if (drawing) {
      final picker = editor.picker();
      final pick = picker?.pick(event.x, event.y, event.pixel);
      if (pick != null && pick.kind == "entity" && pick.id != lastEntity && isLineIn(editor, pick.id))
        awake = pick.id;
      final snapNow = currentSnap;
      if (snapNow != null) {
        final shown = snapNow.pointId == null ? relation(editor, snapNow.x, snapNow.y) : [];
        previewRelation = shown.length == 0 ? null : shown[0];
      }
    }
  }

  /** The relation a segment from the start to (x, y) would be given: level, upright, or parallel or perpendicular to a line it follows. */
  private function relation(editor:SketchEditor, x:Float, y:Float):Array<String> {
    final dx = x - startX;
    final dy = y - startY;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-12)
      return [];
    final tolerance = Math.tan(ANGLE_TOLERANCE_DEGREES * Math.PI / 180);
    if (Math.abs(dy) <= tolerance * Math.abs(dx))
      return ["horizontal"];
    if (Math.abs(dx) <= tolerance * Math.abs(dy))
      return ["vertical"];
    final references:Array<String> = [];
    final previous = lastEntity;
    if (previous != null) {
      if (isLineIn(editor, previous))
        references.push(previous);
    }
    final woken = awake;
    if (woken != null) {
      if (!references.contains(woken))
        references.push(woken);
    }
    for (reference in references) {
      final direction = lineDirection(editor, reference);
      if (direction == null)
        continue;
      final before = Math.sqrt(direction[0] * direction[0] + direction[1] * direction[1]);
      final cosine = (dx * direction[0] + dy * direction[1]) / (length * before);
      final sine = (dx * direction[1] - dy * direction[0]) / (length * before);
      if (Math.abs(sine) <= tolerance)
        return ["parallel", reference];
      if (Math.abs(cosine) <= tolerance)
        return ["perpendicular", reference];
    }
    return [];
  }

  private static function isLineIn(editor:SketchEditor, id:String):Bool {
    for (entity in editor.peek().viewEntities()) {
      if (entity.id == id)
        return entity.kind == "line";
    }
    return false;
  }

  private static function lineDirection(editor:SketchEditor, id:String):Null<Array<Float>> {
    final solved = editor.solution();
    if (solved == null)
      return null;
    for (entity in editor.peek().viewEntities()) {
      if (entity.id == id && entity.kind == "line" && entity.second != null) {
        final a = solved.point(entity.first);
        final b = solved.point(entity.second);
        return [b[0] - a[0], b[1] - a[1]];
      }
    }
    return null;
  }

  /** An ordinary line or arc that has `pointId` as an end, or null. */
  private static function entityEndingAt(editor:SketchEditor, pointId:String):Null<String> {
    for (entity in editor.peek().viewEntities()) {
      if (entity.construction)
        continue;
      if (entity.kind == "line" && (entity.first == pointId || entity.second == pointId))
        return entity.id;
      if (entity.kind == "arc" && (entity.second == pointId || entity.third == pointId))
        return entity.id;
    }
    return null;
  }

  // ---- The heads-up display -------------------------------------------------------------------------------

  private function hasLock():Bool
    return lockedLength != null || lockedAngle != null;

  private function cursorLength():Float
    return Math.sqrt((cursorX - startX) * (cursorX - startX) + (cursorY - startY) * (cursorY - startY));

  private function cursorAngle():Float
    return Math.atan2(cursorY - startY, cursorX - startX);

  private function effectiveLength():Float {
    final locked = lockedLength;
    return locked ?? cursorLength();
  }

  private function effectiveAngle():Float {
    final locked = lockedAngle;
    return locked ?? cursorAngle();
  }

  private function effectiveX():Float return startX + effectiveLength() * Math.cos(effectiveAngle());
  private function effectiveY():Float return startY + effectiveLength() * Math.sin(effectiveAngle());

  public function hudFields(editor:SketchEditor):Array<HudField> {
    if (!drawing)
      return [];
    return [
      HudField("length", "Length", ParameterKind.Length, effectiveLength(), lockedLength != null),
      HudField("angle", "Angle", ParameterKind.Angle, effectiveAngle() * 180 / Math.PI, lockedAngle != null),
    ];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (index == 0 && input.shown > 0)
      lockedLength = input.shown;
    else if (index == 1)
      lockedAngle = input.canonical;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (index == 0)
      lockedLength = null;
    else if (index == 1)
      lockedAngle = null;
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    if (!drawing)
      return false;
    final end = SketchSnap("free", effectiveX(), effectiveY());
    if (Math.sqrt((end.x - startX) * (end.x - startX) + (end.y - startY) * (end.y - startY)) < 1e-9)
      return false;
    create(editor, end, pixelSize);
    return true;
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}

  public function key(editor:SketchEditor, key:String):Bool {
    switch key {
      case "Enter":
        final was = drawing;
        finish();
        return was;
      case "a", "A":
        // Only inside a chain: with none drawn, A picks the arc tool.
        if (!drawing)
          return false;
        arcMode = true;
        return true;
      case "l", "L":
        if (!drawing)
          return false;
        arcMode = false;
        return true;
      default:
        return false;
    }
  }

  public function cancel(editor:SketchEditor):Bool {
    if (!drawing)
      return false;
    finish();
    return true;
  }

  private function finish():Void {
    awake = null;
    previewRelation = null;
    lockedLength = null;
    lockedAngle = null;
    drawing = false;
    startSnap = null;
    startId = null;
    firstId = null;
    lastEntity = null;
    chained = 0;
    currentSnap = null;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    final snap = currentSnap;
    if (!drawing || snap == null)
      return result;
    result.line(startX, startY, snap.x, snap.y);
    result.snap = snap;
    for (guide in snap.guides)
      result.guides.push(guide);
    result.hint = snap.hint();
    final inferred = previewRelation;
    if (inferred != null && !hasLock()) {
      result.hint = inferred;
    }
    return result;
  }

  private function create(editor:SketchEditor, end:SketchSnap, _pixel:Float):Void {
    final solved = editor.solution();
    final previousDirection = (lastEntity == null || startId == null
      || solved == null) ? null : tangentAt(editor, lastEntity, startId);
    final asArc = arcMode && previousDirection != null && lastEntity != null;
    final dx = end.x - startX;
    final dy = end.y - startY;
    final made:Array<String> = [];
    final ends:Array<String> = [];
    final newEnd = end.pointId == null && !hasLock();
    final inferred = newEnd ? relation(editor, end.x, end.y) : [];
    final lengthLock = lockedLength;
    final angleLock = lockedAngle;
    lockedLength = null;
    lockedAngle = null;
    editor.hud.reset();
    final tangentTo = lastEntity;
    final snap = startSnap;
    final existingStart = startId;
    editor.edit(asArc ? "Arc" : "Line", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final startPointId = existingStart;
      final a = if (startPointId != null) startPointId else {
        final initialSnap = snap;
        if (initialSnap == null) throw "line tool missing start snap";
        w.snapped(initialSnap);
      };
      final b = w.snapped(end);
      ends.push(b);
      final prevDir = previousDirection;
      final prevEntity = tangentTo;
      if (asArc && prevDir != null && prevEntity != null) {
        // An arc from the last point, leaving along the last segment's direction, to the new point.
        final nx = -prevDir[1], ny = prevDir[0];
        final denominator = 2 * (dx * nx + dy * ny);
        if (Math.abs(denominator) > 1e-12) {
          final radius = (dx * dx + dy * dy) / denominator;
          final center = w.point(startX + nx * radius, startY + ny * radius);
          final arc = w.arc(center, a, b, radius < 0);
          w.tangent(prevEntity, arc);
          made.push(arc);
          return;
        }
      }
      final line = w.line(a, b);
      made.push(line);
      // Numbers the user locked become dimensions: the length, and the angle from a construction horizontal.
      final lockedLen = lengthLock;
      if (lockedLen != null)
        w.distance(a, b, lockedLen);
      final lockedAng = angleLock;
      if (lockedAng != null) {
        final axisEnd = w.point(startX + Math.max(1e-6, Math.sqrt(dx * dx + dy * dy)), startY);
        final axis = w.line(a, axisEnd, true);
        w.horizontal(axis);
        w.add(SketchConstraint.angle(w.fresh("angle"), axis, line, lockedAng));
      }
      if (inferred.length > 0) {
        switch inferred[0] {
          case "horizontal": w.horizontal(line);
          case "vertical": w.vertical(line);
          case "parallel": w.parallel(inferred[1], line);
          case "perpendicular": w.perpendicular(inferred[1], line);
          default:
        }
      }
    });
    if (made.length == 0)
      return;
    lastEntity = made[0];
    awake = null;
    previewRelation = null;
    chained++;
    if (firstId == null && chained == 1)
      firstId = firstPointOf(editor, made[0]);
    // Closing on the chain's first point ends the chain.
    if (end.pointId != null && end.pointId == firstId && chained >= 2) {
      finish();
      return;
    }
    startX = end.x;
    startY = end.y;
    startId = ends.length > 0 ? ends[0] : null;
    startSnap = end;
    currentSnap = end;
  }

  private function firstPointOf(editor:SketchEditor, entityId:String):Null<String> {
    for (entity in editor.peek().viewEntities()) {
      if (entity.id == entityId)
        return entity.kind == "line" ? entity.first : entity.second;
    }
    return null;
  }

  /** The direction a path travelling along `entityId` leaves through `pointId` (an end of it), or null when it has none. */
  public static function tangentAt(editor:SketchEditor, entityId:String, pointId:String):Null<Array<Float>> {
    final solved = editor.solution();
    if (solved == null)
      return null;
    for (entity in editor.peek().viewEntities()) {
      if (entity.id != entityId)
        continue;
      if (entity.kind == "line" && entity.second != null) {
        final from = entity.first == pointId ? solved.point(entity.second) : solved.point(entity.first);
        final to = solved.point(pointId);
        final tx = to[0] - from[0];
        final ty = to[1] - from[1];
        final length = Math.sqrt(tx * tx + ty * ty);
        return length < 1e-12 ? null : [tx / length, ty / length];
      }
      if (entity.kind == "arc" && entity.second != null && entity.third != null) {
        final center = solved.point(entity.first);
        final at = solved.point(pointId);
        final ux = at[0] - center[0];
        final uy = at[1] - center[1];
        final length = Math.sqrt(ux * ux + uy * uy);
        if (length < 1e-12)
          return null;
        // Leaving through the end point travels the arc's own way; through the start, the opposite.
        final forward = entity.third == pointId;
        final counter = entity.clockwise ? -1.0 : 1.0;
        final sign = forward ? counter : -counter;
        return [-uy / length * sign, ux / length * sign];
      }
    }
    return null;
  }
}
