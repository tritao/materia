package materia.robot.perception;

import materia.spatial.Pose2;

/** Sequence and dual-clock timestamps attached to a semantic detection. */
typedef DetectionStamp = {
  sourceSequence:Int64,
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String
}

/** Immutable semantic detection derived from one source observation. */
class Detection {
  public final pose:Pose2;
  public final sourceSequence:Int64;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;

  public function new(public final id:String,
      public final kind:String,
      public final confidence:Float,
      pose:Pose2,
      public final frameId:String,
      stamp:DetectionStamp) {
    final sourceClockId = stamp.sourceClockId;
    final receivedClockId = stamp.receivedClockId;
    if (id == null || id == "" || kind == null || kind == ""
      || pose == null || frameId == null || frameId == "" || !Math.isFinite(confidence) || confidence < 0.0
      || confidence > 1.0 || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "") {
      throw "Detection requires identity, frame, pose, confidence, and clock metadata";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
    this.sourceSequence = stamp.sourceSequence;
    this.sourceTimestampNs = stamp.sourceTimestampNs;
    this.receivedTimestampNs = stamp.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
  }
}
