package materia.vision;

import materia.spatial.Transform3;

class PoseEstimate {
  public final camera_T_object:Transform3;
  public final reprojectionErrors:Array<Float>;
  public function new(pose:Transform3, errors:Array<Float>) {
    camera_T_object = pose;
    reprojectionErrors = errors;
  }
}
