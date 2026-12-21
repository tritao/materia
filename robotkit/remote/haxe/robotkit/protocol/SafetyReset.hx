package robotkit.protocol;

@:wire class SafetyReset {
  @:id(1) public var robotId:Int64;
  @:id(2) public var reason:String;

  public function new(?robotId:Int64 = null, ?reason:String = "application acknowledged safety stop") {
    this.robotId = robotId == null ? std.Int64.ofInt(0) : robotId;
    this.reason = reason;
  }
}
