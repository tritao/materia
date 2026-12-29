import materia.assembly.AssemblyDefinition;
import materia.cad.modeling.AssemblyState;
import materia.machine.motion.transmission.BeltPoseContext;
import std.wire.JsonWire;

/** `BeltPoseContext` copies only what it changes: its definition and state equal the full-copy version's, and the source is untouched. */
class BeltPoseTests {
  static var passed = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
    passed++;
  }

  /** The constructor as it was: a full JSON copy, then the same changes. The reference the new copy must equal. */
  static function reference(mechanical:AssemblyDefinition):{definition:AssemblyDefinition, state:AssemblyState} {
    final base:AssemblyDefinition = JsonWire.decode<AssemblyDefinition>(JsonWire.encode(mechanical)).unwrap();
    final definition:AssemblyDefinition = {schemaVersion: base.schemaVersion,
      id: base.id,
      lengthUnit: base.lengthUnit,
      definitions: base.definitions,
      occurrences: base.occurrences,
      joints: [for (joint in base.joints) {
        final l = joint.limits;
        {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: {
            lower: null,
            upper: null,
            velocity: l.velocity,
            effort: l.effort,
            overtravel: l.overtravel,
            acceleration: l.acceleration,
            jerk: l.jerk,
            rackingTolerance: l.rackingTolerance,
            assumptions: l.assumptions,
            detents: l.detents,
            rest: l.rest
          },
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: null,
          biasForce: joint.biasForce
        };
      }],
        couplings: [],
        assemblies: base.assemblies,
        exposedConnectors: base.exposedConnectors,
        mates: base.mates,
        actuators: [],
        encoders: [],
        elasticNetworks: null,
        sensors: base.sensors,
        switches: base.switches};
    return {definition: definition, state: AssemblyState(definition)};
  }

  public static function main():Void {
    final plotter = materia.machine.testing.CoreXyPlotterFixture();
    final mechanical = plotter.definition();
    final before = JsonWire.encode(mechanical);
    check(mechanical.couplings != null && mechanical.couplings.length > 0, "the plotter has couplings to drop");
    var bounded = 0;
    for (joint in mechanical.joints) {
      if (joint.limits.lower != null || joint.limits.upper != null) bounded++;
    }
    check(bounded > 0, "the plotter has bounded joints to unbound");
    final expected = reference(mechanical);
    final actual = BeltPoseContext(mechanical);
    check(JsonWire.encode(actual.definition) == JsonWire.encode(expected.definition),
      "the probe definition equals the full copy's");
    check(JsonWire.encode(actual.state.definition) == JsonWire.encode(expected.state.definition),
      "the state's own definition equals the full copy's");
    check(JsonWire.encode(mechanical) == before, "building the context leaves the source definition untouched");
    for (joint in actual.definition.joints) {
      check(joint.limits.lower == null && joint.limits.upper == null
        && joint.stop == null,
        "joint " + joint.id + " is unbounded");
    }
    actual.reset();
    expected.state.setJoint("x", 0);
    check(JsonWire.encode(mechanical) == before, "resetting the context leaves the source definition untouched");
    // Two contexts from one source do not see each other's changes.
    final other = BeltPoseContext(mechanical);
    final firstJoint = other.definition.joints[0];
    final fl = firstJoint.limits;
    final otherJoints = other.definition.joints.copy();
    otherJoints[0] = {
      id: firstJoint.id,
      type: firstJoint.type,
      role: firstJoint.role,
      parent: firstJoint.parent,
      parentConnector: firstJoint.parentConnector,
      child: firstJoint.child,
      childConnector: firstJoint.childConnector,
      axis: firstJoint.axis,
      limits: {
        lower: 5.0,
        upper: fl.upper,
        velocity: fl.velocity,
        effort: fl.effort,
        overtravel: fl.overtravel,
        acceleration: fl.acceleration,
        jerk: fl.jerk,
        rackingTolerance: fl.rackingTolerance,
        assumptions: fl.assumptions,
        detents: fl.detents,
        rest: fl.rest
      },
      defaultValue: firstJoint.defaultValue,
      closureTolerance: firstJoint.closureTolerance,
      driven: firstJoint.driven,
      includePath: firstJoint.includePath,
      passive: firstJoint.passive,
      stop: firstJoint.stop,
      biasForce: firstJoint.biasForce
    };
    final otherDef:AssemblyDefinition = {
      schemaVersion: other.definition.schemaVersion,
      id: other.definition.id,
      lengthUnit: other.definition.lengthUnit,
      definitions: other.definition.definitions,
      occurrences: other.definition.occurrences,
      joints: otherJoints,
      couplings: null,
      assemblies: other.definition.assemblies,
      exposedConnectors: other.definition.exposedConnectors,
      mates: other.definition.mates,
      actuators: other.definition.actuators,
      encoders: other.definition.encoders,
      elasticNetworks: other.definition.elasticNetworks,
      sensors: other.definition.sensors,
      switches: other.definition.switches
    };
    check(JsonWire.encode(otherDef) != JsonWire.encode(actual.definition)
      && JsonWire.encode(actual.definition) == JsonWire.encode(expected.definition),
      "another context's changes do not reach this one");
    check(JsonWire.encode(mechanical) == before, "changes to a context's joints do not reach the source");
    println("belt pose tests: " + passed + " checks passed");
  }
}
