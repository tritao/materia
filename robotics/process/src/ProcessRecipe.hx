package materia.process;

import materia.motion.path.OrientationPolicy;

/** Process limits, deposition rate, and optional engagement/recovery settings for `ProcessRecipe`. */
typedef ProcessRecipeSpec = {
  minSpeed:Float,
  maxSpeed:Float,
  nominalSpeed:Float,
  standoff:Float,
  orientationPolicy:OrientationPolicy,
  passSpacing:Float,
  quantityPerDistance:Float,
  triggerLeadSeconds:Float,
  recoveryBackoff:Float,
  feedChangePolicy:FeedChangePolicy,
  ?engagement:ProcessEngagement,
  ?approachSpeed:Float,
  ?prepareTimeout:Float
}

/** Process limits and the analog output rate required per path speed. */
class ProcessRecipe {
  public final minSpeed:Float;
  public final maxSpeed:Float;
  public final nominalSpeed:Float;
  public final standoff:Float;
  public final orientationPolicy:OrientationPolicy;
  public final passSpacing:Float;
  public final quantityPerDistance:Float;
  public final triggerLeadSeconds:Float;
  public final recoveryBackoff:Float;
  public final feedChangePolicy:FeedChangePolicy;
  /** What engages the process before its path and disengages it after, or null for none. */
  public final engagement:Null<ProcessEngagement>;
  /** Feed of the move that brings the tool to the start of the path, or null for the process feed. */
  public final approachSpeed:Null<Float>;
  /** How long the device may take to become ready, in seconds, or null to wait for ever. */
  public final prepareTimeout:Null<Float>;

  public function new(spec:ProcessRecipeSpec) {
    final minSpeed = spec.minSpeed;
    final maxSpeed = spec.maxSpeed;
    final nominalSpeed = spec.nominalSpeed;
    final standoff = spec.standoff;
    final orientationPolicy = spec.orientationPolicy;
    final passSpacing = spec.passSpacing;
    final quantityPerDistance = spec.quantityPerDistance;
    final triggerLeadSeconds = spec.triggerLeadSeconds;
    final recoveryBackoff = spec.recoveryBackoff;
    final feedChangePolicy = spec.feedChangePolicy;
    final engagement = spec.engagement;
    final approachSpeed = spec.approachSpeed;
    final prepareTimeout = spec.prepareTimeout;
    if (!Math.isFinite(minSpeed) || minSpeed <= 0.0 || !Math.isFinite(maxSpeed) || maxSpeed < minSpeed
      || !Math.isFinite(nominalSpeed) || nominalSpeed < minSpeed || nominalSpeed > maxSpeed || !Math.isFinite(standoff)
      || standoff < 0.0 || orientationPolicy == null || !Math.isFinite(passSpacing) || passSpacing <= 0.0
      || !Math.isFinite(quantityPerDistance) || quantityPerDistance <= 0.0 || !Math.isFinite(triggerLeadSeconds)
      || triggerLeadSeconds < 0.0 || !Math.isFinite(recoveryBackoff) || recoveryBackoff < 0.0 || feedChangePolicy
      == null) {
      throw "Process recipe needs finite positive speed, spacing, quantity and valid policy";
    }
    if (approachSpeed != null && !(approachSpeed > 0.0
      && Math.isFinite(approachSpeed))) {
      throw "Process recipe approach speed must be finite and positive";
    }
    if (prepareTimeout != null && !(prepareTimeout > 0.0
      && Math.isFinite(prepareTimeout))) {
      throw "Process recipe prepare timeout must be finite and positive";
    }
    this.minSpeed = minSpeed;
    this.maxSpeed = maxSpeed;
    this.nominalSpeed = nominalSpeed;
    this.standoff = standoff;
    this.orientationPolicy = orientationPolicy;
    this.passSpacing = passSpacing;
    this.quantityPerDistance = quantityPerDistance;
    this.triggerLeadSeconds = triggerLeadSeconds;
    this.recoveryBackoff = recoveryBackoff;
    this.feedChangePolicy = feedChangePolicy;
    this.prepareTimeout = prepareTimeout;
    this.engagement = engagement;
    this.approachSpeed = approachSpeed;
  }

  public function rateForSpeed(speed:Float):Float {
    if (!Math.isFinite(speed)
      || speed < minSpeed || speed > maxSpeed) {
      throw 'Process speed $speed lies outside [$minSpeed, $maxSpeed]';
    }
    return quantityPerDistance * speed;
  }
}
