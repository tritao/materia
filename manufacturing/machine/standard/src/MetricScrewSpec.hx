package materia.machine.standard;

/** Metric coarse-thread screw dimensions in millimetres.
 * Head dimensions follow ISO 4762, clearance holes ISO 273, counterbores DIN 974-1.
 */
typedef MetricScrewSpec = {
  final size:String;
  final diameter:Float;
  final pitch:Float;
  final headDiameter:Float;
  final headHeight:Float;
  final socketSize:Float;
  final socketDepth:Float;
  /** Reference thread length b; shorter screws are fully threaded. */
  final threadLength:Float;
  final tapDrill:Float;
  final clearanceFine:Float;
  final clearanceMedium:Float;
  final clearanceCoarse:Float;
  final counterboreDiameter:Float;
  final counterboreDepth:Float;
}
