import haxeon.platform.NativeKitRuntime;
import nativekit.ffi.NativeKitTypes;
import haxeon.gpu.Surface;
import nativekit.scene.Scene;
import nativekit.scene.SceneView;
import nativekit.scene.SceneRenderer;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Transform;

class DepthCaptureTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function main():Int {
    var runtime = NativeKitRuntime.start();
    var options = new WindowOptions();
    options.set_width(64); options.set_height(64);
    options.set_title("Rendered depth test");
    options.set_owner(WindowHandle.invalid()); options.set_kind(WindowKind.Normal);
    var window = runtime.createWindow(options);
    var surface = Surface.create(window, 64, 64);
    var ready = false;
    var subscription = runtime.events.listen(value -> {
      switch value {
        case SurfaceReady(source): if (source.rawValue() == surface.nativeHandle().rawValue()) ready = true;
        case _:
      }
    });
    var deadline = Sys.time() + 5;
    while (!ready && Sys.time() < deadline) runtime.events.poll();
    check(ready, "GPU surface did not become ready");
    var gpu = surface.createRenderer();
    var renderer = SceneRenderer.create(gpu.nativeHandle());
    var scene = Scene.create();
    var geometry = scene.createGeometry();
    var mesh = new GeometryData();
    mesh.addVertex(-0.8, -0.8, 0); mesh.addVertex(0.8, -0.8, 0); mesh.addVertex(0, 0.8, 0);
    mesh.addTriangle(0, 1, 2); mesh.setBounds(-0.8, -0.8, 0, 0.8, 0.8, 0);
    scene.setGeometryData(geometry, mesh);
    var material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(0.5, 0.5, 0.5));
    var transaction = scene.beginTransaction();
    var node = transaction.createNode();
    transaction.setGeometry(node, geometry); transaction.setMaterial(node, material);
    transaction.commit();
    var snapshot = scene.snapshot();
    var view = new SceneView().setViewProjection(Transform.identity());
    var depth = renderer.captureDepth(snapshot, view, 64, 64);
    check(depth.length == 64 * 64 * 4, "Depth byte dimensions differ");
    check(Math.abs(depth.getFloat((32 * 64 + 32) * 4) - 0.5) < 1e-5, "Rendered triangle depth differs");
    check(Math.abs(depth.getFloat(0) - 1) < 1e-5, "Background must remain at far depth");
    var moved = scene.beginTransaction();
    moved.setTransform(node, Transform.identity().translated(0, 0, 0.4)); moved.commit();
    var movedSnapshot = scene.snapshot();
    var farther = renderer.captureDepth(movedSnapshot, view, 64, 64);
    check(Math.abs(farther.getFloat((32 * 64 + 32) * 4) - 0.7) < 1e-5,
      "Depth capture did not follow the rendered geometry displacement");
    movedSnapshot.dispose(); snapshot.dispose(); renderer.dispose(); scene.dispose();
    subscription.dispose(); gpu.dispose(); surface.dispose(); runtime.dispose();
    Sys.println("Rendered depth: triangle 0.5, moved triangle 0.7, background 1; passed");
    return 0;
  }
}
