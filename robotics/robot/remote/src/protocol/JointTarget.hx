package materia.robot.protocol;

@:wire class JointTarget {
  @:id(1) public var robotId:Int64;
  @:id(2) public var joint:Int;
  @:id(3) public var mode:Int;
  @:id(4) public var target:Float;
  @:id(5) public var sequence:Int64;
  /** Reserved: must be zero until a shared deadline clock is negotiated. */
  @:id(6) public var expiryNs:Int64;

  public function new(?robotId:Int64 = null,
      joint:Int = 0,
      mode:Int = 1,
      target:Float = 0.0,
      ?sequence:Int64 = null,
      ?expiryNs:Int64 = null) {
    this.robotId = robotId ?? std.Int64.ofInt(0);
    this.joint = joint;
    this.mode = mode;
    this.target = target;
    this.sequence = sequence ?? std.Int64.ofInt(0);
    this.expiryNs = expiryNs ?? std.Int64.ofInt(0);
  }
}
