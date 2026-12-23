package robotkit.protocol;

/** Renews one controller's lease without relying on synchronized clocks. */
@:wire class ControlHeartbeat {
  @:id(1) public var robotId:Int64;
  @:id(2) public var leaseId:Int64;

  public function new(?robotId:Int64 = null, ?leaseId:Int64 = null) {
    this.robotId = robotId == null ? std.Int64.ofInt(0) : robotId;
    this.leaseId = leaseId == null ? std.Int64.ofInt(0) : leaseId;
  }
}
