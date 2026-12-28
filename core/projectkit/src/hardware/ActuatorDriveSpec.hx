package materia.hardware;

import materia.hardware.CylinderDriveSpec;

/** Stepper drive parameters and flattened alternating (speed, torque) pull-out curve. */
@:wire typedef StepperDriveSpec = {
  @:id(1) var fullStepsPerRevolution:Float;
  @:id(2) var rotorInertia:Float;
  @:id(3) var holdingTorque:Float;
  @:id(4) var curve:Array<Float>;
}

/** Servo drive parameters and flattened alternating (speed, torque) envelope curve. */
@:wire typedef ServoDriveSpec = {
  @:id(1) var ratedTorque:Float;
  @:id(2) var peakTorque:Float;
  @:id(3) var ratedSpeed:Float;
  @:id(4) var maxSpeed:Float;
  @:id(5) var rotorInertia:Float;
  @:id(6) var encoderCounts:Float;
  @:id(7) var curve:Array<Float>;
}

/**
 * Canonical @:wire actuator drive union for RobotModel serialization.
 * `retractedPosition` is set for hydraulic cylinders (joint coordinate at retraction, in metres).
 */
@:wire enum ActuatorDriveSpec {
  @:id(1) Stepper(spec:StepperDriveSpec);
  @:id(2) Servo(spec:ServoDriveSpec);
  @:id(3) Cylinder(spec:CylinderDriveSpec, retractedPosition:Null<Float>);
}
