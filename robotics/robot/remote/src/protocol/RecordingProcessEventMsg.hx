package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingProcessEventMsg {
  @:id(1) public var planId:Int64;
  @:id(2) public var channel:String;
  @:id(3) public var value:RecordingProcessValueMsg;
  @:id(4) public var scheduledTimeNs:Int64;
  @:id(5) public var appliedOwnerTimeNs:Int64;
  @:id(6) public var cause:Int;
  @:id(7) public var robotId:String;

  public function new() {
    planId = std.Int64.ofInt(0);
    channel = "";
    value = RecordingProcessValueMsg();
    scheduledTimeNs = std.Int64.ofInt(0);
    appliedOwnerTimeNs = std.Int64.ofInt(0);
    cause = 0;
    robotId = "";
  }
}
