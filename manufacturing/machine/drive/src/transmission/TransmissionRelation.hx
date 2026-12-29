package materia.machine.motion.transmission;

import materia.material.ValueBasis;

/** Resolved motion and engineering allowances, in the coupling's units. */
class TransmissionRelation {
  public var calibration:Null<materia.assembly.BeltCalibration> = null;
  public var stiffness:Null<Float>;
  public var stiffnessLaw:Null<Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>> = null;
  /** How damped the coupling's response is, as a ratio of critical damping (of a coupling with a stiffness); the part states it. */
  public var dampingRatio:Null<Float>;
  public var backlash:Null<Float>;
  public var drag:Null<Float>;
  public var followerSpeedCap:Null<Float>;
  final bases:Map<String, ValueBasis> = [];
  final labels:Map<String, String> = [];
  /** Assumptions are a projection of the field bases, so a stated override removes its label. */
  public var assumed:Array<String> {
    get {
      final result:Array<String> = [];
      for (label in labels) {
        if (label != null && !result.contains(label)) result.push(label);
      }
      std.Comparison.sort(result);
      return result;
    }
  }

  public function setBasis(field:String, basis:ValueBasis, ?label:String):Void {
    if (!switch field {
      case "ratio", "efficiency", "stiffness", "dampingRatio", "backlash", "drag", "followerSpeedCap":
        true;
      default:
        false;
    }) {
      throw 'Unknown relation field "$field"';
    }
    bases.set(field, basis);
    if (basis == Assumed) labels.set(field, label ?? field);
    else labels.remove(field);
  }

  public function basis(field:String):ValueBasis {
    final value = bases.get(field);
    return value ?? Derived;
  }

  /** Assumption labels stay attached to the field that uses them. */
  public function assumptions():Array<materia.assembly.AssemblyDefinition.QuantityAssumption> {
    final result:Array<materia.assembly.AssemblyDefinition.QuantityAssumption> = [];
    for (field => value in labels) {
      final label = value;
      if (label != null) result.push({quantity: field == "followerSpeedCap" ? "speed limit" : field, label: label});
    }
    result.sort((a, b) -> std.Comparison.compare(a.quantity + "/" + a.label, b.quantity + "/" + b.label));
    return result;
  }

  public function new(public var ratio:Float,
      public var efficiency:Float,
      ?stiffness:Float,
      ?backlash:Float,
      ?drag:Float,
      ?followerSpeedCap:Float) {
    this.stiffness = stiffness;
    this.backlash = backlash;
    this.drag = drag;
    this.followerSpeedCap = followerSpeedCap;
  }
}
