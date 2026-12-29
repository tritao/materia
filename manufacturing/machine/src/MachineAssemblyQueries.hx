package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.CompiledAssembly;
import materia.machine.assembly.MachineAssembly.PortRef;
import materia.machine.component.MachineComponent;

/** Validation, path lookups, pose solving, and group inspection helpers for `MachineAssembly`. */
class MachineAssemblyQueries {
  public static function collectGroups(assembly:MachineAssembly,
      result:Map<String, String>,
      prefix:String,
      folder:String):Void {
    for (id in assembly.mechanical.order) {
      var local = assembly.memberGroups.get(id);
      if (local == null) local = "Ungrouped";
      final path = if (folder == "") local else if (local == "Ungrouped") folder else folder + "/" + local;
      final memberId = prefix == "" ? id : prefix + "/" + id;
      if (assembly.mechanical.member(id) != null) result.set(memberId, path);
      else collectGroups(assembly.mechanical.requireSubassembly(id).assembly,
        result,
        memberId,
        assembly.groupIncludes.exists(id) ? path : path + "/" + id);
    }
  }

  public static function checkGroups(assembly:MachineAssembly):Diagnostics {
    final result = Diagnostics();
    final groups = assembly.functionalGroups();
    // In member order, so the same assembly reports the same findings in the same order.
    final ids = [for (id in groups.keys()) id];
    std.Comparison.sort(ids);
    for (id in ids) {
      final path = groups.get(id);
      if (path != null && path.split("/").contains("Ungrouped"))
        result.warning("assembly.ungrouped", id, 'Member "$id" has no authored functional group');
    }
    return result;
  }

  /** Collect structural, drive and service faults without stopping at the first one. */
  public static function check(assembly:MachineAssembly):Diagnostics {
    final flat = assembly.derived();
    final result = Diagnostics();
    MechanicalAssembly.checkStructure(flat, result);
    for (item in checkGroups(assembly).items) result.add(item.severity, item.code, item.subject, item.message);
    for (item in assembly.diagnostics.items) result.add(item.severity, item.code, item.subject, item.message);
    for (item in flat.diagnostics.items) result.add(item.severity, item.code, item.subject, item.message);
    ServiceNetwork.check(flat, result);
    return result;
  }

  public static function definition(assembly:MachineAssembly):AssemblyDefinition {
    final source = assembly.derived();
    final result = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(source.definition));
    // Category metadata belongs to the exported editor view, not to iterative mechanical solving.
    for (i in 0...result.occurrences.length) {
      final occurrence = result.occurrences[i];
      result.occurrences[i] = {
        id: occurrence.id,
        definition: occurrence.definition,
        initialPose: occurrence.initialPose,
        assembly: occurrence.assembly,
        grounded: occurrence.grounded,
        includePath: occurrence.includePath,
        visible: occurrence.visible,
        groupPath: occurrence.groupPath,
        selectionKinds: AssemblySets.kinds(source.member(occurrence.id)),
        includeFolder: occurrence.includeFolder
      };
    }
    return result;
  }

  /** A member's declared construction placement, before this level's joints
   * move it. Included assemblies contribute their own initial solved pose. */
  public static function constructionPose(assembly:MachineAssembly, id:String):AssemblyFrame {
    final own = assembly.mechanical.member(id);
    if (own != null) return own.pose;
    final split = id.splitOnce("/");
    if (split == null) throw 'Missing construction member "$id"';
    final included = assembly.mechanical.subassembly(split.before);
    if (included == null) throw 'Missing construction assembly "$id"';
    final local = solvedPoses(included.assembly).get(split.after);
    if (local == null) throw 'Missing included construction pose "$id"';
    return AssemblyFrames.compose(included.pose ?? AssemblyFrames.identity(), local);
  }

  /** Parent links in the mate tree; constraints do not attach members. */
  public static function mateParents(assembly:MachineAssembly):Map<String, String> {
    final result:Map<String, String> = [];
    for (joint in assembly.flat().definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        result.set(joint.child,
          joint.parent);
      }
    }
    return result;
  }

  /** The members mated to `instanceId` by a mate, on either side of it. */
  public static function matedMembers(assembly:MachineAssembly, instanceId:String):Array<String> {
    requireMember(assembly, instanceId);
    final result:Array<String> = [];
    for (joint in assembly.flat().definition.joints) {
      final other = if (joint.parent == instanceId) joint.child else if (joint.child == instanceId) joint.parent
        else null;
      if (other != null && !result.contains(other)) result.push(other);
    }
    return result;
  }

  /** Solve every member pose from one AssemblyState, or read them from a supplied state. */
  public static function solvedPoses(assembly:MachineAssembly, ?state:AssemblyState):Map<String, AssemblyFrame> {
    final flat = assembly.derived();
    if (state == null) return CompiledAssembly.solveDefaultPoses(flat.definition);
    final result:Map<String, AssemblyFrame> = [];
    for (member in flat.members) result.set(member.id, state.worldPose(member.id));
    return result;
  }

  public static function suppliedTrace(assembly:MachineAssembly,
      instanceId:String,
      portName:String):ServiceNetwork.ServiceTrace {
    final flat = assembly.flat();
    final connections = Diagnostics();
    ServiceNetwork.check(flat, connections, false);
    connections.throwIfErrors();
    final trace = ServiceNetwork.trace(flat, ServiceNetwork.portRef(instanceId, portName));
    if (!trace.supplied) throw ServiceNetwork.unsuppliedMessage(trace.chain);
    return trace;
  }

  /** The member at `path` below this level, or null. */
  public static function memberAt(assembly:MachineAssembly, path:String):Null<MachineComponent> {
    if (path == null) return null;
    final own = assembly.mechanical.member(path);
    if (own != null) return own.component;
    final split = path.splitOnce("/");
    if (split == null) return null;
    final entry = assembly.mechanical.subassembly(split.before);
    return entry == null ? null : memberAt(entry.assembly, split.after);
  }

  /** Connector `name` of the member at `path` as this level sees it, or null. */
  public static function connectorFrame(assembly:MachineAssembly, path:String, name:String):Null<AssemblyFrame> {
    for (entry in assembly.mechanical.memberConnectors) {
      if (entry.instanceId == path
        && entry.name == name) {
        return entry.frame;
      }
    }
    final own = assembly.mechanical.member(path);
    if (own != null) {
      for (connector in own.component.connectors()) {
        if (connector.name == name) return connector.frame;
      }
      return null;
    }
    final split = path.splitOnce("/");
    if (split == null) return null;
    final entry = assembly.mechanical.subassembly(split.before);
    return entry == null ? null : connectorFrame(entry.assembly, split.after, name);
  }

  public static function requireMember(assembly:MachineAssembly, path:String):MachineComponent {
    final member = memberAt(assembly, path);
    if (member == null) throw 'Unknown assembly member "$path"';
    return member;
  }

  public static function requireConnector(assembly:MachineAssembly, path:String, name:String):Void {
    requireMember(assembly, path);
    if (name == null || name == ""
      || connectorFrame(assembly, path, name) == null) {
      throw 'Unknown connector "$path/$name"';
    }
  }

  /** A port of a member, or a port a subassembly exposes, named by the subassembly's path. */
  public static function resolvePort(assembly:MachineAssembly, instanceId:String, portName:String):PortRef {
    if (memberAt(assembly, instanceId) != null) return ServiceNetwork.portRef(instanceId, portName);
    var level:MachineAssembly = assembly;
    var prefix = "";
    for (segment in instanceId.split("/")) {
      final entry = level.mechanical.subassembly(segment);
      if (entry == null) return ServiceNetwork.portRef(instanceId, portName);
      prefix = prefix == "" ? segment : prefix + "/" + segment;
      level = entry.assembly;
    }
    return level.port(portName, prefix);
  }

  public static function requirePort(assembly:MachineAssembly,
      reference:PortRef):materia.machine.component.ComponentPort {
    final member = requireMember(assembly, reference.instanceId);
    if (reference.portName == null || reference.portName == ""
      || !member.hasPort(reference.portName)) {
      throw 'Unknown port "${reference.instanceId}/${reference.portName}"';
    }
    return member.port(reference.portName);
  }

  /** Joint, coupling and connection ids share one namespace with those of subassemblies. */
  public static function requireOperationId(assembly:MachineAssembly, id:String):Void {
    if (id == null || id == "") throw "Assembly operation needs an id";
    for (joint in assembly.mechanical.joints) {
      if (joint.id == id) throw 'Duplicate assembly operation "$id"';
    }
    for (coupling in assembly.mechanical.couplings) {
      if (coupling.id == id) throw 'Duplicate assembly operation "$id"';
    }
    for (existing in assembly.services.connections) {
      if (existing.id == id) throw 'Duplicate assembly operation "$id"';
    }
    if (!id.contains("/")) return;
    final flat = assembly.flat();
    for (joint in flat.definition.joints) {
      if (joint.id == id) throw 'Duplicate assembly operation "$id"';
    }
    final flatCouplings = flat.definition.couplings;
    if (flatCouplings != null) {
      for (coupling in flatCouplings) {
        if (coupling.id == id) throw 'Duplicate assembly operation "$id"';
      }
    }
    for (existing in flat.connections) {
      if (existing.id == id) throw 'Duplicate assembly operation "$id"';
    }
  }
}
