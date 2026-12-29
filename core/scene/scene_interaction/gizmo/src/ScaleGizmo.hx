package nativekit.scene.gizmo;

import materia.spatial.Vec3;
import nativekit.scene.gizmo.ScaleHandle;
import std.collections.ReadonlyArray;

/** Positive local-axis and uniform scale factors, using frozen screen geometry. */
class ScaleGizmo {
  final geometry:Array<ScaleShape> = [];
  public function new(public final camera:GizmoCamera, public final pivot:Vec3, public final basis:GizmoBasis,
      public final pixels:Float = 90) {
    if (camera == null || !pivot.isFinite()
      || basis == null || !Math.isFinite(pixels) || pixels < 24 || pixels > 512) {
      throw "Invalid scale layout";
    }
    final center = camera.project(pivot);
    if (center == null || !camera.contains(center.x, center.y)) return;
    final size = camera.worldLength(pivot, pixels);
    final eye = camera.eye.sub(pivot).normalized();
    for (handle in [ScaleX, ScaleY, ScaleZ]) {
      final axis = switch handle {
        case ScaleX:
          basis.x;
        case ScaleY:
          basis.y;
        default:
          basis.z;
      };
      if (Math.abs(axis.dot(eye)) > 0.99) continue;
      final start = camera.project(pivot.add(axis.scale(size * 0.16)));
      final tip = camera.project(pivot.add(axis.scale(size)));
      if (start == null || tip == null) continue;
      final dx = tip.x - center.x;
      final dy = tip.y - center.y;
      if (dx * dx + dy * dy < 576) continue;
      geometry.push(ScaleShape(handle, [start, tip]));
    }
    geometry.push(ScaleShape(Uniform,
      [
        GizmoPoint(center.x - 6, center.y - 6, center.depth),
        GizmoPoint(center.x + 6, center.y - 6, center.depth),
        GizmoPoint(center.x + 6, center.y + 6, center.depth),
        GizmoPoint(center.x - 6, center.y + 6, center.depth)
      ]));
  }
  public function shapes():ReadonlyArray<ScaleShape> return geometry;
  public function pick(x:Float, y:Float):Null<ScaleHandle> {
    if (!camera.contains(x, y)) return null;
    for (shape in geometry) {
      if (shape.handle == Uniform && shape.distance(x, y) == 0) return Uniform;
    }
    var best:Null<ScaleHandle> = null;
    var distance = 8.0;
    for (shape in geometry) {
      final value = shape.distance(x, y);
      if (value != null && value < distance) {
        best = shape.handle;
        distance = value;
      }
    }
    return best;
  }
  public function begin(handle:ScaleHandle, x:Float, y:Float, snapFactor:Float = 0):ScaleDrag {
    if (handle == null || pick(x, y) != handle) throw "Scale must begin on a visible picked handle";
    final center = camera.project(pivot);
    if (center == null) throw "Missing scale pivot";
    var dx = 1 / Math.sqrt(2);
    var dy = -dx;
    var span = pixels;
    if (handle != Uniform) {
      for (shape in geometry) {
        if (shape.handle == handle) {
          final points = shape.points();
          final tip = points[1];
          dx = tip.x - center.x;
          dy = tip.y - center.y;
          span = Math.sqrt(dx * dx + dy * dy);
          dx /= span;
          dy /= span;
        }
      }
    }
    return ScaleDrag(handle, x, y, dx, dy, span, snapFactor);
  }
  public static function label(handle:ScaleHandle):String return switch handle {
    case ScaleX:
      "X";
    case ScaleY:
      "Y";
    case ScaleZ:
      "Z";
    case Uniform:
      "All";
  };
}
