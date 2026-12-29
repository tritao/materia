package materia.machine.motion;

/** Nominal NEMA frame mounting interface in millimetres. Motor bodies and shafts vary by model. */
typedef NemaFrameInterface = {
  final frame:Int;
  final face:Float;
  final boltSpacing:Float;
  final pilotDiameter:Float;
}
