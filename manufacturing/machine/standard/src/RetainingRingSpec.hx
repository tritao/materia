package materia.machine.standard;

/** DIN 471 external (shaft) retaining ring dimensions in millimetres.
 * `grooveDiameter` is the mating `SteppedShaft` groove diameter.
 */
typedef RetainingRingSpec = {
  final shaftDiameter:Float;
  final grooveDiameter:Float;
  final outerDiameter:Float;
  /** Nominal axial groove width m, distinct from ring thickness s. */
  final grooveWidth:Float;
  final thickness:Float;
}
