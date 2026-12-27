package nativekit.scene.gizmo;

import std.collections.ReadonlyArray;

/** Owned projected ring polyline used identically by drawing and picking. */
class RotationShape {
  public final label:String;
  final vertices:Array<GizmoPoint>;
  public function new(public final handle:TranslationHandle, points:Array<GizmoPoint>) {
    label = TranslationGizmo.label(handle);
    vertices = points.copy();
  }
  public function points():ReadonlyArray<GizmoPoint> return vertices;
  public function distance(x:Float, y:Float):Float {
    var best = Math.POSITIVE_INFINITY;
    for (i in 1...vertices.length) {
      final a = vertices[i - 1];
      final b = vertices[i];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = dx * dx + dy * dy;
      final t = length == 0 ? 0 : Math.max(0, Math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / length));
      final px = x - a.x - t * dx;
      final py = y - a.y - t * dy;
      best = Math.min(best, Math.sqrt(px * px + py * py));
    }
    return best;
  }
}
