package materia.robot.localization;

import materia.spatial.Pose2;

/** Source and receipt timestamps and clocks for a LocalizationState sample. */
typedef LocalizationStamp = {
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String
}

/** A pose estimate with explicit frame, uncertainty, and clock identity. */
class LocalizationState {
  /** The pose of `bodyFrame` expressed in `referenceFrame`. */
  public final pose:Pose2;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;

  public function new(public final sequence:Int64,
      pose:Pose2,
      public final referenceFrame:String,
      public final bodyFrame:String,
      public final covariance:PoseCovariance2,
      public final quality:LocalizationQuality,
      stamp:LocalizationStamp) {
    final sourceClockId = stamp.sourceClockId;
    final receivedClockId = stamp.receivedClockId;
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
    this.sourceTimestampNs = stamp.sourceTimestampNs;
    this.receivedTimestampNs = stamp.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
  }
}
