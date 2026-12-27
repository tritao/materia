package trajectorykit.validation;

/** Sourced allocation in one joint coordinate, never an inferred drive rating.
 * The coefficient quantum is a floor; full decoded endpoint/clock arithmetic
 * must still pass the ordinary continuous certificate against accelerationStep.
 */
class ClockStepCoordinate {
  public final id:String;
  public final unit:String;
  public final accelerationStep:Float;
  public final coefficientAccelerationResolution:Float;
  public final source:String;

  public function new(id:String,
      unit:String,
      accelerationStep:Float,
      coefficientAccelerationResolution:Float,
      source:String) {
    for (value in [id, unit, source]) {
      if (value == null
        || value.trim() == "") {
        throw "Clock-step coordinate needs identity, units and provenance";
      }
    }
    if (!Math.isFinite(accelerationStep)
      || accelerationStep <= 0 || !Math.isFinite(coefficientAccelerationResolution) || coefficientAccelerationResolution
      < 0) {
      throw "Clock-step coordinate needs a positive allocation and nonnegative coefficient resolution";
    }
    if (coefficientAccelerationResolution
      > accelerationStep) {
      throw 'Executed coefficient resolution exceeds the physical clock-step allocation for $id';
    }
    this.id = id;
    this.unit = unit;
    this.accelerationStep = accelerationStep;
    this.coefficientAccelerationResolution = coefficientAccelerationResolution;
    this.source = source;
  }
}
