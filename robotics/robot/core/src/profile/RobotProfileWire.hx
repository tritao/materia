package materia.robot.profile;

/** `@:wire` drive configuration payload for `RobotProfileCodec`. */
@:wire enum RobotDriveWire {
  @:id(1) Differential(leftWheelJoint:String, rightWheelJoint:String, wheelRadius:Float, trackWidth:Float);
  @:id(2) Ackermann(steeringJoint:String, driveWheelJoint:String, wheelBase:Float, wheelRadius:Float,
    maxSteeringAngle:Float);
  @:id(3) Holonomic(wheelJointIds:Array<String>, wheelRadius:Float, baseRadius:Float);
}

/** `@:wire` mobile-base payload for `RobotProfileCodec`. */
@:wire typedef RobotMobileWire = {
  @:id(1) var drive:RobotDriveWire;
  @:id(2) var maxLinearSpeed:Float;
  @:id(3) var maxAngularSpeed:Float;
  @:id(4) var maxLinearAcceleration:Float;
  @:id(5) var maxAngularAcceleration:Float;
  @:id(6) @:optional var footprintLength:Float;
  @:id(7) @:optional var footprintWidth:Float;
}

/** `@:wire` fork-axis payload for `RobotProfileCodec`. */
@:wire typedef RobotForkWire = {
  @:id(1) var liftJoint:String;
  @:id(2) @:optional var tiltJoint:String;
  @:id(3) @:optional var spreadJoint:String;
  @:id(4) var maxMassKg:Float;
  @:id(5) var maxLoadMomentKgMeters:Float;
  @:id(6) var maxLiftHeightMeters:Float;
}

/** `@:wire` root payload for `RobotProfileCodec` (`JsonWire` + `MessagePack`). */
@:wire typedef RobotProfileWire = {
  @:id(1) var schemaVersion:Int;
  @:id(2) @:optional var mobileBase:RobotMobileWire;
  @:id(3) @:optional var forkMechanism:RobotForkWire;
}
