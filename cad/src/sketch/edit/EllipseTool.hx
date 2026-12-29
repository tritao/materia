package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;

/**
  Ellipses: click the centre, then the end of the major semi-axis (which also sets its direction), then a point the ellipse passes
  through, whose distance from the major axis is the minor semi-axis. Supports lockable HUD fields for major radius, rotation angle,
  and minor radius. A centre or major end that snaps to a point uses it.
 */
class EllipseTool implements SketchHudTool {
  private var clicks:Array<SketchSnap> = [];
  private var current:Null<SketchSnap> = null;
  private var lockedMajor:Null<Float> = null;
  private var lockedRotation:Null<Float> = null;
  private var lockedMinor:Null<Float> = null;

  public function new() {}

  public function name():String return "ellipse";

  private function locked(snap:SketchSnap):SketchSnap {
    if (clicks.length == 1) {
      final first = clicks[0];
      final dx = snap.x - first.x;
      final dy = snap.y - first.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      final radius = lockedMajor ?? len;
      final fallbackAngle = len > 1e-12 ? Math.atan2(dy, dx) : 0.0;
      final angle = lockedRotation ?? fallbackAngle;
      if (lockedMajor == null && lockedRotation == null) return snap;
      return SketchSnap("free", first.x + radius * Math.cos(angle), first.y + radius * Math.sin(angle));
    }
    if (clicks.length == 2 && lockedMinor != null) {
      final first = clicks[0];
      final second = clicks[1];
      final dx = second.x - first.x;
      final dy = second.y - first.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (len < 1e-12) return snap;
      final side = ((snap.x - first.x) * dy - (snap.y - first.y) * dx) >= 0 ? -1.0 : 1.0;
      final nx = -dy / len * lockedMinor * side;
      final ny = dx / len * lockedMinor * side;
      return SketchSnap("free", first.x + nx, first.y + ny);
    }
    return snap;
  }

  public function hudFields(editor:SketchEditor):Array<HudField> {
    final currentSnap = current;
    if (currentSnap == null) return [];
    final now = locked(currentSnap);
    if (clicks.length == 1) {
      final dx = now.x - clicks[0].x;
      final dy = now.y - clicks[0].y;
      final major = Math.sqrt(dx * dx + dy * dy);
      final angle = lockedRotation ?? Math.atan2(dy, dx);
      return [
        HudField("major", "Major", ParameterKind.Length, major, lockedMajor != null),
        HudField("rotation", "Rotation", ParameterKind.Angle, angle * 180.0 / Math.PI, lockedRotation != null)
      ];
    }
    if (clicks.length == 2) {
      final minor = minorRadius(now) ?? 0.0;
      return [HudField("minor", "Minor", ParameterKind.Length, minor, lockedMinor != null)];
    }
    return [];
  }

  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void {
    if (clicks.length == 1) {
      if (index == 0 && input.shown > 0) lockedMajor = input.shown;
      else if (index == 1) lockedRotation = input.canonical;
    } else if (clicks.length == 2 && index == 0 && input.shown > 0) {
      lockedMinor = input.shown;
    }
  }

  public function unlockField(editor:SketchEditor, index:Int):Void {
    if (clicks.length == 1) {
      if (index == 0) lockedMajor = null;
      else if (index == 1) lockedRotation = null;
    } else if (clicks.length == 2 && index == 0) {
      lockedMinor = null;
    }
  }

  public function commitFromHud(editor:SketchEditor):Bool {
    final currentSnap = current;
    if (currentSnap == null || clicks.length < 1) return false;
    final snap = locked(currentSnap);
    if (clicks.length == 1 && distance(clicks[0], snap) < 1e-9) return false;
    return push(editor, snap);
  }

  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    final snap = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));
    current = snap;
    if (clicks.length == 1 && distance(clicks[0], snap) < 1e-9)
      return;
    _ = push(editor, snap);
  }

  private function push(editor:SketchEditor, snap:SketchSnap):Bool {
    clicks.push(snap);
    if (clicks.length < 3)
      return true;
    final minor = lockedMinor ?? minorRadius(snap);
    if (minor == null) {
      clicks.pop();
      return false;
    }
    final radius:Float = minor;
    if (radius < 1e-9) {
      clicks.pop();
      return false;
    }
    final held = clicks.copy();
    clicks = [];
    lockedMajor = null;
    lockedRotation = null;
    lockedMinor = null;
    editor.hud.reset();
    editor.edit("Ellipse", function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      final centre = w.snapped(held[0]);
      final major = w.snapped(held[1]);
      w.ellipse(centre, major, radius);
    });
    return true;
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
    current = locked(editor.snap(event.x, event.y, event.pixel, null, event.ctrl));

  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function key(editor:SketchEditor, key:String):Bool return false;

  public function cancel(editor:SketchEditor):Bool {
    if (clicks.length == 0)
      return false;
    clicks = [];
    lockedMajor = null;
    lockedRotation = null;
    lockedMinor = null;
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
      final minor = lockedMinor ?? minorRadius(now);
      final dx = clicks[1].x - clicks[0].x;
      final dy = clicks[1].y - clicks[0].y;
      if (minor != null && minor > 1e-9) {
        final major = Math.sqrt(dx * dx + dy * dy);
        final angle = Math.atan2(dy, dx);
        result.ellipses.push(clicks[0].x);
        result.ellipses.push(clicks[0].y);
        result.ellipses.push(major);
        result.ellipses.push(minor);
        result.ellipses.push(angle);
        result.line(clicks[0].x, clicks[0].y, clicks[1].x, clicks[1].y);
        if (major > 1e-12) {
          final nx = -dy / major * minor;
          final ny = dx / major * minor;
          result.guides.push(clicks[0].x - nx);
          result.guides.push(clicks[0].y - ny);
          result.guides.push(clicks[0].x + nx);
          result.guides.push(clicks[0].y + ny);
        }
      }
    }
    return result;
  }
}
