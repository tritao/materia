package nativekit.scene.gizmo;

import spatialkit.Vec3;

/** Frozen perspective pose, suitable for capture from PerspectiveCamera's public eye/target/FOV. */
class GizmoCamera {
  public final eye:Vec3;
  public final forward:Vec3;
  public final right:Vec3;
  public final up:Vec3;
  public final width:Float;
  public final height:Float;
  public final near:Float;
  public final far:Float;
  final tangent:Float;
  public function new(eye:Vec3,
      target:Vec3,
      worldUp:Vec3,
      width:Float,
      height:Float,
      fovDegrees:Float = 50,
      near:Float = 0.000001,
      far:Float = Math.POSITIVE_INFINITY) {
    if (!eye.isFinite() || !target.isFinite() || !worldUp.isFinite() || !Math.isFinite(width) || !Math.isFinite(height)
      || width <= 0 || height <= 0 || !Math.isFinite(fovDegrees) || fovDegrees <= 0 || fovDegrees >= 179
      || !Math.isFinite(near) || Math.isNaN(far) || near <= 0 || far <= near) {
      throw "Invalid gizmo camera snapshot";
    }
    this.eye = eye;
    this.width = width;
    this.height = height;
    this.near = near;
    this.far = far;
    forward = target.sub(eye).normalized();
    right = forward.cross(worldUp.normalized()).normalized();
    up = right.cross(forward).normalized();
    tangent = Math.tan(fovDegrees * Math.PI / 360);
  }
  public function depth(point:Vec3):Float return point.sub(eye).dot(forward);
  public function worldLength(point:Vec3, pixels:Float):Float return 2 * depth(point) * tangent * pixels / height;
  public function project(point:Vec3):Null<GizmoPoint> {
    var relative = point.sub(eye), d = relative.dot(forward);
    if (!Math.isFinite(d) || d < near || d > far) return null;
    var scale = height / (2 * tangent * d),
      x = width * 0.5 + relative.dot(right) * scale,
      y = height * 0.5 - relative.dot(up) * scale;
    if (!Math.isFinite(x) || !Math.isFinite(y)) return null;
    return new GizmoPoint(x, y, d);
  }
  public function contains(x:Float,
      y:Float):Bool return Math.isFinite(x) && Math.isFinite(y) && x >= 0 && y >= 0 && x <= width && y <= height;
  public function rayDirection(x:Float, y:Float):Vec3 {
    if (!Math.isFinite(x) || !Math.isFinite(y)) throw "Invalid gizmo pointer";
    var dx = (2 * x / width - 1) * tangent * width / height, dy = (1 - 2 * y / height) * tangent;
    return forward.add(right.scale(dx)).add(up.scale(dy)).normalized();
  }
}
