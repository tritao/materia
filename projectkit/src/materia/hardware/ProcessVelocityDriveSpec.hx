package materia.hardware;

/** A CNC speed setpoint in RPM and a signed direction signal drive a continuous joint. */
@:wire typedef ProcessVelocityDriveSpec = {
  @:id(1) var speedChannel:String;
  @:id(2) var directionChannel:String;
  /** Convert the speed channel's units to radians per second. */
  @:id(3) var radiansPerSpeedUnit:Float;
}
