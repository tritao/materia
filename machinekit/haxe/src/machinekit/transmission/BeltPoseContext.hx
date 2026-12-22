package machinekit.transmission;

import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;

/** One uncoupled, unbounded pose copy shared by pose-dependent transmissions in a rebuild. */
class BeltPoseContext {
  public final definition:AssemblyDefinition;
  public final state:AssemblyState;

  public function new(mechanical:AssemblyDefinition) {
    // Only the fields set below are changed, so only they are copied: the record, its joints and their limits. Everything else is
    // shared read-only with `mechanical`, and the state below takes its own full snapshot of this definition.
    definition = {
      schemaVersion: mechanical.schemaVersion,
      id: mechanical.id,
      lengthUnit: mechanical.lengthUnit,
      definitions: mechanical.definitions,
      occurrences: mechanical.occurrences,
      joints: [for (joint in mechanical.joints) probeJoint(joint)],
      couplings: [],
      assemblies: mechanical.assemblies,
      exposedConnectors: mechanical.exposedConnectors,
      mates: mechanical.mates,
      actuators: [],
      encoders: [],
      elasticNetworks: null,
      sensors: mechanical.sensors,
      switches: mechanical.switches
    };
    state = new AssemblyState(definition);
  }

  /** `joint` without limits and without a mechanical stop (stops require bounded travel and belong to the source machine). */
  static function probeJoint(joint:KinematicJoint):KinematicJoint {
    var srcLimits = joint.limits;
    var limits:AssemblyJointLimits = srcLimits == null ? {
      lower: null, upper: null, velocity: null, effort: null
    } : {
      lower: null,
      upper: null,
      velocity: srcLimits.velocity,
      effort: srcLimits.effort,
      overtravel: srcLimits.overtravel,
      acceleration: srcLimits.acceleration,
      jerk: srcLimits.jerk,
      rackingTolerance: srcLimits.rackingTolerance,
      assumptions: srcLimits.assumptions,
      detents: srcLimits.detents,
      rest: srcLimits.rest
    };
    var copy:KinematicJoint = {
      id: joint.id,
      type: joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: limits,
      defaultValue: joint.defaultValue
    };
    if (joint.closureTolerance != null) copy.closureTolerance = joint.closureTolerance;
    if (joint.driven != null) copy.driven = joint.driven;
    if (joint.includePath != null) copy.includePath = joint.includePath;
    if (joint.passive != null) copy.passive = joint.passive;
    if (joint.biasForce != null) copy.biasForce = joint.biasForce;
    return copy;
  }

  /** Every source starts at the same authored zero pose. */
  public function reset():Void {
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree
      && joint.type != AssemblyJointType.Fixed) state.setJoint(joint.id,
      joint.defaultValue);
  }
}
