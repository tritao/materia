package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingPlanMsg {
  @:id(1) public var planId:Int64;
  @:id(2) public var modelRevision:Int64;
  @:id(3) public var calibrationRevision:Int64;
  @:id(4) public var requiredCapabilities:Int;
  @:id(5) public var startPosition:Array<Float>;
  @:id(6) public var startVelocity:Array<Float>;
  @:id(7) public var startAcceleration:Array<Float>;
  @:id(8) public var positionTolerances:Array<Float>;
  @:id(9) public var velocityTolerances:Array<Float>;
  @:id(10) public var accelerationTolerances:Array<Float>;
  @:id(11) public var endsAtRest:Bool;
  @:id(12) public var jerkUnchecked:Bool;
  @:id(13) public var segments:Array<RecordingSegmentMsg>;
  @:id(14) public var events:Array<RecordingTimedEventMsg>;
  @:id(15) public var replaceAfterPlanId:Int64;
  @:id(16) public var replaceAfterTimeNs:Int64;

  @:id(18) public var pathClock:Null<PathClockPolicyMsg>;

  @:optional @:id(17) public var controlAcceleration:Null<Array<Float>>;

  public function new() {
    planId = std.Int64.ofInt(0);
    modelRevision = std.Int64.ofInt(0);
    calibrationRevision = std.Int64.ofInt(0);
    requiredCapabilities = 0;
    startPosition = [];
    startVelocity = [];
    startAcceleration = [];
    positionTolerances = [];
    velocityTolerances = [];
    accelerationTolerances = [];
    endsAtRest = false;
    jerkUnchecked = false;
    segments = [];
    events = [];
    replaceAfterPlanId = std.Int64.ofInt(0);
    replaceAfterTimeNs = std.Int64.ofInt(0);
  }
}
