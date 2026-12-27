import nativekit.scene.PerspectiveCamera;
import nativekit.scene.gizmo.GizmoBasis;
import nativekit.scene.gizmo.GizmoCamera;
import nativekit.scene.gizmo.GizmoPoint;
import nativekit.scene.gizmo.TranslationGizmo;
import nativekit.scene.gizmo.TranslationHandle;
import spatialkit.Vec3;
class CameraCompatibilityTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function main():Void {
    final camera = PerspectiveCamera();
    for (angle in [[0.0, 0.0], [-0.96, 0.56], [1.2, 1.48], [-2.0, -1.3]]) {
      camera.setAngle(angle[0], angle[1]);
      camera.frame(3, 2, 1, 5, 6, 4, 1.3333333333333333);
      final eye = camera.eyePosition();
      final snapshot = GizmoCamera(Vec3(eye[0], eye[1], eye[2]),
        Vec3(camera.targetX, camera.targetY, camera.targetZ),
        Vec3(0, 0, 1),
        800,
        600,
        {fovDegrees: PerspectiveCamera.FOV_Y, near: camera.clipNear, far: camera.clipFar});
      for (coordinate in [[400.0, 300.0], [200.0, 180.0], [700.0, 500.0]]) {
        final ray = camera.screenRay(coordinate[0], coordinate[1], 800, 600);
        final proposed = snapshot.rayDirection(coordinate[0],
          coordinate[1]);
        check(Math.abs(proposed.x - ray.directionX) < 1e-12
          && Math.abs(proposed.y - ray.directionY) < 1e-12 && Math.abs(proposed.z - ray.directionZ) < 1e-12,
          "Frozen gizmo rays disagree with pinned PerspectiveCamera");
        final point = Vec3(ray.originX + ray.directionX * camera.distance,
          ray.originY + ray.directionY * camera.distance,
          ray.originZ + ray.directionZ * camera.distance);
        final actual = camera.project(point.x, point.y, point.z, 800, 600);
        final projected = snapshot.project(point);
        if (actual == null || projected == null) throw "Expected projected compatibility point";
        check(Math.abs(actual.x - projected.x) < 0.0001 && Math.abs(actual.y - projected.y) < 0.0001,
          "Frozen gizmo projection disagrees with pinned PerspectiveCamera");
      }
    }
    final source =
      'Place "gesture" { entity "Parent" #c101 { type = "entity" Transform { position = [10, 0, 0] rotationDegrees = [0, 0, 90] scale = [2, 3, 4] } entity "Child" #c102 { type = "entity" Transform { position = [1, 2, 3] } } } }';
    final host = BtSceneHost(source,
      BtTransformBinding(std.fs.Files.readText(std.process.Environment.programPath().toString()
      + ".descriptors.json").unwrap()));
    host.select("c102", 0);
    final initial = host.entities()[1];
    camera.frame(initial.x, initial.y, initial.z, 6, 6, 6, 800.0 / 600.0);
    final eye = camera.eyePosition();
    final snapshot = GizmoCamera(Vec3(eye[0], eye[1], eye[2]),
      Vec3(camera.targetX, camera.targetY, camera.targetZ),
      Vec3(0, 0, 1),
      800,
      600);
    final layout = TranslationGizmo(snapshot, Vec3(initial.x, initial.y, initial.z));
    var start:Null<GizmoPoint> = null;
    for (shape in layout.shapes()) {
      if (shape.handle == AxisX) {
        final points = shape.points();
        start = GizmoPoint((points[0].x + points[1].x) * 0.5, (points[0].y + points[1].y) * 0.5, points[0].depth);
      }
    }
    if (start == null) throw "Expected consumer X handle";
    final drag = layout.begin(AxisX, start.x, start.y);
    final token = host.beginPositionPreview("c102", 0);
    final delta = drag.update(start.x + 20, start.y);
    if (delta == null) throw "Expected consumer displacement";
    host.updateWorldDisplacement(token, [delta.x, delta.y, delta.z]);
    final visible = host.displayEntities()[1];
    check(host.source == source && host.revision == 0
      && Math.abs(visible.x - initial.x - delta.x) < 0.00001 && Math.abs(visible.y - initial.y) < 0.00001,
      "Solver displacement did not feed isolated Documents preview");
    check(Math.abs(visible.localY - (2 - delta.x / 3)) < 0.00001,
      "Consumer drag did not convert rotated/nonuniform parent");
    check(drag.update(Math.NaN, 0) == null && host.displayEntities()[1].localY == visible.localY,
      "Rejected solver update changed document preview");
    drag.finish();
    host.commitPositionPreview(token);
    check(host.revision == 1 && Math.abs(host.entities()[1].x - visible.x) < 0.00001,
      "Gesture did not commit one matching World pose");
    host.undo(1);
    check(host.source == source, "Consumer gesture undo lost exact source");
    host.dispose();
    final localHost = BtSceneHost(source,
      BtTransformBinding(std.fs.Files.readText(std.process.Environment.programPath().toString()
      + ".descriptors.json").unwrap()));
    localHost.select("c102", 0);
    final localInitial = localHost.entities()[1];
    final basis = GizmoBasis.fromQuaternion(localInitial.qx, localInitial.qy, localInitial.qz, localInitial.qw);
    final localLayout = TranslationGizmo(snapshot,
      Vec3(localInitial.x, localInitial.y, localInitial.z),
      90,
      8,
      basis);
    var localStart:Null<GizmoPoint> = null;
    for (shape in localLayout.shapes()) {
      if (shape.handle == AxisX) {
        final points = shape.points();
        localStart = GizmoPoint((points[0].x + points[1].x) * 0.5,
          (points[0].y + points[1].y) * 0.5, points[0].depth);
      }
    }
    if (localStart == null) throw "Missing local X handle";
    final localDrag = localLayout.begin(AxisX,
      localStart.x, localStart.y, 0.1);
    final localToken = localHost.beginPositionPreview("c102",
      0);
    final localDelta = localDrag.update(localStart.x + 40, localStart.y);
    if (localDelta == null) throw "Missing local displacement";
    check(Math.abs(localDelta.x) < 0.000001 && Math.abs(localDelta.z) < 0.000001 && Math.abs(localDelta.y) > 0.01,
      "Local X did not follow composed parent rotation");
    localHost.updateWorldDisplacement(localToken, [localDelta.x, localDelta.y, localDelta.z]);
    final localVisible = localHost.displayEntities()[1];
    check(localHost.source == source && localHost.revision == 0
      && Math.abs(localVisible.localX - 1 - localDelta.y / 2) < 0.00001 && Math.abs(localVisible.localY - 2) < 0.00001,
      "Local gesture inherited parent scale instead of inverse mapping movement");
    localDrag.finish();
    localHost.commitPositionPreview(localToken);
    localHost.undo(1);
    check(localHost.source == source, "Local gesture undo lost exact source");
    final cancelled = localHost.beginPositionPreview("c102", 2);
    localHost.updateWorldDisplacement(cancelled, [localDelta.x, localDelta.y, localDelta.z]);
    localHost.cancelPositionPreview(cancelled);
    check(localHost.source == source && localHost.revision == 2, "Local cancellation changed canonical state");
    localHost.dispose();
    println("SceneKit translation solver to Documents parent-aware preview/commit/undo compatibility passed");
    println("Pinned SceneKit PerspectiveCamera and frozen gizmo ray/projection compatibility passed");
  }
}
