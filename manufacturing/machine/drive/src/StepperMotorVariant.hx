package materia.machine.motion;

/** Dimensions of a specific stepper motor model, separate from its frame mounting pattern. */
typedef StepperMotorVariant = {
  final designation:String;
  final frame:Int;
  final bodyFace:Float;
  final bodyLength:Float;
  final shaftDiameter:Float;
  final shaftLength:Float;
  final pilotHeight:Float;
  final mountScrew:String;
  final tappedMount:Bool;
  /** Axial depth of the mounting flange (or blind tapped hole). */
  final mountHoleDepth:Float;
  /** Manufacturer clearance bore, when specified independently of screw fit. */
  final ?mountHoleDiameter:Float;
  /** Named, dimension-checked construction profile; absent uses the generic envelope. */
  final ?housingProfile:String;
}
