package materia.machine.motion.transmission;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyElasticNetwork;
import materia.assembly.AssemblyDefinition.AssemblyElasticSpan;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.machine.component.MachineComponent;
import materia.machine.motion.transmission.BeltStretch.BeltPath;

enum BeltCouplingRole {
  Reduction(driver:String, driven:String);
  Idler(pulley:String);
  Carriage;
}

typedef BeltCouplingEntry = {
  var coupling:String;
  var role:BeltCouplingRole;
  var stiffness:Null<Float>;
  var backlash:Null<Float>;
}

/** Compile one shaft belt's physical spans, regardless of how many motion records refer to it. */
class BeltElasticity {
  public static function build(belt:TimingBelt,
      path:BeltPath,
      records:Array<BeltCouplingEntry>,
      mechanical:AssemblyDefinition,
      member:(String) -> MachineComponent,
      actuators:Array<materia.assembly.AssemblyDefinition.AssemblyActuator>,
      ?context:BeltPoseContext):AssemblyElasticNetwork {
    if (context == null) context = BeltPoseContext(mechanical);
    context.reset();
    final definition = context.definition;
    final samples:Array<{joint:String, positions:Array<Float>, zero:Float}> = [];
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && joint.type != AssemblyJointType.Fixed) {
        final positions = [joint.defaultValue + 0.001, joint.defaultValue - 0.001];
        for (source in mechanical.joints) {
          if (source.id == joint.id) {
            if (source.limits.lower != null) positions.push(source.limits.lower);
            if (source.limits.upper != null) positions.push(source.limits.upper);
          }
        }
        samples.push({joint: joint.id, positions: positions, zero: joint.defaultValue});
      }
    }
    final state = context.state;
    final posed = BeltStretch.posedBelt(belt, path, state);
    if (Math.abs(posed.length - belt.length)
      > 1e-4) {
      throw TransmissionDesignError("Belt length does not match its wrap attachments");
    }
    final free:Array<String> = [];
    final owners:Array<String> = [];
    var stated:Null<Float> = null;
    var statedCoupling:Null<String> = null;
    for (record in records) {
      switch record.role {
        case Reduction(_, _):
          owners.push(record.coupling);
          if (record.stiffness != null) {
            if (stated
              != null) {
              throw TransmissionDesignError("State one stiffness for a two-terminal belt, not one per output");
            }
            stated = record.stiffness;
            statedCoupling = record.coupling;
          }
        case Idler(pulley):
          free.push(pulley);
          owners.push(record.coupling);
        case Carriage:
          throw TransmissionDesignError("A shaft reduction belt cannot also own a carriage coupling; use a separate carriage belt");
      }
    }
    final indexes:Array<Int> = [];
    final joints:Array<String> = [];
    final radii:Array<Float> = [];
    for (index in 0...path.wraps.length) {
      final reference = path.wraps[index];
      if (free.contains(reference.instanceId)) continue;
      final joint = rotaryJoint(definition, reference.instanceId);
      if (joint == null) continue; // A stationary-centre, freely turning unactuated wrap.
      final part = member(reference.instanceId);
      final pulley = part as? TimingPulley
        ?? throw TransmissionDesignError("A loaded belt wrap needs a timing pulley");
      if (!(pulley.beltProfile == belt.beltProfile) || Math.abs(pulley.pitchDiameter / 2 - belt.wraps()[index].radius)
        > 1e-5) {
        throw TransmissionDesignError("Loaded pulley tooth count or profile does not match its belt wrap");
      }
      final sign = BeltStretch.axisSign(definition, state, path.belt, joint, reference.instanceId);
      indexes.push(index);
      joints.push(joint);
      radii.push(sign * belt.wraps()[index].radius * belt.wraps()[index].side);
    }
    if (indexes.length
      < 2) {
      throw TransmissionDesignError("A shaft belt needs at least two loaded rotary attachments");
    }
    if (stated != null && indexes.length
      != 2) {
      throw TransmissionDesignError("Pairwise stiffness overrides cannot replace a shared multi-output belt; clear the override");
    }
    final ea = belt.cordRigidityPerWidth() * belt.width;
    var spans:Array<AssemblyElasticSpan> = [];
    for (at in 0...indexes.length) {
      final next = (at + 1) % indexes.length;
      final length = posed.freePaths(indexes[at], indexes[next])[0];
      spans.push({
        stiffness: BeltStretch.spanStiffness(ea, length),
        terms: [{joint: joints[at], coefficient: radii[at]}, {joint: joints[next], coefficient: -radii[next]}]
      });
    }
    // This shaft-loop model requires fixed free-path lengths; do not silently omit a
    // moving tensioner's or an eccentric shaft's displacement from the span energies.
    for (sample in samples) {
      for (position in sample.positions) {
        state.setJoint(sample.joint, position);
        final moved = BeltStretch.posedBelt(belt, path, state);
        for (at in 0...indexes.length) {
          final next = (at + 1) % indexes.length;
          if (Math.abs(moved.freePaths(indexes[at], indexes[next])[0] - posed.freePaths(indexes[at], indexes[next])[0])
            > 1e-5) {
            throw TransmissionDesignError("Shaft belt has moving free-path geometry; fix its centres or model the tensioner before solving its elasticity");
          }
        }
      }
      state.setJoint(sample.joint, sample.zero);
    }

    if (stated != null) {
      var source:Null<String> = null;
      final couplings = mechanical.couplings;
      if (couplings != null) {
        for (coupling in couplings) {
          if (coupling.id == statedCoupling) source = coupling.source;
        }
      }
      final at = source == null ? -1 : joints.indexOf(source);
      if (at < 0) throw TransmissionDesignError("Stated belt stiffness needs its rotary leader");
      final paths = posed.freePaths(indexes[0], indexes[1]);
      final derived = BeltStretch.energy(ea, paths, radii[at], radii[at]) / 1000;
      spans = [for (span in spans) {stiffness: span.stiffness * stated / derived, terms: span.terms}];
    }
    final clearances:Array<materia.assembly.AssemblyDefinition.AssemblyElasticClearance> = [];
    for (record in records) {
      if (record.role is Reduction(driver, driven)) {
        final drivenJoint = rotaryJoint(definition, driven);
        final driverJoint = rotaryJoint(definition, driver);
        if (drivenJoint == null
          || driverJoint == null) {
          throw TransmissionDesignError("Reduction needs two loaded pulley contacts");
        }
        final drivenAt = joints.indexOf(drivenJoint);
        final driverAt = joints.indexOf(driverJoint);
        if (drivenAt < 0
          || driverAt < 0) {
          throw TransmissionDesignError("Reduction needs two loaded pulley contacts");
        }
        final clearance = record.backlash == null ? TimingBelt.toothClearance(belt.beltProfile)
          / Math.abs(radii[drivenAt]) : record.backlash * Math.abs(radii[driverAt] / radii[drivenAt]);
        var found = false;
        for (entry in clearances) {
          if (entry.joint == drivenJoint) {
            if (Math.abs(entry.allowance - clearance)
              > 1e-9) {
              throw TransmissionDesignError("One pulley contact has conflicting tooth-clearance overrides");
            }
            found = true;
          }
        }
        if (!found) clearances.push({joint: drivenJoint, allowance: clearance});
      }
    }
    // A screw linked to the carriage by a lead-screw relation can still be a
    // loaded contact even when no extra belt motion record names that pulley.
    for (at in 0...joints.length) {
      var found = false;
      for (entry in clearances) {
        if (entry.joint == joints[at]) found = true;
      }
      if (!found) {
        clearances.push({
          joint: joints[at],
          allowance: TimingBelt.toothClearance(belt.beltProfile) / Math.abs(radii[at])
        });
      }
    }

    // Use the actuator's usable design torque, not the stepper's holding or overload torque.
    var peakDifference = 0.0;
    for (actuator in actuators) {
      final at = joints.indexOf(actuator.joint);
      if (at < 0) continue;
      var torque = actuator.maxEffort;
      if (actuator.gearRatio != null) torque *= actuator.gearRatio;
      if (actuator.gearEfficiency != null) torque *= actuator.gearEfficiency;
      peakDifference += torque * 1000 / Math.abs(radii[at]);
    }
    if (peakDifference > 0) belt.checkTension(peakDifference, belt.assumedPretension());
    final assumptions:Array<materia.assembly.AssemblyDefinition.QuantityAssumption> = [{
      quantity: "pretension",
      label: 'assumed ${belt.assumedPretension()} N; working limit ${belt.assumedWorkingTension()} N'
    }];
    if (stated == null) assumptions.push({quantity: "stiffness", label: "belt stiffness with pretension"});
    return {id: path.belt, couplings: owners, spans: spans, clearances: clearances, assumptions: assumptions};
  }

  /** Follow rigid attachments to the rotary shaft carrying this pulley. */
  public static function rotaryJoint(definition:AssemblyDefinition, pulley:String):Null<String> {
    var child = pulley;
    for (_ in 0...definition.joints.length) {
      var found:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
      for (joint in definition.joints) {
        if (joint.child == child) found = joint;
      }
      if (found == null) return null;
      if (found.type == AssemblyJointType.Continuous || found.type == AssemblyJointType.Revolute) return found.id;
      if (found.type != AssemblyJointType.Fixed) return null;
      child = found.parent;
    }
    return null;
  }
}
