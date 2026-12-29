package materia.vision;

import VisionKitNative;
import materia.spatial.Transform3;
import std.bytes.Bytes;

/** Synchronous ArUco or AprilTag detector. Call dispose after use. */
class MarkerDetector implements std.Disposable {
  public static inline final ARUCO_4X4_50 = 1;
  public static inline final ARUCO_5X5_100 = 2;
  public static inline final APRILTAG_36H11 = 3;

  final owner:Ownedvk_marker_detector;
  var disposed:Bool = false;

  public function new(dictionary:Int, minPerimeterRate:Float = 0.03, refineCorners:Bool = true) {
    final params = new vk_marker_detector_params();
    params.set_struct_size(vk_marker_detector_params.byteSize());
    params.set_min_marker_perimeter_rate(minPerimeterRate);
    params.set_corner_refinement(refineCorners ? 1 : 0);
    final created = VisionKitNative.vk_marker_detector_create(dictionary, params);
    if (created.status != VkResult.Ok) throw 'Marker detector creation failed with VisionKit error ${created.status}';
    owner = created.out_detector;
  }

  /** One marker of `dictionary` as a gray8 square image of `sidePixels`, its one-bit black border included. */
  public static function image(dictionary:Int, id:Int, sidePixels:Int):Bytes {
    final result = VisionKitNative.vk_marker_image(dictionary, id, sidePixels, sidePixels * sidePixels);
    if (result.status != VkResult.Ok) throw 'Marker image failed with VisionKit error ${result.status}';
    final bytes = Bytes.alloc(sidePixels * sidePixels);
    for (i in 0...sidePixels * sidePixels) bytes.set(i, result.out_pixels[i]);
    return bytes;
  }

  public function detect(image:ImageView,
      model:CameraModel, markerSizeMetres:Float, capacity:Int = 64):Array<MarkerObservation> {
    if (disposed) throw "Marker detector has been disposed";
    if (capacity <= 0) throw "Marker capacity must be positive";
    var result = VisionKitNative.vk_marker_detect(owner.borrow(),
      image.native(),
      model.native(),
      markerSizeMetres,
      capacity);
    if (result.status == VkResult.ErrorLimit) {
      result = VisionKitNative.vk_marker_detect(owner.borrow(),
        image.native(),
        model.native(),
        markerSizeMetres,
        result.out_count);
    }
    if (result.status != VkResult.Ok) throw 'Marker detection failed with VisionKit error ${result.status}';
    final output:Array<MarkerObservation> = [];
    for (i in 0...result.out_count) {
      final marker = result.out_markers[i];
      final corners:Array<{x:Float, y:Float}> = [];
      for (j in 0...4) {
        final corner = marker.get_corners(j);
        corners.push({x: corner.get_x(), y: corner.get_y()});
      }
      final p = marker.get_camera_T_marker();
      output.push(MarkerObservation(marker.get_id(),
        corners,
        Transform3(p.get_x(), p.get_y(), p.get_z(), p.get_qx(), p.get_qy(), p.get_qz(), p.get_qw()),
        marker.get_rms_reprojection_error(),
        marker.get_confidence()));
    }
    return output;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }
}
