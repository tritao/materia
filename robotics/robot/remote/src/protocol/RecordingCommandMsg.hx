package materia.robot.protocol;

/** Typed MessagePack payload for the recording channel. */
@:wire class RecordingCommandMsg {
  @:id(1) public var kind:Int;
  @:id(2) public var robotId:String;
  @:id(3) public var targets:Array<RecordingJointTargetMsg>;
  @:id(4) public var expiryNs:Int64;
  @:id(7) public var plan:Null<RecordingPlanMsg>;

  @:id(8) public var feedScale:Float;

  public function new() {
    kind = 0;
    robotId = "";
    targets = [];
    expiryNs = std.Int64.ofInt(0);
    feedScale = 0.0;
  }
}
