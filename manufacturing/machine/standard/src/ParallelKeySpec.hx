package materia.machine.standard;

/** DIN 6885-1 form B parallel key cross-section, in millimetres.
 * `maxShaft` is the upper bound (inclusive) of the shaft diameter range this size fits.
 */
typedef ParallelKeySpec = {
  /** Inclusive lower bound of the DIN 6885 shaft diameter range for this size. */
  final minShaft:Float;
  final maxShaft:Float;
  final width:Float;
  final height:Float;
  /** Depth of the seat cut into the shaft (t1). */
  final shaftDepth:Float;
  /** Depth of the seat cut into the hub or mating part (t2). */
  final hubDepth:Float;
}
