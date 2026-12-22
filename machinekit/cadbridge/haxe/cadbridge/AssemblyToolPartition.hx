package cadbridge;

import cadbridge.AssemblySimulationBridge.AssemblySimulationSubtree;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyElasticNetwork;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;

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
      || roots.length == 0) throw "Tool partition needs an assembly and removable tool roots";
    var arm = AssemblyDefinitionFlattener.flatten(definition);
    AssemblyDefinitionCodec.validate(arm);
    var saved = state == null ? null : AssemblyDefinitionFlattener.flattenState(definition, state);
    var removed = new Map<String, Bool>();
    var rootSet = new Map<String, Bool>();
    var tools:Array<AssemblySimulationSubtree> = [];
    for (root in roots) {
      var tool = AssemblySimulationBridge.subtree(arm, root, saved);
      for (id in tool.occurrences) {
        if (removed.exists(id)) throw 'Removable tool subtrees overlap at "$id"';
        removed.set(id, true);
      }
      rootSet.set(root, true);
      tools.push(tool);
    }
    for (joint in arm.joints) if (removed.exists(joint.parent) != removed.exists(joint.child))
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
      || !rootSet.exists(joint.child))
      throw 'Joint "${joint.id}" crosses a removable tool boundary without a fixed mount';

    arm.occurrences = [for (part in arm.occurrences) if (!removed.exists(part.id)) part];
    if (arm.occurrences.length == 0) throw "Tool partition must retain the arm";
    arm.joints = [for (joint in arm.joints) if (!removed.exists(joint.parent) && !removed.exists(joint.child)) joint];
    var joints = new Map<String, Bool>();
    for (joint in arm.joints) joints.set(joint.id, true);
    var definitions = new Map<String, Bool>();
    for (part in arm.occurrences) definitions.set(part.definition, true);
    arm.definitions = [for (part in arm.definitions) if (definitions.exists(part.id)) part];
    if (arm.couplings != null) {
      for (coupling in arm.couplings) if (joints.exists(coupling.source) != joints.exists(coupling.target))
        throw 'Coupling "${coupling.id}" crosses a removable tool boundary';
      arm.couplings = [for (coupling in arm.couplings) if (joints.exists(coupling.source)) coupling];
    }
    if (arm.actuators != null) arm.actuators =
      [for (entry in arm.actuators) if (joints.exists(entry.joint)) entry];
    if (arm.encoders != null) arm.encoders =
      [for (entry in arm.encoders) if (joints.exists(entry.joint)) entry];
    if (arm.sensors != null) arm.sensors = [for (entry in arm.sensors) if ((entry.joint != null
      && joints.exists(entry.joint)) || (entry.occurrence != null && !removed.exists(entry.occurrence))) entry];
    if (arm.switches != null) {
      for (entry in arm.switches) if (joints.exists(entry.joint)
        && (removed.exists(entry.part) || removed.exists(entry.trigger)))
        throw 'Switch "${entry.id}" crosses a removable tool boundary';
      arm.switches = [for (entry in arm.switches) if (joints.exists(entry.joint)) entry];
    }
    if (arm.exposedConnectors != null) arm.exposedConnectors =
      [for (entry in arm.exposedConnectors) if (!removed.exists(entry.occurrence)) entry];
    if (arm.mates != null) arm.mates =
      [for (entry in arm.mates) if (!removed.exists(entry.first) && !removed.exists(entry.second)) entry];
    if (arm.elasticNetworks != null) {
      var networks:Array<AssemblyElasticNetwork> = [];
      for (network in arm.elasticNetworks) {
        var inside = false, outside = false;
        for (span in network.spans) for (term in span.terms) if (joints.exists(term.joint)) inside = true;
        else outside = true;
        if (network.clearances != null) for (clearance in network.clearances)
          if (joints.exists(clearance.joint)) inside = true;
        else outside = true;
        if (inside && outside) throw 'Elastic network "${network.id}" crosses a removable tool boundary';
        if (inside) networks.push(network);
      }
      arm.elasticNetworks = networks;
    }
    AssemblyDefinitionCodec.validate(arm);
    var armState:Null<AssemblyStateRecord> = saved == null ? null : {
      schemaVersion: arm.schemaVersion,
      definition: arm.id,
      jointCoordinates: [for (entry in saved.jointCoordinates) if (joints.exists(entry.joint)) entry],
      rootPoses: [for (entry in saved.rootPoses) if (!removed.exists(entry.occurrence)) entry]
    };
    if (armState != null) AssemblyDefinitionCodec.validateState(arm, armState);
    return {armDefinition: arm, armState: armState, tools: tools};
  }
}
