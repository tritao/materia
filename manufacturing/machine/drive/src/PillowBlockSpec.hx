package materia.machine.motion;

/** Catalog dimensions for a base-mounted UCP-style pillow block unit, in mm. */
typedef PillowBlockSpec = {
  final designation:String;
  final family:String;
  final bearingDesignation:String;
  final boreDiameter:Float;
  final baseWidth:Float;
  final length:Float;
  final shaftHeight:Float;
  final baseHeight:Float;
  final overallHeight:Float;
  final boltSpacing:Float;
  final mountHoleDiameter:Float;
  final mountScrew:String;
}
