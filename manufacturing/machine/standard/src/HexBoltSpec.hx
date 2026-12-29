package materia.machine.standard;

/** ISO 4017 (fully threaded) coarse-thread hex bolt dimensions in millimetres. Clearance holes
 * follow ISO 273.
 */
typedef HexBoltSpec = {
  final size:String;
  final diameter:Float;
  final pitch:Float;
  final acrossFlats:Float;
  final headHeight:Float;
  final tapDrill:Float;
  final clearanceFine:Float;
  final clearanceMedium:Float;
  final clearanceCoarse:Float;
}
