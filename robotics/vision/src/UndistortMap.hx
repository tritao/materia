package materia.vision;

import VisionKitNative;

/** Reusable native remap. Dispose it after use. */
class UndistortMap implements std.Disposable {
  final owner:Ownedvk_undistort_map;
  public final rectified:CameraModel;
  var disposed:Bool = false;

  public function new(model:CameraModel, cropValid:Bool = false) {
    final rect = new vk_camera_model();
    rect.set_struct_size(vk_camera_model.byteSize());
    final created = VisionKitNative.vk_undistort_map_create(model.native(), cropValid ? 1 : 0, rect);
    if (created.status != VkResult.Ok) throw 'Map creation failed with VisionKit error ${created.status}';
    owner = created.out_map;
    rectified = CameraModel.fromNative(rect);
  }

  public function remap(src:ImageView, dst:ImageView):Void {
    if (disposed) throw "Undistort map has been disposed";
    final result = VisionKitNative.vk_undistort_image(owner.borrow(), src.native(), dst.native());
    if (result != VkResult.Ok) throw 'Remap failed with VisionKit error $result';
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }
}
