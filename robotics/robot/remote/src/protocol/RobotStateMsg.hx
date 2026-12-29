package materia.robot.protocol;

/** Optional field initializer for a RobotStateMsg wire message. */
typedef RobotStateMsgInit = {
  ?robotId:Int64,
  ?sequence:Int64,
  ?sourceTimestampNs:Int64,
  ?q:Array<Float>,
  ?dq:Array<Float>,
  ?effort:Array<Float>,
  ?mode:Int,
  ?fault:Int,
  ?receivedTimestampNs:Int64,
  ?safety:Int,
  ?trajectoryQueueDepth:Int,
  ?trajectoryActive:Bool,
  ?trajectoryTimeNs:Int64,
  ?trajectoryDurationNs:Int64,
  ?trajectoryTag:Int64,
  ?trajectoryTagTimeNs:Int64,
  ?sessionState:Int,
  ?activePlanId:Int64,
  ?committedUntilNs:Int64,
  ?queueEndTimeNs:Int64,
  ?streamSequences:Array<StreamSequenceMsg>
}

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

  public function new(?init:RobotStateMsgInit) {
    this.streamSequences = init?.streamSequences?.copy() ?? [];
    this.robotId = init?.robotId ?? std.Int64.ofInt(0);
    this.sequence = init?.sequence ?? std.Int64.ofInt(0);
    this.sourceTimestampNs = init?.sourceTimestampNs ?? std.Int64.ofInt(0);
    this.q = init?.q ?? [];
    this.dq = init?.dq ?? [];
    this.effort = init?.effort ?? [];
    this.mode = init?.mode ?? 0;
    this.fault = init?.fault ?? 0;
    this.receivedTimestampNs = init?.receivedTimestampNs ?? this.sourceTimestampNs;
    this.safety = init?.safety ?? 0;
    this.trajectoryQueueDepth = init?.trajectoryQueueDepth ?? 0;
    this.trajectoryActive = init?.trajectoryActive ?? false;
    this.trajectoryTimeNs = init?.trajectoryTimeNs ?? std.Int64.ofInt(0);
    this.trajectoryDurationNs = init?.trajectoryDurationNs ?? std.Int64.ofInt(0);
    this.trajectoryTag = init?.trajectoryTag ?? std.Int64.ofInt(0);
    this.trajectoryTagTimeNs = init?.trajectoryTagTimeNs ?? std.Int64.ofInt(0);
    this.sessionState = init?.sessionState ?? 0;
    this.activePlanId = init?.activePlanId ?? std.Int64.ofInt(0);
    this.committedUntilNs = init?.committedUntilNs ?? std.Int64.ofInt(0);
    this.queueEndTimeNs = init?.queueEndTimeNs ?? std.Int64.ofInt(0);
  }

}
