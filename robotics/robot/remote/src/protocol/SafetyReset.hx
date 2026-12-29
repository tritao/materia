package materia.robot.protocol;

@:wire class SafetyReset {
  @:id(1) public var robotId:Int64;
  @:id(2) public var reason:String;

  public function new(?robotId:Int64 = null, reason:String = "application acknowledged safety stop") {
    this.robotId = robotId ?? std.Int64.ofInt(0);
    this.reason = reason;
  }
}
