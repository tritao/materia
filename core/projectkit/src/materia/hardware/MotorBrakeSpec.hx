package materia.hardware;

/**
 * Spring-applied brake on a motor joint. Effort and delays describe the physical device;
 * release timeout and feedback age describe the controller's admission policy.
 */
@:wire typedef MotorBrakeSpec = {
  @:id(1) var id:String;
  @:id(2) var releaseChannel:String;
  @:id(3) var releasedSensor:String;
  @:id(4) var holdingEffort:Float;
  @:id(5) var releaseDelay:Float;
  @:id(6) var applicationDelay:Float;
  @:id(7) var releaseTimeoutMs:Int;
  @:id(8) var feedbackMaxAgeMs:Int;
}

/** A motor brake bound to its target joint in a RobotModel. */
@:wire typedef JointBrakeSpec = {
  @:id(1) var joint:String;
  @:id(2) var brake:MotorBrakeSpec;
}
