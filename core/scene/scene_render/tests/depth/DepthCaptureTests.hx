import haxeon.gpu.Renderer;
import haxeon.gpu.SurfaceOptions;
import haxeon.platform.app.Runtime;
import haxeon.platform.window.WindowOptions;
import materia.process.perception.LaserSeamEstimator;
import materia.process.perception.LaserSeamTracker;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.sensor.LaserCalibration;
import materia.sensor.LaserProfile.LaserPoint;
import materia.sensor.render.SceneLaserProfiler;
import materia.sensor.render.SceneLaserSource;
import nativekit.ffi.NativeKitTypes.WindowKind;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Scene;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class DepthCaptureTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function renderedProfile(gpu:Renderer, scale:Float):Void {
    final renderer = SceneRenderer.create(gpu.nativeHandle());
    final scene = Scene.create();
    final geometry = scene.createGeometry();
    final mesh = GeometryData();
    mesh.addVertex(0.2 * scale, 0.1 * scale, -0.1 * scale);
    mesh.addVertex(0.2 * scale, -0.1 * scale, -0.1 * scale);
    mesh.addVertex(0.2 * scale, -0.1 * scale, 0.1 * scale);
    mesh.addVertex(0.2 * scale, 0.1 * scale, 0.1 * scale);
    mesh.addTriangle(0, 1, 2);
    mesh.addTriangle(0, 2, 3);
    mesh.setBounds(0.2 * scale, -0.1 * scale, -0.1 * scale, 0.2 * scale, 0.1 * scale, 0.1 * scale);
    scene.setGeometryData(geometry, mesh);
    final material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    final transaction = scene.beginTransaction();
    final node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    final snapshot = scene.snapshot();
    final calibration = LaserCalibration(64,
      64,
      0.6,
      0.01,
      1,
      {
        normal: LaserPoint(0, 0, 1),
        offsetMeters: 0,
        axis: LaserPoint(0, -1, 0),
        maxSurfaceStepMeters: 0.01
      });
    final sensor = SceneLaserProfiler(calibration, scale);
    final pose = Transform.identity();
    final profile = sensor.capture(renderer, snapshot, pose, {
      frame: "camera",
      sequence: 1,
      captureTime: 1,
      deliveryTime: 1.02,
      clock: "simulation"
    });
    final raw = renderer.captureDepth(snapshot, SceneView().setViewProjection(sensor.viewProjection(pose)), 64, 64);
    var minimum = 1.0;
    var maximum = 0.0;
    for (index in 0...64 * 64) {
      final d = raw.getFloat(index * 4);
      minimum = Math.min(minimum, d);
      maximum = Math.max(maximum, d);
    }
    println('Rendered profile diagnostic: ${profile.points.length} points, raw $minimum/$maximum, center ${raw.getFloat((32 * 64 + 32) * 4)}');
    check(profile.points.length == 64, "Rendered laser sheet must cross the plane in every column");
    for (point in profile.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 && Math.abs(point.z) < 1e-10,
        "Rendered metric profile must follow camera +X and calibrated +Z sheet normal");
    }
    final translatedPose = Transform.identity().translated(-0.01 * scale, 0, 0);
    final shifted = sensor.capture(renderer, snapshot, translatedPose, {
      frame: "camera",
      sequence: 2,
      captureTime: 2,
      deliveryTime: 2.02,
      clock: "simulation"
    });
    check(shifted.points.length == 64, "Translated camera lost its measured plane");
    for (point in shifted.points) {
      check(Math.abs(point.x - 0.21) < 1e-6,
        "Capture must use the supplied capture-time camera pose");
    }
    final plantView = SceneView().replacePoses([node], [Transform.identity().translated(0.012 * scale, 0, 0)]);
    final movedPlant = sensor.capture(renderer, snapshot, pose, {
      frame: "camera",
      sequence: 4,
      captureTime: 4,
      deliveryTime: 4.02,
      clock: "simulation"
    }, plantView);
    check(movedPlant.points.length == 64, "Capture-time plant pose lost the measured plane");
    for (point in movedPlant.points) {
      check(Math.abs(point.x - 0.212) < 1e-6,
        "Sensor must measure the plant pose override rather than the authored scene pose");
    }
    check(plantView.poseOverrideCount() == 1, "Sensor projection must preserve the host plant poses");
    final source = SceneLaserSource<LaserPoint>(sensor, "camera", "simulation", 50, 0.02);
    check(source.capture(0, renderer, snapshot, translatedPose, plantView, LaserPoint(-0.01, 0, 0)),
      "Source must capture its first sample");
    check(!source.captureDue(0.01) && source.deliver(0.01).length == 0, "Source rate and latency must be enforced");
    final delivered = source.deliver(0.02);
    check(delivered.length == 1 && delivered[0].profile.sequence == 1,
      "Source must deliver one stamped rendered observation");
    for (point in delivered[0].profile.points) {
      check(Math.abs(point.x + delivered[0].context.x - 0.212) < 1e-6,
        "Delayed source must reconstruct the moved plant with its retained capture-time camera context");
    }
    check(source.capture(0.5, renderer, snapshot, pose, plantView, LaserPoint(0, 0, 0)),
      "Source must resume after missed ticks");
    check(!source.captureDue(0.501), "Source must not burst synthetic historical observations after missed ticks");
    check(source.deliver(0.52).length == 1, "Source must deliver only the actual resumed capture");
    var backwardsRejected = false;
    try source.captureDue(0.51) catch (_:Exception) backwardsRejected = true;
    check(backwardsRejected, "Source must reject a backwards capture clock");
    check(source.capture(0.6, renderer, snapshot, pose, plantView, LaserPoint(0, 0, 0)),
      "Source must capture before clearing");
    source.clear();
    check(source.deliver(0.62).length == 0, "Leaving a run must discard pending sensor observations");
    final rotatedPose = Transform.identity();
    final angle = Math.PI / 4;
    rotatedPose.set(5, Math.cos(angle)).set(6, Math.sin(angle)).set(9, -Math.sin(angle)).set(10, Math.cos(angle));
    final rotated = sensor.capture(renderer, snapshot, rotatedPose, {
      frame: "camera",
      sequence: 3,
      captureTime: 3,
      deliveryTime: 3.02,
      clock: "simulation"
    });
    check(rotated.points.length == 64, "Rotated camera lost its measured sheet");
    for (point in rotated.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 && Math.abs(point.z) < 1e-10,
        "Camera rotation must preserve metric capture-frame coordinates");
    }
    final reflected = Transform.identity().set(5, -1);
    var rejected = false;
    try sensor.viewProjection(reflected) catch (_:Exception) rejected = true;
    check(rejected, "Reflection is not a rigid camera orientation");
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
    println('Rendered laser profile: $scale scene units/m, 64 points at 0.2 m and translated camera at 0.21 m; passed');
  }

  static function renderedCorner(gpu:Renderer):Void {
    final renderer = SceneRenderer.create(gpu.nativeHandle());
    final scene = Scene.create();
    final geometry = scene.createGeometry();
    final mesh = GeometryData();
    for (y in [-0.1, 0.001, 0.1]) {
      for (z in [-0.1, 0.1]) mesh.addVertex(0.202 + Math.abs(y - 0.001), y, z);
    }
    mesh.addTriangle(0, 3, 2);
    mesh.addTriangle(0, 1, 3);
    mesh.addTriangle(2, 5, 4);
    mesh.addTriangle(2, 3, 5);
    mesh.setBounds(0.202, -0.1, -0.1, 0.303, 0.1, 0.1);
    scene.setGeometryData(geometry, mesh);
    final material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    final transaction = scene.beginTransaction();
    final node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    final snapshot = scene.snapshot();
    final calibration = LaserCalibration(128,
      64,
      0.4,
      0.01,
      1,
      {
        normal: LaserPoint(0, 0, 1),
        offsetMeters: 0,
        axis: LaserPoint(0, -1, 0),
        maxSurfaceStepMeters: 0.01
      });
    final sensor = SceneLaserProfiler(calibration, 1);
    final profile = sensor.capture(renderer, snapshot, Transform.identity(), {
      frame: "camera",
      sequence: 1,
      captureTime: 1,
      deliveryTime: 1.02,
      clock: "simulation"
    });
    final measured = LaserSeamEstimator().estimate(profile,
      calibration,
      Transform3.identity(),
      Vec3(0.2, 0, 0),
      Vec3(0, 0, 1),
      Vec3(1, -1, 0),
      Vec3(1, 1, 0));
    check(measured.correction.sub(Vec3(0.002, 0.001, 0)).norm() < 0.00001,
      "Rendered face correspondence must recover the actual displaced corner");
    final source = SceneLaserSource<Transform3>(sensor, "camera", "simulation", 50, 0.02);
    final capturePose = Transform3.from(Vec3(-0.01, 0, 0), Quat.identity());
    source.capture(0, renderer, snapshot, Transform.identity().translated(-0.01, 0, 0), SceneView(), capturePose);
    final tracker = LaserSeamTracker("camera", "work", "simulation", 0.1);
    final packets = source.deliver(0.02);
    check(packets.length == 1, "Measured corner source did not deliver its capture");
    final packet = packets[0];
    tracker.receive(LaserProfileCapture(packet.profile,
      calibration,
      packet.context,
      "work",
      packet.profile.captureTime,
      "simulation"),
      0.02);
    final delayed = tracker.measure(0.02, Vec3(0.2, 0, 0), Vec3(0, 0, 1), Vec3(1, -1, 0), Vec3(1, 1, 0));
    check(delayed.correction.sub(Vec3(0.002, 0.001, 0)).norm() < 0.00001,
      "Delivered rendered corner must recover work-frame correction using its capture pose");
    var staleRejected = false;
    try tracker.measure(0.101, Vec3(0.2, 0, 0), Vec3(0, 0, 1), Vec3(1, -1, 0), Vec3(1, 1, 0))
    catch (_:Exception) staleRejected = true;
    check(staleRejected, "Rendered source cannot keep an old measurement fresh by polling it");
    println('Rendered seam: ${profile.points.length} profile points, measured correction ${measured.correction.toArray()}, residual ${measured.maxResidualMeters} m; passed');
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
  }

  static function main():Int {
    final runtime = Runtime.start();
    final options = WindowOptions(64, 64) {title = "Rendered depth test", kind = WindowKind.Normal};
    final window = runtime.createWindow(options);
    final surface = window.createSurface(SurfaceOptions.forGpu(64, 64));
    var ready = false;
    final subscription = surface.onReady(() -> ready = true);
    final deadline = std.time.Clock.unixTime() + 5;
    while (!ready && std.time.Clock.unixTime() < deadline) runtime.events.poll();
    check(ready, "GPU surface did not become ready");
    final gpu = Renderer.create(surface).unwrap();
    final renderer = SceneRenderer.create(gpu.nativeHandle());
    final scene = Scene.create();
    final geometry = scene.createGeometry();
    final mesh = GeometryData();
    mesh.addVertex(-0.8, -0.8, 0);
    mesh.addVertex(0.8, -0.8, 0);
    mesh.addVertex(0, 0.8, 0);
    mesh.addTriangle(0, 1, 2);
    mesh.setBounds(-0.8, -0.8, 0, 0.8, 0.8, 0);
    scene.setGeometryData(geometry, mesh);
    final material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    final transaction = scene.beginTransaction();
    final node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    final snapshot = scene.snapshot();
    final view = SceneView().setViewProjection(Transform.identity());
    final depth = renderer.captureDepth(snapshot, view, 64, 64);
    check(depth.length == 64 * 64 * 4, "Depth byte dimensions differ");
    check(Math.abs(depth.getFloat((32 * 64 + 32) * 4) - 0.5) < 1e-5, "Rendered triangle depth differs");
    check(Math.abs(depth.getFloat(0) - 1) < 1e-5, "Background must remain at far depth");
    final moved = scene.beginTransaction();
    moved.setTransform(node, Transform.identity().translated(0, 0, 0.4));
    moved.commit();
    final movedSnapshot = scene.snapshot();
    final farther = renderer.captureDepth(movedSnapshot, view, 64, 64);
    check(Math.abs(farther.getFloat((32 * 64 + 32) * 4) - 0.7) < 1e-5,
      "Depth capture did not follow the rendered geometry displacement");
    renderedProfile(gpu, 1);
    renderedProfile(gpu, 1000);
    renderedCorner(gpu);
    WeldTrackingGpuTests.run(gpu);
    TrackedWeldingGpuTests.run(gpu);
    movedSnapshot.dispose();
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
    subscription.dispose();
    gpu.dispose();
    surface.dispose();
    runtime.dispose();
    println("Rendered depth: triangle 0.5, moved triangle 0.7, background 1; passed");
    return 0;
  }
}
