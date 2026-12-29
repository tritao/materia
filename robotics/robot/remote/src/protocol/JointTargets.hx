package materia.robot.protocol;

import std.Int64;
/** One atomic, sequenced command containing one or more joint targets. */
@:wire class JointTargets {
  @:id(1) public var robotId:Int64;
  @:id(2) public var targets:Array<JointTargetValue>;
  @:id(3) public var sequence:Int64;
  /** Reserved until a shared deadline clock is negotiated; must be zero. */
  @:id(4) public var expiryNs:Int64;

  public function new(?robotId:Int64 = null,
      ?targets:Array<JointTargetValue> = null,
      ?sequence:Int64 = null,
      ?expiryNs:Int64 = null) {
    this.robotId = robotId ?? Int64.ofInt(0);
    this.targets = targets ?? [];
    this.sequence = sequence ?? Int64.ofInt(0);
    this.expiryNs = expiryNs ?? Int64.ofInt(0);
  }
}
