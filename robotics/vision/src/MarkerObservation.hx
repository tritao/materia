package materia.vision;

import materia.spatial.Transform3;

class MarkerObservation {
  public final corners:Array<{x:Float, y:Float}>;
  public final camera_T_marker:Transform3;
  public function new(public final id:Int,
      corners:Array<{x:Float, y:Float}>,
      pose:Transform3,
      public final rmsReprojectionError:Float,
      public final confidence:Float) {
    this.corners = corners;
    this.camera_T_marker = pose;
  }
}
