package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;

/**
  Two-corner rectangle: click two corners, or press at one and release at the other. A corner that snaps to a point
  uses it. It draws four lines with the sides held horizontal and vertical, and leaves the size to dimensions. Escape
  drops a rectangle in progress; with none, back to select.
 */
class RectangleTool implements SketchHudTool {
  private static inline final DRAG_PIXELS:Float = 3.0;

  private var corner:Null<SketchSnap> = null;
  private var pressedAtCorner:Bool = false;
  private var pressX:Float = 0;
  private var pressY:Float = 0;
  private var moved:Bool = false;
  private var current:Null<SketchSnap> = null;
  /** Width and height the user typed and locked (sketch units, positive; the cursor still chooses the side); null while it decides. */
  private var lockedWidth:Null<Float> = null;
  private var lockedHeight:Null<Float> = null;

  final dimensioned:Bool;
  public function new(dimensioned:Bool = false) this.dimensioned = dimensioned;

  public function name():String return "rectangle";

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    current = snap;
    final first = corner;
    if (first == null) {
      corner = snap;
      pressedAtCorner = true;
      pressX = event.x;
      pressY = event.y;
      moved = false;
      return;
    }
    create(editor, first, opposite(snap));
  }

  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {
    current = editor.snap(event.x, event.y, event.pixel, null, event.ctrl);
    if (pressedAtCorner && Math.sqrt((event.x - pressX) * (event.x - pressX) + (event.y - pressY) * (event.y - pressY))
      >= DRAG_PIXELS * event.pixel) {
      moved = true;
    }
  }

  /** The far corner for a cursor snap, with locked width and height applied (the cursor still picks the side). */
  private function opposite(snap:SketchSnap):SketchSnap {
    final first = corner;
    if (first == null || (lockedWidth == null && lockedHeight == null))
      return snap;
    final x = if (lockedWidth == null) snap.x else first.x + (if (snap.x < first.x) -1.0 else 1.0) * lockedWidth;
    final y = if (lockedHeight == null) snap.y else first.y + (if (snap.y < first.y) -1.0 else 1.0) * lockedHeight;
    return SketchSnap("free", x, y);
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    final first = corner;
    final currentSnap = current;
    if (first == null || currentSnap == null)
      return [];
    final far = opposite(currentSnap);
    return [
      HudField("width", "Width", ParameterKind.Length, Math.abs(far.x - first.x), lockedWidth != null),
      HudField("height", "Height", ParameterKind.Length, Math.abs(far.y - first.y), lockedHeight != null),
    ];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (input.shown <= 0)
      return;
    if (index == 0)
      lockedWidth = input.shown;
    else if (index == 1)
      lockedHeight = input.shown;
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (index == 0)
      lockedWidth = null;
    else if (index == 1)
      lockedHeight = null;
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    final first = corner;
    final currentSnap = current;
    if (first == null || currentSnap == null)
      return false;
    final far = opposite(currentSnap);
    if (Math.abs(far.x - first.x) < 1e-9 || Math.abs(far.y - first.y) < 1e-9)
      return false;
    create(editor, first, far);
    return true;
  }

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {
    final first = corner;
    if (first != null && pressedAtCorner && moved)
      create(editor, first, opposite(editor.snap(event.x, event.y, event.pixel, null, event.ctrl)));
    pressedAtCorner = false;
  }

  public function key(editor:SketchEditor, key:String):Bool return false;

  public function cancel(editor:SketchEditor):Bool {
    if (corner == null)
      return false;
    lockedWidth = null;
    lockedHeight = null;
    corner = null;
    pressedAtCorner = false;
    moved = false;
    return true;
  }

  public function preview():SketchPreview {
    final result = SketchPreview();
    result.snap = current;
    final now = current;
    final first = corner;
    if (now != null) {
      for (guide in now.guides)
        result.guides.push(guide);
      result.hint = first != null ? "click the opposite corner" : now.hint();
    }
    if (first != null && now != null) {
      final far = opposite(now);
      final x0 = first.x;
      final y0 = first.y;
      final x1 = far.x;
      final y1 = far.y;
      result.line(x0, y0, x1, y0);
      result.line(x1, y0, x1, y1);
      result.line(x1, y1, x0, y1);
      result.line(x0, y1, x0, y0);
    }
    return result;
  }

  private function create(editor:SketchEditor, first:SketchSnap, opposite:SketchSnap):Void {
    final widthLock = lockedWidth;
    final heightLock = lockedHeight;
    lockedWidth = null;
    lockedHeight = null;
    editor.hud.reset();
    corner = null;
    pressedAtCorner = false;
    moved = false;
    if (Math.abs(opposite.x - first.x) < 1e-9 || Math.abs(opposite.y - first.y) < 1e-9)
      return;
    final lines:Array<String> = [];
    editor.edit("Rectangle", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      // Corners in order round the rectangle, so their ids run p0, p1, p2, p3 in that order.
      final a = w.snapped(first);
      final b = w.point(opposite.x, first.y);
      final c = w.snapped(opposite);
      final d = w.point(first.x, opposite.y);
      final bottom = w.line(a, b), right = w.line(b, c), top = w.line(c, d), left = w.line(d, a);
      if (dimensioned) {
        if (!SketchDraftWriter.attached(opposite)) w.fixFree(a, first);
        if (!SketchDraftWriter.attached(first) || !SketchDraftWriter.attached(opposite)) {
          if (widthLock == null) w.distance(a, b, Math.abs(opposite.x - first.x));
          if (heightLock == null) w.distance(b, c, Math.abs(opposite.y - first.y));
        }
      }
      final lockedW = widthLock;
      if (lockedW != null)
        w.distance(a, b, lockedW);
      final lockedH = heightLock;
      if (lockedH != null)
        w.distance(b, c, lockedH);
      w.horizontal(bottom);
      w.vertical(right);
      w.horizontal(top);
      w.vertical(left);
      for (id in [bottom, right, top, left])
        lines.push(id);
    });
    editor.selection.clear();
    for (id in lines)
      editor.selection.addEntity(id);
  }
}
