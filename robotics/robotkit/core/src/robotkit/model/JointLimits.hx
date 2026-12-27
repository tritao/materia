package robotkit.model;

import materia.hardware.JointLimitSpecs.JointLimitsSpec;
import robotkit.model.EngineeringAssumptions.QuantityAssumption;

class JointLimits {
  public var assumptions:Array<QuantityAssumption> = [];
  public var lower:Float;
  public var upper:Float;
  public var velocity:Null<Float>;
  /** The hardware ceiling, when it supplies the effective velocity cap. */
  public var velocityLimiter:String = "";
  public var effort:Null<Float>;
  public var maxAcceleration:Null<Float>;
  /** Explicit SI joint jerk ceiling; unknown remains null, never acceleration times a constant. */
  public private(set) var maxJerk:Null<Float>;
  /** Source of the stated jerk ceiling (measurement, specification or named engineering assumption). */
  public private(set) var jerkSource:String = "";
  /**
   * How far the joint can travel past `lower` and `upper` before it meets its
   * end stop, in joint units, as a machine's limit switch sits beyond its soft
   * limit. Commands stay within the limits; the runtime faults only past this.
   */
  public var overtravel:Float = 0.0;
  /** Permitted dual-drive disagreement in SI joint units; zero means unstated. */
  public var rackingTolerance:Float = 0.0;

  public function new(lower:Float = 0.0, upper:Float = 0.0, ?velocity:Float, ?effort:Float, ?maxAcceleration:Float) {
    this.lower = lower;
    this.upper = upper;
    this.velocity = velocity;
    this.effort = effort;
    this.maxAcceleration = maxAcceleration;
  }

  public function copy():JointLimits {
    var result = new JointLimits(lower, upper, velocity, effort, maxAcceleration) {
      assumptions = [for (value in assumptions) {
        quantity: value.quantity, label: value.label
      }],
      overtravel,
      rackingTolerance,
      velocityLimiter
    };
    if (maxJerk != null) result.setJerk(maxJerk, jerkSource);
    return result;
  }

  /** Require a stated or derived cap when a planner needs a finite limit. Zero remains a valid cap. */
  public function requireVelocity():Float {
    var value = velocity;
    if (value == null) throw "Joint has no velocity limit";
    return value;
  }

  public function requireEffort():Float {
    var value = effort;
    if (value == null) throw "Joint has no effort limit";
    return value;
  }

  public function requireAcceleration():Float {
    var value = maxAcceleration;
    if (value == null) throw "Joint has no acceleration limit";
    return value;
  }

  public function setJerk(value:Float, source:String):Void {
    if (!Math.isFinite(value) || value < 0.0) throw "Joint jerk limit must be finite and non-negative";
    if (source == null || source.trim() == "") throw "Joint jerk limit needs provenance";
    maxJerk = value;
    jerkSource = source;
  }

  public function clearJerk():Void {
    maxJerk = null;
    jerkSource = "";
  }

  public function requireJerk():Float {
    if (maxJerk == null) throw "Joint has no stated jerk limit";
    return maxJerk;
  }

  public function validate():Null<String> {
    if (lower > upper) return "lower limit exceeds upper limit";
    if (velocity != null && (!Math.isFinite(velocity) || velocity < 0.0)) return "velocity limit must be non-negative";
    if (effort != null && (!Math.isFinite(effort) || effort < 0.0)) return "effort limit must be non-negative";
    if (maxAcceleration != null && (!Math.isFinite(maxAcceleration)
      || maxAcceleration < 0.0)) {
      return "maximum acceleration must be finite and non-negative";
    }
    if (!Math.isFinite(rackingTolerance)
      || rackingTolerance < 0.0) {
      return "racking tolerance must be finite and non-negative";
    }
    if (!Math.isFinite(overtravel) || overtravel < 0.0) return "overtravel must be finite and non-negative";
    return null;
  }

  public static function fromSpec(spec:JointLimitsSpec):JointLimits {
    if (!Math.isFinite(spec.lower) || !Math.isFinite(spec.upper)) throw "Joint limits lower/upper must be finite";
    if (spec.velocity != null && !Math.isFinite(spec.velocity)) throw "Joint velocity limit must be finite";
    if (spec.effort != null && !Math.isFinite(spec.effort)) throw "Joint effort limit must be finite";
    if (spec.maxAcceleration != null && (!Math.isFinite(spec.maxAcceleration)
      || spec.maxAcceleration < 0.0)) {
      throw "Joint maxAcceleration must be finite and non-negative";
    }
    var result = new JointLimits(spec.lower, spec.upper, spec.velocity, spec.effort, spec.maxAcceleration);
    if (spec.jerk != null) result.setJerk(spec.jerk.maximum, spec.jerk.source);
    if (spec.assumptions != null) {
      for (item in spec.assumptions) {
        if (item.quantity == null || item.quantity.trim() == "" || item.label == null
          || item.label.trim() == "") {
          throw "Engineering assumptions need a quantity and a label";
        }
        EngineeringAssumptions.add(result.assumptions, item.quantity, item.label);
      }
    }
    if (spec.velocityLimiter != null) result.velocityLimiter = spec.velocityLimiter;
    if (spec.rackingTolerance != null) {
      if (!Math.isFinite(spec.rackingTolerance)
        || spec.rackingTolerance < 0.0) {
        throw "Joint rackingTolerance must be finite and non-negative";
      }
      result.rackingTolerance = spec.rackingTolerance;
    }
    if (spec.overtravel != null) {
      if (!Math.isFinite(spec.overtravel)
        || spec.overtravel < 0.0) {
        throw "Joint overtravel must be finite and non-negative";
      }
      result.overtravel = spec.overtravel;
    }
    return result;
  }

  public function toSpec():JointLimitsSpec return {
    lower: lower,
    upper: upper,
    velocity: velocity,
    effort: effort,
    maxAcceleration: maxAcceleration,
    jerk: maxJerk != null ? {maximum: requireJerk(), source: jerkSource} : null,
    assumptions: assumptions.length > 0 ? assumptions.copy() : null,
    velocityLimiter: velocityLimiter != "" ? velocityLimiter : null,
    rackingTolerance: rackingTolerance > 0.0 ? rackingTolerance : null,
    overtravel: overtravel > 0.0 ? overtravel : null
  };
}
