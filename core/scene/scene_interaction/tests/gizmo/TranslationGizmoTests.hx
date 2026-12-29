import materia.spatial.Vec3;
import nativekit.scene.gizmo.GizmoBasis;
import nativekit.scene.gizmo.GizmoCamera;
import nativekit.scene.gizmo.GizmoPoint;
import nativekit.scene.gizmo.RotationGizmo;
import nativekit.scene.gizmo.TranslationGizmo;
import nativekit.scene.gizmo.TranslationHandle;
import nativekit.scene.gizmo.TranslationShape;

class TranslationGizmoTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function close(value:Float, expected:Float):Bool return Math.abs(value - expected) < 0.000001;
  static function rejects(action:() -> Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Expected gizmo rejection");
  }
  static function camera(distance:Float = 10, width:Float = 800,
      height:Float = 600):GizmoCamera return GizmoCamera(Vec3(distance, distance, distance),
    Vec3(0, 0, 0),
    Vec3(0, 0, 1),
    width,
    height);
  static function shape(layout:TranslationGizmo, handle:TranslationHandle):TranslationShape {
    for (value in layout.shapes()) {
      if (value.handle == handle) return value;
    }
    throw "Missing test handle";
  }
  static function center(shape:TranslationShape):GizmoPoint {
    var x = 0.0;
    var y = 0.0;
    var depth = 0.0;
    final vertices = shape.points();
    for (point in vertices) {
      x += point.x / vertices.length;
      y += point.y / vertices.length;
      depth += point.depth / vertices.length;
    }
    return GizmoPoint(x, y, depth);
  }
  static function main():Void {
    ScaleGizmoTests.run();
    final rotationView = camera();
    final rotationPivot = Vec3(0, 0, 0);
    for (rotationBasis in [
      GizmoBasis.world(),
      GizmoBasis.fromQuaternion(0, 0, Math.sin(Math.PI / 12), Math.cos(Math.PI / 12))
    ]) {
      final rotation = RotationGizmo(rotationView, rotationPivot, 75, rotationBasis);
      check(rotation.shapes().length == 3, "Missing rotation rings");
      for (shape in rotation.shapes()) {
        var start:Null<GizmoPoint> = null;
        for (point in shape.points()) {
          if (rotation.pick(point.x, point.y) == shape.handle) {
            start = point;
            break;
          }
        }
        if (start == null) throw "No pickable rotation ring";
        final startPoint = start;
        final drag = rotation.begin(shape.handle, startPoint.x, startPoint.y, 15);
        check(drag.update(startPoint.x, startPoint.y) == 0, "Rotation grab jumped");
        final axis = rotation.basis.axis(shape.handle);
        final ray = rotationView.rayDirection(startPoint.x, startPoint.y);
        final hit = rotationView.eye.add(ray.scale(axis.dot(rotationPivot.sub(rotationView.eye))
          / axis.dot(ray))).sub(rotationPivot);
        for (angle in [45.0, 170.0, 190.0, 270.0, 350.0, 370.0]) {
          final rad = angle * Math.PI / 180;
          final target = rotationView.project(rotationPivot.add(hit.scale(Math.cos(rad)))
            .add(axis.cross(hit).scale(Math.sin(rad))));
          if (target == null) throw "Missing rotation test projection";
          final proposed = drag.update(target.x, target.y);
          check(proposed != null && close(proposed, Math.fround(angle / 15) * 15),
            "Rotation sign, unwrap or snap failed");
        }
        final last = drag.lastDegrees;
        check(drag.update(Math.NaN, 0) == null && drag.lastDegrees == last, "Invalid rotation replaced valid angle");
        drag.finish();
        rejects(() -> drag.update(startPoint.x, startPoint.y));
      }
      rejects(() -> rotation.begin(AxisX, 400, 300));
      check(rotation.shapes().length == 3, "Expected three rotation rings");
    }
    final view = camera();
    final pivot = Vec3(0, 0, 0);
    final layout = TranslationGizmo(view, pivot);
    check(layout.shapes().length == 6, "Expected three axes and three plane pads");
    check(layout.shapes()[0].points().length == 2, "Expected a two-point axis");
    for (handle in [AxisX, AxisY, AxisZ, PlaneXY, PlaneXZ, PlaneYZ]) {
      final origin = center(shape(layout, handle));
      check(layout.pick(origin.x, origin.y) == handle, "Draw/pick disagree at handle center");
      for (_ in 0...10) check(layout.pick(origin.x, origin.y) == handle, "Picking is nondeterministic");
      final drag = layout.begin(handle, origin.x, origin.y);
      final zero = drag.update(origin.x, origin.y);
      check(zero != null && close(zero.x, 0) && close(zero.y, 0) && close(zero.z, 0), "Grab caused movement");
      final axes = switch handle {
        case AxisX, AxisY, AxisZ:
          [TranslationGizmo.axis(handle)];
        default:
          TranslationGizmo.planeAxes(handle);
      };
      var expected = axes[0].scale(0.5);
      if (axes.length == 2) expected = expected.add(axes[1].scale(0.3));
      var startWorld = pivot;
      // Reconstruct the actual initial plane hit, independently, using its ray and known constraint.
      final normal = axes.length
        == 1 ? view.eye.normalized().sub(axes[0].scale(axes[0].dot(view.eye.normalized()))).normalized()
        : axes[0].cross(axes[1]);
      final ray = view.rayDirection(origin.x, origin.y);
      final t = normal.dot(pivot.sub(view.eye)) / normal.dot(ray);
      startWorld = view.eye.add(ray.scale(t));
      final target = view.project(startWorld.add(expected));
      if (target == null) throw "Test motion not projected";
      final proposed = drag.update(target.x, target.y);
      check(proposed != null && close(proposed.x, expected.x) && close(proposed.y, expected.y) && close(proposed.z,
        expected.z),
        "Axis/plane constraint returned wrong World motion");
      drag.update(origin.x, origin.y);
      check(close(drag.lastDelta.x, 0) && close(drag.lastDelta.y, 0) && close(drag.lastDelta.z, 0),
        "Drag accumulated previous updates");
      drag.update(target.x, target.y);
      final saved = drag.lastDelta;
      check(drag.update(Math.NaN,
        0) == null && drag.lastDelta == saved, "Invalid update discarded last valid proposal");
      check(drag.finish() == saved && drag.closed, "Finish did not return last valid proposal");
      rejects(() -> drag.update(0, 0));
      rejects(() -> drag.finish());
    }
    rejects(() -> GizmoBasis(Vec3(2, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)));
    rejects(() -> GizmoBasis.fromQuaternion(0, 0, 0, 0));
    rejects(() -> GizmoBasis.fromQuaternion(Math.NaN, 0, 0, 1));
    final basis = GizmoBasis.fromQuaternion(0, 0, Math.sin(Math.PI / 8), Math.cos(Math.PI / 8));
    final localCamera = GizmoCamera(Vec3(0, 14, 10), pivot, Vec3(0, 0, 1), 800, 600);
    final oriented = TranslationGizmo(localCamera, pivot, 90, 8, basis);
    check(oriented.shapes().length == 6, "Missing oriented handles");
    for (handle in [AxisX, AxisY, AxisZ, PlaneXY, PlaneXZ, PlaneYZ]) {
      final grab = center(shape(oriented, handle));
      final axes = switch handle {
        case AxisX, AxisY, AxisZ:
          [basis.axis(handle)];
        default:
          basis.planeAxes(handle);
      };
      final eye = localCamera.eye.normalized();
      final normal = axes.length
        == 1 ? eye.sub(axes[0].scale(axes[0].dot(eye))).normalized() : axes[0].cross(axes[1]);
      final ray = localCamera.rayDirection(grab.x, grab.y);
      final start = localCamera.eye.add(ray.scale(normal.dot(pivot.sub(localCamera.eye)) / normal.dot(ray)));
      var movement = axes[0].scale(0.7);
      if (axes.length == 2) movement = movement.add(axes[1].scale(-0.3));
      final target = localCamera.project(start.add(movement));
      if (target == null) throw "Missing oriented target";
      final drag = oriented.begin(handle, grab.x, grab.y, 0.5);
      final zero = drag.update(grab.x, grab.y);
      check(zero != null && close(zero.dot(zero), 0), "Oriented grab jumped");
      final delta = drag.update(target.x, target.y);
      var expected = axes[0].scale(0.5);
      if (axes.length == 2) expected = expected.add(axes[1].scale(-0.5));
      check(delta != null && close(delta.x, expected.x) && close(delta.y, expected.y) && close(delta.z, expected.z),
        "Oriented snapping used World components");
      drag.cancel();
    }
    final followed = layout.translatedShapes(Vec3(0.5, 0.0, 0.0));
    check(followed.length == layout.shapes().length && followed[0].handle == layout.shapes()[0].handle,
      "Following geometry changed captured handles");
    final followedTip = followed[0].points()[1];
    final expectedTip = view.project(Vec3(layout.worldSize + 0.5, 0, 0));
    check(expectedTip != null && close(followedTip.x, expectedTip.x) && close(followedTip.y, expectedTip.y),
      "Following geometry ignored absolute World displacement");
    final planeOrigin = center(shape(layout, PlaneXY));
    final planeDrag = layout.begin(PlaneXY, planeOrigin.x, planeOrigin.y);
    planeDrag.update(planeOrigin.x + 10, planeOrigin.y);
    final valid = planeDrag.lastDelta;
    final tangent = Math.tan(50 * Math.PI / 360);
    final horizonY = view.height * 0.5 * (1 + view.forward.z / view.up.z / tangent);
    check(planeDrag.update(400, horizonY) == null && planeDrag.lastDelta == valid,
      "Near-parallel ray replaced valid displacement");
    check(planeDrag.update(400, -100000) == null && planeDrag.lastDelta == valid,
      "Behind-eye intersection replaced valid displacement");
    check(planeDrag.update(planeOrigin.x, planeOrigin.y) != null, "Constraint did not recover after invalid ray");
    planeDrag.cancel();
    final offGrid = TranslationGizmo(view, Vec3(0.17, 0.29, 0.41));
    final offGridOrigin = center(shape(offGrid,
      AxisX));
    final offGridDrag = offGrid.begin(AxisX, offGridOrigin.x, offGridOrigin.y, 0.5);
    final offGridZero = offGridDrag.update(offGridOrigin.x, offGridOrigin.y);
    check(offGridZero != null && offGridZero.x == 0, "Snapping moved an off-grid pivot on grab");
    offGridDrag.cancel();
    final nearView = GizmoCamera(Vec3(0, -10, 0), pivot, Vec3(0, 0, 1), 800, 600,
      {fovDegrees: 50, near: 1, far: 20});
    check(TranslationGizmo(nearView, Vec3(0, -9.5, 0)).shapes().length == 0
      && TranslationGizmo(nearView,
      Vec3(0, 20, 0)).shapes().length == 0,
      "Depth clipping produced pickable handles");
    check(layout.pick(-1, 0) == null && layout.pick(400, 300) == null, "Outside/center pixel selected a handle");
    final scaled = TranslationGizmo(camera(100), pivot);
    for (index in 0...layout.shapes().length) {
      final a = layout.shapes()[index].points();
      final b = scaled.shapes()[index].points();
      for (vertex in 0...a.length) {
        check(close(a[vertex].x, b[vertex].x) && close(a[vertex].y, b[vertex].y),
          "Zoom changed logical handle size");
      }
    }
    final highDpi = TranslationGizmo(camera(10, 1600, 1200), pivot);
    final a = center(shape(layout, AxisX));
    final b = center(shape(highDpi, AxisX));
    check(Math.abs((a.x - 400) - (b.x - 800)) < 3 && Math.abs((a.y - 300) - (b.y - 600)) < 3,
      "Viewport sizing changed logical handle extent");
    final front = GizmoCamera(Vec3(0,
      -10, 0), pivot, Vec3(0, 0, 1), 800, 600);
    final frontLayout = TranslationGizmo(front,
      pivot);
    for (value in frontLayout.shapes()) {
      check(value.handle != AxisY && value.handle != PlaneXY
        && value.handle != PlaneYZ,
        "Edge-on constraints remained visible/pickable");
    }
    check(TranslationGizmo(front, Vec3(0, -20, 0)).shapes().length == 0,
      "Behind-eye pivot generated handles");
    check(TranslationGizmo(front, Vec3(100, 0, 0)).shapes().length == 0,
      "Offscreen pivot generated handles");
    final snapOrigin = center(shape(layout, AxisX));
    final snapped = layout.begin(AxisX, snapOrigin.x, snapOrigin.y, 0.5);
    final continuous = layout.begin(AxisX, snapOrigin.x, snapOrigin.y);
    final p = GizmoPoint(snapOrigin.x + 15,
      snapOrigin.y, 1);
    final movement = continuous.update(p.x, p.y);
    final quantized = snapped.update(p.x,
      p.y);
    check(movement != null && quantized != null && close(quantized.x, Math.fround(movement.x / 0.5) * 0.5),
      "Snap did not quantize displacement increment");
    snapped.cancel();
    rejects(() -> snapped.update(0, 0));
    rejects(() -> layout.begin(AxisX, 400, 300));
    rejects(() -> layout.begin(AxisX, snapOrigin.x, snapOrigin.y, -1));
    rejects(() -> GizmoCamera(pivot, pivot, Vec3(0, 0, 1), 800, 600));
    rejects(() -> GizmoCamera(Vec3(0, 0, 10), pivot, Vec3(0, 0, 1), 800, 600));
    rejects(() -> TranslationGizmo(view, pivot, Math.NaN));
    println("Translation gizmo draw/pick, frozen axis/plane constraints, screen sizing, snapping, invalid updates and lifecycle tests passed");
  }
}
