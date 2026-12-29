package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingSnapshotMsg {
  @:id(1) public var id:String;
  @:id(2) public var sourceSequence:Int64;
  @:id(3) public var sourceTimestampNs:Int64;
  @:id(4) public var receivedTimestampNs:Int64;
  @:id(5) public var sourceClockId:String;
  @:id(6) public var receivedClockId:String;
  @:id(7) public var positions:Array<Float>;
  @:id(8) public var velocities:Array<Float>;
  @:id(9) public var efforts:Array<Float>;
  @:id(10) public var sensors:Array<RecordingSensorMsg>;
  @:id(11) public var mode:Int;
  @:id(12) public var faultCode:Int;
  @:id(13) public var safety:Int;
  @:id(14) public var trajectoryQueueDepth:Int;
  @:id(15) public var trajectoryActive:Bool;
  @:id(16) public var trajectoryTimeNs:Int64;
  @:id(17) public var trajectoryDurationNs:Int64;
  @:id(18) public var trajectoryTag:Int64;
  @:id(19) public var trajectoryTagTimeNs:Int64;
  @:id(20) public var sessionState:Int;
  @:id(21) public var activePlanId:Int64;
  @:id(22) public var committedUntilNs:Int64;
  @:id(23) public var queueEndTimeNs:Int64;

  @:id(24) public var streamSequences:Array<StreamSequenceMsg> = [];

  public function new() {
    id = "";
    sourceSequence = std.Int64.ofInt(0);
    sourceTimestampNs = std.Int64.ofInt(0);
    receivedTimestampNs = std.Int64.ofInt(0);
    sourceClockId = "";
    receivedClockId = "";
    positions = [];
    velocities = [];
    efforts = [];
    sensors = [];
    mode = 0;
    faultCode = 0;
    safety = 0;
    trajectoryQueueDepth = 0;
    trajectoryActive = false;
    trajectoryTimeNs = std.Int64.ofInt(0);
    trajectoryDurationNs = std.Int64.ofInt(0);
    trajectoryTag = std.Int64.ofInt(0);
    trajectoryTagTimeNs = std.Int64.ofInt(0);
    sessionState = 0;
    activePlanId = std.Int64.ofInt(0);
    committedUntilNs = std.Int64.ofInt(0);
    queueEndTimeNs = std.Int64.ofInt(0);
  }
}
