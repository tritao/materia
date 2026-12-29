package materia.cadbridge;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyElasticNetwork;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.cadbridge.AssemblySimulationBridge.AssemblySimulationSubtree;

typedef AssemblyToolPartitionResult = {
  var armDefinition:AssemblyDefinition;
  var armState:Null<AssemblyStateRecord>;
  var tools:Array<AssemblySimulationSubtree>;
}

/** Split physical tool subtrees from their arm before compiling independent runtimes. */
class AssemblyToolPartition {
  public static function split(definition:AssemblyDefinition,
      roots:Array<String>,
      ?state:AssemblyStateRecord):AssemblyToolPartitionResult {
    if (definition == null || roots == null
      || roots.length == 0) {
      throw "Tool partition needs an assembly and removable tool roots";
    }
    final arm = AssemblyDefinitionFlattener.flatten(definition);
    AssemblyDefinitionCodec.validate(arm);
    final saved = state == null ? null : AssemblyDefinitionFlattener.flattenState(definition, state);
    final removed = Map<String, Bool>();
    final rootSet = Map<String, Bool>();
    final tools:Array<AssemblySimulationSubtree> = [];
    for (root in roots) {
      final tool = AssemblySimulationBridge.subtree(arm, root, saved);
      for (id in tool.occurrences) {
        if (removed.exists(id)) throw 'Removable tool subtrees overlap at "$id"';
        removed.set(id, true);
      }
      rootSet.set(root, true);
      tools.push(tool);
    }
    for (joint in arm.joints) {
      if (removed.exists(joint.parent) != removed.exists(joint.child)) {
        if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
          || !rootSet.exists(joint.child)) {
          throw 'Joint "${joint.id}" crosses a removable tool boundary without a fixed mount';
        }
      }
    }

    final armOccurrences = [for (part in arm.occurrences) if (!removed.exists(part.id)) part];
    if (armOccurrences.length == 0) throw "Tool partition must retain the arm";
    final armJoints =
      [for (joint in arm.joints) if (!removed.exists(joint.parent) && !removed.exists(joint.child)) joint];
    final joints = Map<String, Bool>();
    for (joint in armJoints) joints.set(joint.id, true);
    final definitions = Map<String, Bool>();
    for (part in armOccurrences) definitions.set(part.definition, true);
    final armDefinitions = [for (part in arm.definitions) if (definitions.exists(part.id)) part];
    var armCouplings:Null<Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling>> = null;
    final couplings = arm.couplings;
    if (couplings != null) {
      for (coupling in couplings) {
        if (joints.exists(coupling.source) != joints.exists(coupling.target))
          throw 'Coupling "${coupling.id}" crosses a removable tool boundary';
      }
      armCouplings = [for (coupling in couplings) if (joints.exists(coupling.source)) coupling];
    }
    final armActuators = arm.actuators == null ? null
      : [for (entry in arm.actuators) if (joints.exists(entry.joint)) entry];
    final armEncoders = arm.encoders == null ? null
      : [for (entry in arm.encoders) if (joints.exists(entry.joint)) entry];
    final armSensors = arm.sensors == null ? null : [for (entry in arm.sensors) if ((entry.joint != null
      && joints.exists(entry.joint)) || (entry.occurrence != null && !removed.exists(entry.occurrence))) entry];
    var armSwitches:Null<Array<materia.assembly.AssemblyDefinition.AssemblySwitch>> = null;
    final switches = arm.switches;
    if (switches != null) {
      for (entry in switches) {
        if (joints.exists(entry.joint)
          && (removed.exists(entry.part) || removed.exists(entry.trigger))) {
          throw 'Switch "${entry.id}" crosses a removable tool boundary';
        }
      }
      armSwitches = [for (entry in switches) if (joints.exists(entry.joint)) entry];
    }
    final armExposedConnectors = arm.exposedConnectors == null ? null
      : [for (entry in arm.exposedConnectors) if (!removed.exists(entry.occurrence)) entry];
    final armMates = arm.mates == null ? null
      : [for (entry in arm.mates) if (!removed.exists(entry.first) && !removed.exists(entry.second)) entry];
    var armElasticNetworks:Null<Array<AssemblyElasticNetwork>> = null;
    if (arm.elasticNetworks != null) {
      final networks:Array<AssemblyElasticNetwork> = [];
      for (network in arm.elasticNetworks) {
        var inside = false;
        var outside = false;
        for (span in network.spans) {
          for (term in span.terms) {
            if (joints.exists(term.joint)) inside = true;
            else outside = true;
          }
        }
        if (network.clearances != null) {
          for (clearance in network.clearances) {
            if (joints.exists(clearance.joint)) inside = true;
            else outside = true;
          }
        }
        if (inside && outside) throw 'Elastic network "${network.id}" crosses a removable tool boundary';
        if (inside) networks.push(network);
      }
      armElasticNetworks = networks;
    }
    final resultArm:AssemblyDefinition = {
      schemaVersion: arm.schemaVersion,
      id: arm.id,
      lengthUnit: arm.lengthUnit,
      definitions: armDefinitions,
      occurrences: armOccurrences,
      joints: armJoints,
      couplings: armCouplings,
      assemblies: arm.assemblies,
      exposedConnectors: armExposedConnectors,
      mates: armMates,
      actuators: armActuators,
      encoders: armEncoders,
      elasticNetworks: armElasticNetworks,
      sensors: armSensors,
      switches: armSwitches
    };
    AssemblyDefinitionCodec.validate(resultArm);
    final armState:Null<AssemblyStateRecord> = saved == null ? null : {
      schemaVersion: resultArm.schemaVersion,
      definition: resultArm.id,
      jointCoordinates: [for (entry in saved.jointCoordinates) if (joints.exists(entry.joint)) entry],
      rootPoses: [for (entry in saved.rootPoses) if (!removed.exists(entry.occurrence)) entry]
    };
    if (armState != null) AssemblyDefinitionCodec.validateState(resultArm, armState);
    return {armDefinition: resultArm, armState: armState, tools: tools};
  }
}
