import haxeon.gpu.Renderer;
import haxeon.gpu.SurfaceOptions;
import haxeon.platform.app.Runtime;
import haxeon.platform.window.WindowOptions;
import nativekit.ffi.NativeKitTypes.WindowKind;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Scene;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.perception.LaserSeamEstimator;
import processkit.perception.LaserSeamTracker;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.render.SceneLaserProfiler;
import sensorkit.render.SceneLaserSource;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class DepthCaptureTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function renderedProfile(gpu:Renderer, scale:Float):Void {
    var renderer = SceneRenderer.create(gpu.nativeHandle());
    var scene = Scene.create();
    var geometry = scene.createGeometry();
    var mesh = new GeometryData();
    mesh.addVertex(0.2 * scale, 0.1 * scale, -0.1 * scale);
    mesh.addVertex(0.2 * scale, -0.1 * scale, -0.1 * scale);
    mesh.addVertex(0.2 * scale, -0.1 * scale, 0.1 * scale);
    mesh.addVertex(0.2 * scale, 0.1 * scale, 0.1 * scale);
    mesh.addTriangle(0, 1, 2);
    mesh.addTriangle(0, 2, 3);
    mesh.setBounds(0.2 * scale, -0.1 * scale, -0.1 * scale, 0.2 * scale, 0.1 * scale, 0.1 * scale);
    scene.setGeometryData(geometry, mesh);
    var material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    var transaction = scene.beginTransaction();
    var node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    var calibration = new LaserCalibration(64,
      64,
      0.6,
      0.01,
      1,
      new LaserPoint(0, 0, 1),
      0,
      new LaserPoint(0, -1, 0),
      0.01);
    var sensor = new SceneLaserProfiler(calibration, scale);
    var pose = Transform.identity();
    var profile = sensor.capture(renderer, snapshot, pose, "camera", 1, 1, 1.02, "simulation");
    var raw = renderer.captureDepth(snapshot, new SceneView().setViewProjection(sensor.viewProjection(pose)), 64, 64);
    var minimum = 1.0, maximum = 0.0;
    for (index in 0...64 * 64) {
      var d = raw.getFloat(index * 4);
      minimum = Math.min(minimum, d);
      maximum = Math.max(maximum, d);
    }
    println('Rendered profile diagnostic: ${profile.points.length} points, raw $minimum/$maximum, center ${raw.getFloat((32 * 64 + 32) * 4)}');
    check(profile.points.length == 64, "Rendered laser sheet must cross the plane in every column");
    for (point in profile.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 && Math.abs(point.z) < 1e-10,
        "Rendered metric profile must follow camera +X and calibrated +Z sheet normal");
    }
    var translatedPose = Transform.identity().translated(-0.01 * scale, 0, 0);
    var shifted = sensor.capture(renderer, snapshot, translatedPose, "camera", 2, 2, 2.02, "simulation");
    check(shifted.points.length == 64, "Translated camera lost its measured plane");
    for (point in shifted.points) {
      check(Math.abs(point.x - 0.21) < 1e-6,
        "Capture must use the supplied capture-time camera pose");
    }
    var plantView = new SceneView().replacePoses([node], [Transform.identity().translated(0.012 * scale, 0, 0)]);
    var movedPlant = sensor.capture(renderer, snapshot, pose, "camera", 4, 4, 4.02, "simulation", plantView);
    check(movedPlant.points.length == 64, "Capture-time plant pose lost the measured plane");
    for (point in movedPlant.points) {
      check(Math.abs(point.x - 0.212) < 1e-6,
        "Sensor must measure the plant pose override rather than the authored scene pose");
    }
    check(plantView.poseOverrideCount() == 1, "Sensor projection must preserve the host plant poses");
    var source = new SceneLaserSource<LaserPoint>(sensor, "camera", "simulation", 50, 0.02);
    check(source.capture(0, renderer, snapshot, translatedPose, plantView, new LaserPoint(-0.01, 0, 0)),
      "Source must capture its first sample");
    check(!source.captureDue(0.01) && source.deliver(0.01).length == 0, "Source rate and latency must be enforced");
    var delivered = source.deliver(0.02);
    check(delivered.length == 1 && delivered[0].profile.sequence == 1,
      "Source must deliver one stamped rendered observation");
    for (point in delivered[0].profile.points) {
      check(Math.abs(point.x + delivered[0].context.x - 0.212) < 1e-6,
        "Delayed source must reconstruct the moved plant with its retained capture-time camera context");
    }
    check(source.capture(0.5, renderer, snapshot, pose, plantView, new LaserPoint(0, 0, 0)),
      "Source must resume after missed ticks");
    check(!source.captureDue(0.501), "Source must not burst synthetic historical observations after missed ticks");
    check(source.deliver(0.52).length == 1, "Source must deliver only the actual resumed capture");
    var backwardsRejected = false;
    try source.captureDue(0.51) catch (_:Exception) backwardsRejected = true;
    check(backwardsRejected, "Source must reject a backwards capture clock");
    check(source.capture(0.6, renderer, snapshot, pose, plantView, new LaserPoint(0, 0, 0)),
      "Source must capture before clearing");
    source.clear();
    check(source.deliver(0.62).length == 0, "Leaving a run must discard pending sensor observations");
    var rotatedPose = Transform.identity();
    var angle = Math.PI / 4;
    rotatedPose.set(5, Math.cos(angle)).set(6, Math.sin(angle)).set(9, -Math.sin(angle)).set(10, Math.cos(angle));
    var rotated = sensor.capture(renderer, snapshot, rotatedPose, "camera", 3, 3, 3.02, "simulation");
    check(rotated.points.length == 64, "Rotated camera lost its measured sheet");
    for (point in rotated.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 && Math.abs(point.z) < 1e-10,
        "Camera rotation must preserve metric capture-frame coordinates");
    }
    var reflected = Transform.identity().set(5, -1);
    var rejected = false;
    try sensor.viewProjection(reflected) catch (_:Exception) rejected = true;
    check(rejected, "Reflection is not a rigid camera orientation");
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
    println('Rendered laser profile: $scale scene units/m, 64 points at 0.2 m and translated camera at 0.21 m; passed');
  }

  static function renderedCorner(gpu:Renderer):Void {
    var renderer = SceneRenderer.create(gpu.nativeHandle());
    var scene = Scene.create();
    var geometry = scene.createGeometry(), mesh = new GeometryData();
    for (y in [-0.1, 0.001, 0.1]) {
      for (z in [-0.1, 0.1]) mesh.addVertex(0.202 + Math.abs(y - 0.001), y, z);
    }
    mesh.addTriangle(0, 3, 2);
    mesh.addTriangle(0, 1, 3);
    mesh.addTriangle(2, 5, 4);
    mesh.addTriangle(2, 3, 5);
    mesh.setBounds(0.202, -0.1, -0.1, 0.303, 0.1, 0.1);
    scene.setGeometryData(geometry, mesh);
    var material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    var transaction = scene.beginTransaction(), node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    var calibration = new LaserCalibration(128,
      64,
      0.4,
      0.01,
      1,
      new LaserPoint(0, 0, 1),
      0,
      new LaserPoint(0, -1, 0),
      0.01);
    var sensor = new SceneLaserProfiler(calibration, 1);
    var profile = sensor.capture(renderer, snapshot, Transform.identity(), "camera", 1, 1, 1.02, "simulation");
    var measured = new LaserSeamEstimator().estimate(profile,
      calibration,
      Transform3.identity(),
      new Vec3(0.2, 0, 0),
      new Vec3(0, 0, 1),
      new Vec3(1, -1, 0),
      new Vec3(1, 1, 0));
    check(measured.correction.sub(new Vec3(0.002, 0.001, 0)).norm() < 0.00001,
      "Rendered face correspondence must recover the actual displaced corner");
    var source = new SceneLaserSource<Transform3>(sensor, "camera", "simulation", 50, 0.02);
    var capturePose = Transform3.from(new Vec3(-0.01, 0, 0), Quat.identity());
    source.capture(0, renderer, snapshot, Transform.identity().translated(-0.01, 0, 0), new SceneView(), capturePose);
    var tracker = new LaserSeamTracker("camera", "work", "simulation", 0.1);
    var packets = source.deliver(0.02);
    check(packets.length == 1, "Measured corner source did not deliver its capture");
    var packet = packets[0];
    tracker.receive(new LaserProfileCapture(packet.profile,
      calibration,
      packet.context,
      "work",
      packet.profile.captureTime,
      "simulation"),
      0.02);
    var delayed = tracker.measure(0.02, new Vec3(0.2, 0, 0), new Vec3(0, 0, 1), new Vec3(1, -1, 0), new Vec3(1, 1, 0));
    check(delayed.correction.sub(new Vec3(0.002, 0.001, 0)).norm() < 0.00001,
      "Delivered rendered corner must recover work-frame correction using its capture pose");
    var staleRejected = false;
    try tracker.measure(0.101, new Vec3(0.2, 0, 0), new Vec3(0, 0, 1), new Vec3(1, -1, 0), new Vec3(1, 1, 0))
    catch (_:Exception) staleRejected = true;
    check(staleRejected, "Rendered source cannot keep an old measurement fresh by polling it");
    println('Rendered seam: ${profile.points.length} profile points, measured correction ${measured.correction.toArray()}, residual ${measured.maxResidualMeters} m; passed');
    snapshot.dispose();
    renderer.dispose();
    scene.dispose();
  }

  static function main():Int {
    var runtime = Runtime.start();
    var options = new WindowOptions(64, 64) {title = "Rendered depth test", kind = WindowKind.Normal};
    var window = runtime.createWindow(options);
    var surface = window.createSurface(SurfaceOptions.forGpu(64, 64));
    var ready = false;
    var subscription = surface.onReady(() -> ready = true);
    var deadline = std.time.Clock.unixTime() + 5;
    while (!ready && std.time.Clock.unixTime() < deadline) runtime.events.poll();
    check(ready, "GPU surface did not become ready");
    var gpu = Renderer.create(surface).unwrap();
    var renderer = SceneRenderer.create(gpu.nativeHandle());
    var scene = Scene.create();
    var geometry = scene.createGeometry();
    var mesh = new GeometryData();
    mesh.addVertex(-0.8, -0.8, 0);
    mesh.addVertex(0.8, -0.8, 0);
    mesh.addVertex(0, 0.8, 0);
    mesh.addTriangle(0, 1, 2);
    mesh.setBounds(-0.8, -0.8, 0, 0.8, 0.8, 0);
    scene.setGeometryData(geometry, mesh);
    var material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    var transaction = scene.beginTransaction();
    var node = transaction.createNode();
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    var view = new SceneView().setViewProjection(Transform.identity());
    var depth = renderer.captureDepth(snapshot, view, 64, 64);
    check(depth.length == 64 * 64 * 4, "Depth byte dimensions differ");
    check(Math.abs(depth.getFloat((32 * 64 + 32) * 4) - 0.5) < 1e-5, "Rendered triangle depth differs");
    check(Math.abs(depth.getFloat(0) - 1) < 1e-5, "Background must remain at far depth");
    var moved = scene.beginTransaction();
    moved.setTransform(node, Transform.identity().translated(0, 0, 0.4));
    moved.commit();
    var movedSnapshot = scene.snapshot();
    var farther = renderer.captureDepth(movedSnapshot, view, 64, 64);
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
