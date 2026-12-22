package materia.hardware;

import materia.hardware.HardwareAssumption.QuantityAssumption;

/** Stated jerk ceiling in the joint coordinate per second cubed. */
@:wire typedef JointJerkLimitSpec = {
  @:id(1) var maximum:Float;
  @:id(2) var source:String;
}

/** A mechanical end stop expressed as a contact response. */
@:wire typedef JointStopSpec = {
  /** Positive response time constant in seconds. */
  @:id(1) var timeConstantSec:Float;
  /** Positive dimensionless damping ratio. */
  @:id(2) var dampingRatio:Float;
}

/** Canonical @:wire SI joint limits for RobotModel serialization. */
@:wire typedef JointLimitsSpec = {
  @:id(1) var lower:Float;
  @:id(2) var upper:Float;
  @:id(3) @:optional var velocity:Null<Float>;
  @:id(4) @:optional var effort:Null<Float>;
  @:id(5) @:optional var maxAcceleration:Null<Float>;
  @:id(6) @:optional var jerk:Null<JointJerkLimitSpec>;
  @:id(7) @:optional var assumptions:Null<Array<QuantityAssumption>>;
  @:id(8) @:optional var velocityLimiter:Null<String>;
  @:id(9) @:optional var rackingTolerance:Null<Float>;
  @:id(10) @:optional var overtravel:Null<Float>;
}
