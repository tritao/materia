package materia.vision;

import VisionKitNative;
import materia.spatial.Transform3;

/** Optional lens distortion model and radial/tangential coefficients. */
typedef CameraDistortion = {
  ?model:Int,
  ?k1:Float,
  ?k2:Float,
  ?p1:Float,
  ?p2:Float,
  ?k3:Float
}

/** Materia camera convention: +X forward, +Y left, +Z up. */
class CameraModel {
  public final distortionModel:Int;
  public final k1:Float;
  public final k2:Float;
  public final p1:Float;
  public final p2:Float;
  public final k3:Float;

  public function new(public final width:Int,
      public final height:Int,
      public final fx:Float,
      public final fy:Float,
      public final cx:Float,
      public final cy:Float,
      ?distortion:CameraDistortion) {
    final distortionModel = distortion?.model ?? 0;
    final k1 = distortion?.k1 ?? 0.0;
    final k2 = distortion?.k2 ?? 0.0;
    final p1 = distortion?.p1 ?? 0.0;
    final p2 = distortion?.p2 ?? 0.0;
    final k3 = distortion?.k3 ?? 0.0;
    if (width <= 0
      || height <= 0 || !Math.isFinite(fx) || !Math.isFinite(fy) || !Math.isFinite(cx) || !Math.isFinite(cy)
      || !Math.isFinite(k1) || !Math.isFinite(k2) || !Math.isFinite(p1) || !Math.isFinite(p2) || !Math.isFinite(k3)
      || fx <= 0 || fy <= 0 || (distortionModel != 0 && distortionModel != 1)) {
      throw "Invalid camera model";
    }
    this.distortionModel = distortionModel;
    this.k1 = k1;
    this.k2 = k2;
    this.p1 = p1;
    this.p2 = p2;
    this.k3 = k3;
  }

  public function native():vk_camera_model {
    final n = new vk_camera_model();
    n.set_struct_size(vk_camera_model.byteSize());
    n.set_width(width);
    n.set_height(height);
    n.set_fx(fx);
    n.set_fy(fy);
    n.set_cx(cx);
    n.set_cy(cy);
    n.set_distortion_model(distortionModel);
    n.set_k1(k1);
    n.set_k2(k2);
    n.set_p1(p1);
    n.set_p2(p2);
    n.set_k3(k3);
    return n;
  }

  public static function fromNative(n:vk_camera_model):CameraModel {
    return CameraModel(n.get_width(),
      n.get_height(),
      n.get_fx(),
      n.get_fy(),
      n.get_cx(),
      n.get_cy(),
      {
        model: n.get_distortion_model(),
        k1: n.get_k1(),
        k2: n.get_k2(),
        p1: n.get_p1(),
        p2: n.get_p2(),
        k3: n.get_k3()
      });
  }

  /** Projects metre points in the Materia camera frame into pixels. */
  public function project(points:Array<{x:Float, y:Float, z:Float}>):Array<{x:Float, y:Float}> {
    if (points == null || points.length == 0) throw "Expected camera points";
    final input:Array<vk_point3> = [];
    for (p in points) {
      final n = new vk_point3();
      n.set_x(p.x);
      n.set_y(p.y);
      n.set_z(p.z);
      input.push(n);
    }
    final result = VisionKitNative.vk_project_points(native(), input);
    if (result.status != VkResult.Ok) throw 'Projection failed with VisionKit error ${result.status}';
    return [for (p in result.out_pixels) {
      x: p.get_x(), y: p.get_y()
    }];
  }

  /** Returns unit rays in the Materia camera frame. */
  public function unproject(pixels:Array<{x:Float, y:Float}>):Array<{x:Float, y:Float, z:Float}> {
    if (pixels == null || pixels.length == 0) throw "Expected pixels";
    final input:Array<vk_pixel> = [];
    for (p in pixels) {
      final n = new vk_pixel();
      n.set_x(p.x);
      n.set_y(p.y);
      input.push(n);
    }
    final result = VisionKitNative.vk_unproject_points(native(), input);
    if (result.status != VkResult.Ok) throw 'Unprojection failed with VisionKit error ${result.status}';
    return [for (p in result.out_rays) {
      x: p.get_x(), y: p.get_y(), z: p.get_z()
    }];
  }

  /** Object points are metres in the object's Materia frame. */
  public function solvePnP(objectPoints:Array<{x:Float, y:Float, z:Float}>,
      pixels:Array<{x:Float, y:Float}>,
      ippeSquare:Bool = false):PoseEstimate {
    if (objectPoints == null || pixels == null
      || objectPoints.length != pixels.length || objectPoints.length < 4) {
      throw "PnP requires matching points";
    }
    final objects:Array<vk_point3> = [];
    final images:Array<vk_pixel> = [];
    for (p in objectPoints) {
      final n = new vk_point3();
      n.set_x(p.x);
      n.set_y(p.y);
      n.set_z(p.z);
      objects.push(n);
    }
    for (p in pixels) {
      final n = new vk_pixel();
      n.set_x(p.x);
      n.set_y(p.y);
      images.push(n);
    }
    final pose = new vk_pose3();
    pose.set_struct_size(vk_pose3.byteSize());
    final result = VisionKitNative.vk_solve_pnp(native(), objects, images, ippeSquare ? 1 : 0, pose);
    if (result.status != VkResult.Ok) throw 'PnP failed with VisionKit error ${result.status}';
    return PoseEstimate(Transform3(pose.get_x(),
      pose.get_y(),
      pose.get_z(),
      pose.get_qx(),
      pose.get_qy(),
      pose.get_qz(),
      pose.get_qw()),
      result.out_reprojection_errors);
  }
}
