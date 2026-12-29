package materia.machine.motion;

/** Leadshine ELM1/ELM2 drawing dimensions, mm; catalog currents in Arms, speeds in rpm. */
typedef LeadshineServoSpec = {
  final designation:String;
  final series:String;
  final brake:Bool;
  final watts:Int;
  final voltage:Float;
  final ratedRpm:Float;
  final maxRpm:Float;
  final face:Float;
  final bodyLength:Float;
  final shaftDiameter:Float;
  final shaftLength:Float;
  final boltCircle:Float;
  final holeDiameter:Float;
  final flangeThickness:Float;
  final pilotDiameter:Float;
  final pilotHeight:Float;
  /** Maximum radial connector extent LH, measured from the shaft axis. */
  final connectorHeight:Float;
  final keyLength:Float;
  final keyWidth:Float;
  final keyHeight:Float;
  /** KH: distance across the shaft from the keyway floor to the opposite surface. */
  final keyFloor:Float;
  final ratedTorque:Float;
  final peakTorque:Float;
  final ratedCurrent:Float;
  final peakCurrent:Float;
  final rotorInertia:Float;
  final mass:Float;
}
