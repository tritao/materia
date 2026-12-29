package materia.machine.standard;

/** ISO 4162 small-series, non-serrated flange bolt. Dimensions are mm.
 * Bearing diameters delimit the guaranteed flat annulus (Type F); they are
 * distinct from the maximum flange envelope used for collision/occupancy. */
typedef HexFlangeBoltSpec = {
  final size:String;
  final diameter:Float;
  final pitch:Float;
  final acrossFlats:Float;
  final headHeight:Float;
  final flangeDiameter:Float;
  final flangeThickness:Float;
  final bearingInnerDiameter:Float;
  final bearingOuterDiameter:Float;
  final threadLength:Float;
}
