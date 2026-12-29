package materia.machine.standard;

/** Set-screw shaft collar dimensions in millimetres. `setScrew` is the clamping screw size;
 * its hole is not modelled, matching the project's semantic (not geometric) thread convention.
 */
typedef ShaftCollarSpec = {
  final boreDiameter:Float;
  final outerDiameter:Float;
  final width:Float;
  final setScrew:String;
}
