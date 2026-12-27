package nativekit.scene.gizmo;

import spatialkit.Vec3;

/** Signed angle about a frozen World axis, unwrapped across the atan2 boundary. */
class RotationDrag {
  public private(set) var lastDegrees:Float = 0;
  public private(set) var closed:Bool = false;
  final initial:Vec3;
  var previous:Float = 0;
  var accumulated:Float = 0;
  @:allow(nativekit.scene.gizmo.RotationGizmo) private function new(final camera:GizmoCamera,
      final pivot:Vec3,
      public final axis:Vec3,
      public final handle:TranslationHandle,
      x:Float,
      y:Float,
      final snap:Float) {
    if (!Math.isFinite(snap) || snap < 0 || snap > 360) throw "Invalid rotation snap";
    final start = radialPoint(camera, pivot, axis, x, y);
    if (start == null) throw "Unstable rotation start";
    initial = start;
  }
  function radial(x:Float, y:Float):Null<Vec3> return radialPoint(camera, pivot, axis, x, y);
  static function radialPoint(camera:GizmoCamera, pivot:Vec3, axis:Vec3, x:Float, y:Float):Null<Vec3> {
    if (!Math.isFinite(x) || !Math.isFinite(y)) return null;
    try {
      final ray = camera.rayDirection(x, y);
      final denominator = axis.dot(ray);
      if (Math.abs(denominator) < 0.000001) return null;
      final t = axis.dot(pivot.sub(camera.eye)) / denominator;
      if (!Math.isFinite(t) || t <= 0) return null;
      final vector = camera.eye.add(ray.scale(t)).sub(pivot);
      if (vector.dot(vector) < 0.000000000001) return null;
      return vector.normalized();
    } catch (_:Exception) return null;
  }
  public function update(x:Float, y:Float):Null<Float> {
    if (closed) throw "Rotation drag is closed";
    final current = radial(x, y);
    if (current == null) return null;
    final raw = Math.atan2(axis.dot(initial.cross(current)), initial.dot(current)) * 180 / Math.PI;
    var step = raw - previous;
    if (step > 180) step -= 360;
    if (step < -180) step += 360;
    final next = accumulated + step;
    if (!Math.isFinite(next) || Math.abs(next) > 1000000) return null;
    previous = raw;
    accumulated = next;
    lastDegrees = snap == 0 ? next : Math.fround(next / snap) * snap;
    return lastDegrees;
  }
  public function finish():Float {
    if (closed) throw "Rotation drag is closed";
    closed = true;
    return lastDegrees;
  }
  public function cancel():Void {
    if (closed) throw "Rotation drag is closed";
    closed = true;
  }
}
