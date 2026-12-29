import materia.project.SceneArtifact.SceneArtifactCameraModel;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** A planned camera view must contain every label and its quiet zone; corners are world metres. */
class TendingCameraView {
  public static inline final EDGE_MARGIN_PIXELS:Float = 2.0;

  public static function contains(model:SceneArtifactCameraModel,
      worldTCamera:Transform3,
      corners:Array<Vec3>):Bool {
    final inverse = worldTCamera.inverse();
    for (corner in corners) {
      final p = inverse.transformPointVec(corner);
      if (!Math.isFinite(p.x) || !Math.isFinite(p.y) || !Math.isFinite(p.z) || p.x < model.nearPlane
        || p.x > model.farPlane) {
        return false;
      }
      final u = model.cx - model.fx * p.y / p.x;
      final v = model.cy - model.fy * p.z / p.x;
      if (u < EDGE_MARGIN_PIXELS || u > model.width - 1 - EDGE_MARGIN_PIXELS || v < EDGE_MARGIN_PIXELS
        || v > model.height - 1 - EDGE_MARGIN_PIXELS) {
        return false;
      }
    }
    return corners.length > 0;
  }
}

class TendingCameraViewChecks {
  public static function run():Void {
    // A 520 by 280 mm label footprint, 14 mm below the aim plane: its long side cannot fit the old 300 mm / f=500 view.
    final corners = [for (y in [-0.26, 0.26]) for (z in [-0.14, 0.14]) Vec3(0.014, y, z)];
    final model = materia.machine.control.vision.DepthCamera.model();
    function require(ok:Bool, why:String):Void if (!ok) throw why;
    function camera(rotation:Quat, distance:Float):Transform3
      return Transform3.from(rotation.rotate(Vec3(-distance, 0, 0)), rotation);
    final oldModel = materia.machine.control.vision.DepthCamera.model();
    final old:SceneArtifactCameraModel = {
      width: oldModel.width,
      height: oldModel.height,
      fx: 500,
      fy: 500,
      cx: oldModel.cx,
      cy: oldModel.cy,
      nearPlane: oldModel.nearPlane,
      farPlane: oldModel.farPlane,
      imageNoise: oldModel.imageNoise,
      depthNoiseConstant: oldModel.depthNoiseConstant,
      depthNoiseQuadratic: oldModel.depthNoiseQuadratic,
      depthQuantization: oldModel.depthQuantization
    };
    require(!TendingCameraView.contains(old, camera(Quat.identity(), 0.3), corners),
      "old camera clips the corner markers");
    require(TendingCameraView.contains(model, camera(Quat.identity(), 0.35), corners),
      "the closer straight-down measurement contains every label and quiet zone");
    for (rotation in [
      Quat.identity(),
      Quat.fromAxisAngle(Vec3(0, 1, 0), 0.20),
      Quat.fromAxisAngle(Vec3(0, 1, 0), -0.20),
      Quat.fromAxisAngle(Vec3(0, 0, 1), 0.20),
      Quat.fromAxisAngle(Vec3(0, 0, 1), -0.20)
    ]) {
      require(TendingCameraView.contains(model, camera(rotation, 0.43), corners),
        "the wide view contains labels through both calibration tilts");
    }
    require(!TendingCameraView.contains(model, camera(Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI / 2), 0.4),
      corners),
      "a portrait roll that clips the wide tray is rejected");
    require(!TendingCameraView.contains(model, camera(Quat.identity(), 0.6), corners),
      "far depth range remains enforced");
    println("Tending camera frustum checks passed (9 assertions)");
  }
}
