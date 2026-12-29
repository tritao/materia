package materia.machine.motion;

/**
 * Electrical and mechanical ratings of a stepper motor model, by designation, in SI units:
 * holding torque in N m, rated phase current in A, phase inductance in H, rotor inertia in
 * kg m², full-step angle in degrees.
 */
typedef StepperMotorRating = {
  final designation:String;
  final holdingTorque:Float;
  final ratedCurrent:Float;
  final phaseInductance:Float;
  final rotorInertia:Float;
  final stepAngle:Float;
}
