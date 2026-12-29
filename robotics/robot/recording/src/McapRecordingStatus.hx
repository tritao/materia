package materia.robot.recording;

class McapRecordingStatus {
  public function new(public final state:Int,
      public final accepted:Int64,
      public final written:Int64,
      public final dropped:Int64,
      public final queued:Int64,
      public final queuedBytes:Int64,
      public final error:String) {}
}
