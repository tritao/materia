package robotkit.localization;

import spatialkit.Pose2;

/** A pose estimate with explicit frame, uncertainty, and clock identity. */
class LocalizationState {
  /** The pose of `bodyFrame` expressed in `referenceFrame`. */
  public final pose:Pose2;

  public function new(public final sequence:Int64,
      pose:Pose2,
      public final referenceFrame:String,
      public final bodyFrame:String,
      public final covariance:PoseCovariance2,
      public final quality:LocalizationQuality,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String) {
    if (pose == null
      || covariance == null || quality == null) {
      throw "Localization state requires a pose, covariance, and quality";
    }
    if (referenceFrame == null || referenceFrame == "" || bodyFrame == null || bodyFrame == ""
      || referenceFrame == bodyFrame) {
      throw "Localization state requires distinct non-empty frame IDs";
    }
    if (sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "") {
      throw "Localization state requires source and receive clock IDs";
    }
    this.pose = pose;
  }
}
