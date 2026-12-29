package materia.vision;

import VisionKitNative;
import materia.spatial.Transform3;

/** An eye-in-hand calibration: the camera's pose on the flange and how well the views agree with it. */
struct HandEyeSolution {
  public final flangeTCamera:Transform3;
  /** Largest distance of a view's implied target pose from their mean, metres. */
  public final translationSpread:Float;
  /** Largest angle of a view's implied target rotation from the first view's, radians. */
  public final rotationSpread:Float;
}

/** Hand-eye calibration (OpenCV, Park and Martin). */
class HandEye {
  static function toNativePose(pose:Transform3):vk_pose3 {
    final n = new vk_pose3();
    n.set_struct_size(vk_pose3.byteSize());
    n.set_x(pose.x);
    n.set_y(pose.y);
    n.set_z(pose.z);
    n.set_qx(pose.qx);
    n.set_qy(pose.qy);
    n.set_qz(pose.qz);
    n.set_qw(pose.qw);
    return n;
  }

  static function fromNativePose(n:vk_pose3):Transform3 {
    return Transform3(n.get_x(), n.get_y(), n.get_z(), n.get_qx(), n.get_qy(), n.get_qz(), n.get_qw());
  }

  /**
   * Solves flange_T_camera from the flange's pose in the robot base and the target's pose in the camera,
   * taken at the same instants. Needs three or more views with rotations about non-parallel axes.
   */
  public static function solve(baseTFlange:Array<Transform3>, cameraTTarget:Array<Transform3>):HandEyeSolution {
    if (baseTFlange == null || cameraTTarget == null || baseTFlange.length != cameraTTarget.length
      || baseTFlange.length < 3) {
      throw "Hand-eye calibration needs three or more paired views";
    }
    final out = new vk_pose3();
    out.set_struct_size(vk_pose3.byteSize());
    final residual = new vk_hand_eye_residual();
    residual.set_struct_size(vk_hand_eye_residual.byteSize());
    final result = VisionKitNative.vk_hand_eye([for (pose in baseTFlange) toNativePose(pose)],
      [for (pose in cameraTTarget) toNativePose(pose)],
      out,
      residual);
    if (result != VkResult.Ok) throw 'Hand-eye calibration failed with VisionKit error $result';
    return HandEyeSolution(flangeTCamera: fromNativePose(out),
      translationSpread: residual.get_translation_m(),
      rotationSpread: residual.get_rotation_rad());
  }

  /** Refines the mount and one stationary target directly against image corners. */
  public static function refine(model:CameraModel, baseTFlange:Array<Transform3>,
      cameraTTarget:Array<Transform3>, objectPoints:Array<{x:Float, y:Float, z:Float}>,
      pixels:Array<{x:Float, y:Float}>, viewIndices:Array<Int>):HandEyeSolution {
    if (baseTFlange.length < 3 || baseTFlange.length != cameraTTarget.length
      || objectPoints.length != pixels.length || pixels.length != viewIndices.length) {
      throw "Hand-eye refinement needs paired views and indexed image corners";
    }
    final objects:Array<vk_point3> = [], images:Array<vk_pixel> = [];
    for (point in objectPoints) {
      final value = new vk_point3();
      value.set_x(point.x);
      value.set_y(point.y);
      value.set_z(point.z);
      objects.push(value);
    }
    for (point in pixels) {
      final value = new vk_pixel();
      value.set_x(point.x);
      value.set_y(point.y);
      images.push(value);
    }
    final out = new vk_pose3();
    out.set_struct_size(vk_pose3.byteSize());
    final residual = new vk_hand_eye_residual();
    residual.set_struct_size(vk_hand_eye_residual.byteSize());
    final result = VisionKitNative.vk_refine_hand_eye(model.native(),
      [for (pose in baseTFlange) toNativePose(pose)],
      [for (pose in cameraTTarget) toNativePose(pose)],
      objects,
      images,
      viewIndices,
      out,
      residual);
    if (result != VkResult.Ok) throw 'Hand-eye refinement failed with VisionKit error $result';
    return HandEyeSolution(flangeTCamera: fromNativePose(out),
      translationSpread: residual.get_translation_m(),
      rotationSpread: residual.get_rotation_rad());
  }
}
