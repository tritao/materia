package materia.robot.protocol;

/** Renews one controller's lease without relying on synchronized clocks. */
@:wire class ControlHeartbeat {
  @:id(1) public var robotId:Int64;
  @:id(2) public var leaseId:Int64;

  public function new(?robotId:Int64 = null, ?leaseId:Int64 = null) {
    this.robotId = robotId ?? std.Int64.ofInt(0);
    this.leaseId = leaseId ?? std.Int64.ofInt(0);
  }
}
