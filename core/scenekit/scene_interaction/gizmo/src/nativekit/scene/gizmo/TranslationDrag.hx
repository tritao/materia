package nativekit.scene.gizmo;

import spatialkit.Vec3;

/** Frozen constraint producing absolute World displacement from pointer-down. */
class TranslationDrag {
  public private(set) var lastDelta:Vec3 = Vec3.zero();
  public private(set) var closed:Bool = false;
  final normal:Vec3;
  final axes:Array<Vec3>;
  final initial:Vec3;
  @:allow(nativekit.scene.gizmo.TranslationGizmo) private function new(final camera:GizmoCamera,
      final pivot:Vec3,
      public final handle:TranslationHandle,
      x:Float,
      y:Float,
      final snap:Float,
      basis:GizmoBasis) {
    if (!Math.isFinite(snap) || snap < 0) throw "Translation snap must be a finite nonnegative increment";
    var resolvedAxes:Array<Vec3>;
    var resolvedNormal:Vec3;
    switch handle {
      case AxisX, AxisY, AxisZ:
        resolvedAxes = [basis.axis(handle)];
        final eye = camera.eye.sub(pivot).normalized();
        resolvedNormal = eye.sub(resolvedAxes[0].scale(resolvedAxes[0].dot(eye))).normalized();
      default:
        resolvedAxes = basis.planeAxes(handle);
        resolvedNormal = resolvedAxes[0].cross(resolvedAxes[1]).normalized();
    }
    this.axes = resolvedAxes;
    this.normal = resolvedNormal;
    final start = intersectPlane(camera, pivot, resolvedNormal, x, y);
    if (start == null) throw "Unstable translation drag start";
    initial = start;
  }
  function intersect(x:Float, y:Float):Null<Vec3> return intersectPlane(camera, pivot, normal, x, y);
  static function intersectPlane(camera:GizmoCamera, pivot:Vec3, normal:Vec3, x:Float, y:Float):Null<Vec3> {
    if (!Math.isFinite(x) || !Math.isFinite(y)) return null;
    try {
      final ray = camera.rayDirection(x, y);
      final denominator = normal.dot(ray);
      if (!Math.isFinite(denominator) || Math.abs(denominator) < 0.000001) return null;
      final t = normal.dot(pivot.sub(camera.eye)) / denominator;
      if (!Math.isFinite(t) || t <= 0) return null;
      final hit = camera.eye.add(ray.scale(t));
      return hit.isFinite() ? hit : null;
    } catch (_:Exception) return null;
  }
  public function update(x:Float, y:Float):Null<Vec3> {
    if (closed) throw "Translation drag is closed";
    final hit = intersect(x, y);
    if (hit == null) return null;
    try {
      final difference = hit.sub(initial);
      var delta = Vec3.zero();
      for (axis in axes) {
        var coefficient = difference.dot(axis);
        if (snap > 0) coefficient = Math.fround(coefficient / snap) * snap;
        delta = delta.add(axis.scale(coefficient));
      }
      if (!delta.isFinite()) return null;
      lastDelta = delta;
      return delta;
    } catch (_:Exception) return null;
  }
  public function finish():Vec3 {
    if (closed) throw "Translation drag is closed";
    closed = true;
    return lastDelta;
  }
  public function cancel():Void {
    if (closed) throw "Translation drag is closed";
    closed = true;
  }
}
