package robotkit.protocol;

@:wire class RobotStateMsg {
  @:id(1) public var robotId:Int64;
  @:id(2) public var sequence:Int64;
  @:id(3) public var sourceTimestampNs:Int64;
  @:id(4) public var q:Array<Float>;
  @:id(5) public var dq:Array<Float>;
  @:id(6) public var effort:Array<Float>;
  @:id(7) public var mode:Int;
  @:id(8) public var fault:Int;
  @:id(9) public var receivedTimestampNs:Int64;
  @:id(10) public var safety:Int;
  @:id(11) public var trajectoryQueueDepth:Int;
  @:id(12) public var trajectoryActive:Bool;
  @:id(13) public var trajectoryTimeNs:Int64;
  @:id(14) public var trajectoryDurationNs:Int64;
  @:id(15) public var trajectoryTag:Int64;
  @:id(16) public var trajectoryTagTimeNs:Int64;
  @:id(17) public var sessionState:Int;
  @:id(18) public var activePlanId:Int64;
  @:id(19) public var committedUntilNs:Int64;
  @:id(20) public var queueEndTimeNs:Int64;

  @:id(21) public var streamSequences:Array<StreamSequenceMsg>;

  public function new(?robotId:Int64 = null,
      ?sequence:Int64 = null,
      ?sourceTimestampNs:Int64 = null,
      ?q:Array<Float> = null,
      ?dq:Array<Float> = null,
      ?effort:Array<Float> = null,
      ?mode:Int = 0,
      ?fault:Int = 0,
      ?receivedTimestampNs:Int64 = null,
      ?safety:Int = 0,
      ?trajectoryQueueDepth:Int = 0,
      ?trajectoryActive:Bool = false,
      ?trajectoryTimeNs:Int64,
      ?trajectoryDurationNs:Int64,
      ?trajectoryTag:Int64,
      ?trajectoryTagTimeNs:Int64,
      ?sessionState:Int = 0,
      ?activePlanId:Int64,
      ?committedUntilNs:Int64,
      ?queueEndTimeNs:Int64,
      ?streamSequences:Array<StreamSequenceMsg>) {
    this.streamSequences = streamSequences == null ? [] : streamSequences.copy();
    this.robotId = robotId == null ? std.Int64.ofInt(0) : robotId;
    this.sequence = sequence == null ? std.Int64.ofInt(0) : sequence;
    this.sourceTimestampNs = sourceTimestampNs == null ? std.Int64.ofInt(0) : sourceTimestampNs;
    this.q = q == null ? [] : q;
    this.dq = dq == null ? [] : dq;
    this.effort = effort == null ? [] : effort;
    this.mode = mode;
    this.fault = fault;
    this.receivedTimestampNs = receivedTimestampNs == null ? this.sourceTimestampNs : receivedTimestampNs;
    this.safety = safety;
    this.trajectoryQueueDepth = trajectoryQueueDepth;
    this.trajectoryActive = trajectoryActive;
    this.trajectoryTimeNs = trajectoryTimeNs == null ? std.Int64.ofInt(0) : trajectoryTimeNs;
    this.trajectoryDurationNs = trajectoryDurationNs == null ? std.Int64.ofInt(0) : trajectoryDurationNs;
    this.trajectoryTag = trajectoryTag == null ? std.Int64.ofInt(0) : trajectoryTag;
    this.trajectoryTagTimeNs = trajectoryTagTimeNs == null ? std.Int64.ofInt(0) : trajectoryTagTimeNs;
    this.sessionState = sessionState;
    this.activePlanId = activePlanId == null ? std.Int64.ofInt(0) : activePlanId;
    this.committedUntilNs = committedUntilNs == null ? std.Int64.ofInt(0) : committedUntilNs;
    this.queueEndTimeNs = queueEndTimeNs == null ? std.Int64.ofInt(0) : queueEndTimeNs;
  }

}
