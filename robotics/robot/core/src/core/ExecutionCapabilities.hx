package materia.robot.core;

import materia.trajectory.validation.ValidationGuarantee;
/** Capacity limits for buffered trajectory plan execution. */
typedef ExecutionPlanLimits = {
  maximumPolynomialDegree:Int,
  maximumJoints:Int,
  maximumSegments:Int
}

/** Optional buffered execution features supported by an endpoint. */
typedef ExecutionFeatures = {
  timedEvents:Bool,
  replacementBoundaries:Bool,
  holdResume:Bool
}

/** Limits and contracts of buffered execution; zero limits mean no plan support. */
class ExecutionCapabilities {
  public final maximumPolynomialDegree:Int;
  public final maximumJoints:Int;
  public final maximumSegments:Int;
  public final timedEvents:Bool;
  public final replacementBoundaries:Bool;
  public final holdResume:Bool;
  /** Validation of declared position, velocity and acceleration limits.
      Jerk remains a separate plan claim, represented by jerkUnchecked. */
  public final polynomialLimits:ValidationGuarantee;

  public function new(public final plans:Bool,
      limits:ExecutionPlanLimits,
      features:ExecutionFeatures,
      polynomialLimits:ValidationGuarantee) {
    final maximumPolynomialDegree = limits.maximumPolynomialDegree;
    final maximumJoints = limits.maximumJoints;
    final maximumSegments = limits.maximumSegments;
    final timedEvents = features.timedEvents;
    final replacementBoundaries = features.replacementBoundaries;
    final holdResume = features.holdResume;
    if (maximumPolynomialDegree < 0 || maximumJoints < 0 || maximumSegments < 0 || (plans && (maximumJoints == 0
      || maximumSegments == 0)) || (!plans && (maximumPolynomialDegree != 0 || maximumJoints != 0 || maximumSegments
      != 0 || timedEvents || replacementBoundaries || holdResume))) {
      throw "Invalid execution capabilities";
    }
    this.maximumPolynomialDegree = maximumPolynomialDegree;
    this.maximumJoints = maximumJoints;
    this.maximumSegments = maximumSegments;
    this.timedEvents = timedEvents;
    this.replacementBoundaries = replacementBoundaries;
    this.holdResume = holdResume;
    this.polynomialLimits = polynomialLimits;
  }

  public static function unavailable():ExecutionCapabilities return ExecutionCapabilities(false,
    {maximumPolynomialDegree: 0, maximumJoints: 0, maximumSegments: 0},
    {timedEvents: false, replacementBoundaries: false, holdResume: false},
    Unchecked);
}
