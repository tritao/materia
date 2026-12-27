package robotkit.perception;

import spatialkit.Pose2;

/** Immutable semantic detection derived from one source observation. */
class Detection {
  public final pose:Pose2;

  public function new(public final id:String,
      public final kind:String,
      public final confidence:Float,
      pose:Pose2,
      public final frameId:String,
      public final sourceSequence:Int64,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String) {
    if (id == null || id == "" || kind == null || kind == ""
      || pose == null || frameId == null || frameId == "" || !Math.isFinite(confidence) || confidence < 0.0
      || confidence > 1.0 || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "") {
      throw "Detection requires identity, frame, pose, confidence, and clock metadata";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
  }
}
