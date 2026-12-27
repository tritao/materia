package app.blueprint;

import app.drawing.DrawingSurface;
import app.ui.EditorScene;
import app.ui.PerspectiveCamera;
import app.ui.PerspectiveCamera.PerspectiveScreenPoint;
import cadkit.modeling.Plane;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;

/** World or parent-frame axes and a rotation ring about their Z. Geometry and picking share the same projection. */
class PlacementGizmo {
  public static final axes = ["x", "y", "z", "yaw"];
  public final origin:Array<Float>;
  final camera:PerspectiveCamera;
  final travel:Null<Array<Float>>;
  /** The parent frame's X, Y and Z in world space, or null for world axes. */
  final basis:Null<Array<Array<Float>>>;
  final width:Float;
  final height:Float;
  final center:Null<PerspectiveScreenPoint>;
  final tips:Map<Int, PerspectiveScreenPoint> = [];
  final ring:Array<PerspectiveScreenPoint> = [];

  public function new(camera:PerspectiveCamera, width:Float, height:Float, origin:Array<Float>, enabled:Array<Bool>,
      ?travel:Array<Float>, ?frame:Plane) {
    this.travel = travel;
    basis = frame == null ? null : [for (v in [frame.xDirection, frame.yDirection, frame.normal]) [v.x, v.y, v.z]];
    this.camera = camera;
    this.width = width;
    this.height = height;
    this.origin = origin;
    final matrix = camera.viewProjection(width / Math.max(1, height));
    function point(x:Float, y:Float, z:Float) return camera.projectWithMatrix(matrix, origin[0] + x, origin[1] + y,
      origin[2] + z, width, height);
    final at = point(0, 0, 0);
    center = at;
    if (at == null) return;
    final eye = camera.eyePosition(), back = camera.viewDirection();
    var depth = 0.0;
    for (i in 0...3) depth += (eye[i] - origin[i]) * back[i];
    final scale = camera.pixelSizeAt(camera.orthographic ? camera.distance : depth, height);
    final size = 108 * scale;
    for (i in 0...3) {
      if (enabled[i]) {
        final v = direction(i);
        final length = size / Math.sqrt(dot(v, v));
        final tip = point(v[0] * length, v[1] * length, v[2] * length);
        if (tip != null && distance(tip.x, tip.y, at, at) > 26) tips.set(i, tip);
      }
    }
    final u = unit(0), v = unit(1), n = unit(2);
    final facing = camera.orthographic ? dot(back, n) : dot([for (i in 0...3) eye[i] - origin[i]], n) / depth;
    if (enabled[3] && Math.abs(facing) > 0.08) {
      for (i in 0...65) {
        final angle = i * Math.PI / 32;
        final a = 68 * scale * Math.cos(angle), b = 68 * scale * Math.sin(angle);
        final p = point(a * u[0] + b * v[0], a * u[1] + b * v[1], a * u[2] + b * v[2]);
        if (p == null) {
          ring.truncate(0);
          break;
        }
        ring.push(p);
      }
    }
  }

  static function distance(x:Float, y:Float, a:PerspectiveScreenPoint, b:PerspectiveScreenPoint):Float {
    final dx = b.x - a.x, dy = b.y - a.y;
    final t = Math.min(1, Math.max(0, ((x - a.x) * dx + (y - a.y) * dy) / Math.max(0.00001, dx * dx + dy * dy)));
    final u = x - a.x - t * dx, v = y - a.y - t * dy;
    return Math.sqrt(u * u + v * v);
  }

  public function hit(x:Float, y:Float):Int {
    final at = center;
    if (at == null || distance(x, y, at, at) < 10) return -1;
    var best = 9.0;
    var axis = -1;
    for (i => tip in tips) {
      final d = distance(x, y, at, tip);
      if (d < best) {
        best = d;
        axis = i;
      }
    }
    for (i in 1...ring.length) {
      if (distance(x, y, ring[i - 1], ring[i]) < best) return 3;
    }
    return axis;
  }

  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  function unit(axis:Int):Array<Float> {
    final frame = basis;
    return frame == null ? [for (i in 0...3) i == axis ? 1.0 : 0.0] : frame[axis];
  }

  /** World displacement per unit of translation. A mate leaves only its travel arrow enabled. */
  public function direction(axis:Int):Array<Float> return travel ?? unit(axis);

  /** The axis that yaw turns about. */
  public function yawAxis():Array<Float> return unit(2);

  /** Closest point of the pointer ray on an axis, or polar angle on the yaw plane. */
  public function coordinate(axis:Int, x:Float, y:Float):Null<Float> {
    final ray = camera.screenRay(x, y, width, height);
    final o = [ray.originX - origin[0], ray.originY - origin[1], ray.originZ - origin[2]];
    final d = [ray.directionX, ray.directionY, ray.directionZ];
    if (axis == 3) {
      final n = unit(2);
      final slope = dot(d, n);
      if (Math.abs(slope) < 0.000001) return null;
      final along = -dot(o, n) / slope;
      if (along < 0) return null;
      final p = [for (i in 0...3) o[i] + d[i] * along];
      return Math.atan2(dot(p, unit(1)), dot(p, unit(0))) * 180 / Math.PI;
    }
    final v = direction(axis);
    final projection = dot(d, v), squared = dot(v, v);
    final denom = squared - projection * projection;
    if (denom < 0.0001 * squared) return null;
    return 1000 * (dot(o, v) - projection * dot(o, d)) / denom;
  }

  public function snap(scene:EditorScene, moving:Null<String>, x:Float, y:Float,
      faceOnly:Bool = false):Null<PlacementSnap>
    return PlacementSnap.pick(scene, camera, width, height, moving, x, y, faceOnly);

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, surface:DrawingSurface, active:Int,
      value:Float, input:String, step:Float, target:Null<PlacementSnap>, gap:Bool, valid:Bool, persistent:Bool):Void {
    final at = center;
    if (at == null) return;
    final colors = [
      Color.rgba(0.84, 0.17, 0.19, 1),
      Color.rgba(0.03, 0.55, 0.31, 1),
      Color.rgba(0.1, 0.37, 0.91, 1),
      Color.rgba(0.48, 0.24, 0.78, 1)
    ];
    final white = Color.rgba(1, 1, 1, 1);
    final ink = Color.rgba(0.07, 0.12, 0.21, 1);
    function stroke(path:PathBuilder, i:Int) {
      final line = path.build();
      canvas.strokeTransient(line, colors[i], active == i ? 5 : 3);
    }
    if (ring.length > 0) {
      final path = new PathBuilder();
      path.moveTo(ring[0].x, ring[0].y);
      for (i in 1...ring.length) path.lineTo(ring[i].x, ring[i].y);
      stroke(path, 3);
    }
    for (i => tip in tips) {
      final dx = tip.x - at.x, dy = tip.y - at.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      final u = dx / length, v = dy / length;
      final x = tip.x - 13 * u, y = tip.y - 13 * v;
      stroke(new PathBuilder().moveTo(at.x, at.y).lineTo(x, y), i);
      canvas.fillTransient(new PathBuilder().moveTo(tip.x, tip.y).lineTo(x - 6 * v, y + 6 * u).lineTo(x + 6 * v,
        y - 6 * u).close().build(), colors[i]);
      surface.label(canvas, fonts, axes[i].toUpperCase(), tip.x + 12 * u, tip.y + 12 * v, 22, ink, 13);
    }
    canvas.fillRoundedRect(new Rect(at.x - 5, at.y - 5, 10, 10), 5, ink);
    canvas.fillRoundedRect(new Rect(at.x - 3, at.y - 3, 6, 6), 3, white);
    if (active >= 0) {
      final x = Math.max(105, Math.min(width - 105, at.x));
      final y = Math.max(20, Math.min(height - 20, at.y + 86));
      final unit = active == 3 ? "°" : " mm";
      final amount = input == "" ? "" + value : input + "|";
      if (target != null) {
        final accent = Color.rgba(0.0, 0.55, 0.64, 1);
        canvas.strokeTransient(new PathBuilder().moveTo(at.x, at.y).lineTo(target.x, target.y).build(), accent, 1.5);
        canvas.fillRoundedRect(new Rect(target.x - 7, target.y - 7, 14, 14), 7, white);
        canvas.fillRoundedRect(new Rect(target.x - 5, target.y - 5, 10, 10), 5, accent);
      }
      final suffix = gap ? "" : target != null ? " · " + target.kind : (input == ""
        && step > 0) ? " · Snap " + step + unit : "";
      canvas.fillRoundedRect(new Rect(x - 102, y - 13, 204, 26), 6, ink);
      final label = !gap ? axes[active].toUpperCase() + " " + amount + unit + suffix
        : !valid ? (input != "" && target != null ? "Check gap or face" : "Pick parallel outer face")
        : (persistent ? "Mate · " : "Gap ") + (input == "" ? "0" : input + "|") + " mm";
      surface.label(canvas, fonts, label, x, y, 198,
        input == "" ? white : Color.rgba(0.55, 0.87, 1, 1), 13);
    }
  }
}
