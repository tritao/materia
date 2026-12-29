package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.assembly.MachineAssembly.CouplingOptions;
import materia.machine.assembly.MachineAssembly.MachineAssemblyConnector;
import materia.machine.assembly.MachineAssembly.PortRef;
import materia.machine.assembly.MachineAssemblySnapshot.same;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;

/** Mechanical hierarchy, joint/coupling, connector, group, requirement, and service-port builders for `MachineAssembly`. */
class MachineAssemblyMechanical {
  public static function checkedGroup(path:String):String {
    if (path == null || path == "") throw "Group path must not be empty";
    for (segment in path.split("/")) {
      if (segment == "" || segment.trim() != segment
        || segment == "." || segment == "..") {
        throw 'Invalid group path "$path"';
      }
    }
    return path;
  }

  public static function assignGroup(assembly:MachineAssembly, id:String, path:String):Void {
    if (!assembly.mechanical.order.contains(id)) throw 'Unknown local group member "$id"';
    assembly.memberGroups.set(id, checkedGroup(path));
    assembly.changed();
  }

  public static function addDesignRequirement(assembly:MachineAssembly,
      requirement:materia.machine.design.DesignRequirement):Void {
    final id = materia.machine.design.DesignRequirements.id(requirement);
    if (id == null || id == "") throw "Design requirement needs an id";
    InstancePath.segment(id);
    for (r in assembly.designRequirementList) {
      if (materia.machine.design.DesignRequirements.id(r)
        == id) {
        throw 'Duplicate design requirement "$id"';
      }
    }
    assembly.designRequirementList.push(materia.machine.design.DesignRequirements.copy(requirement, same));
    assembly.changed();
  }

  public static function takeServiceRemoval(assembly:MachineAssembly,
      id:String):materia.machine.design.DesignRequirement {
    for (i in 0...assembly.designRequirementList.length) {
      switch assembly.designRequirementList[i] {
        case ServiceRemoval(name, _, _, _, _) if (name == id):
          final taken = assembly.designRequirementList.splice(i, 1)[0];
          assembly.changed();
          return materia.machine.design.DesignRequirements.copy(taken, same);
        case _:
      }
    }
    throw 'No local service procedure "$id"';
  }

  public static function addServicePrerequisites(assembly:MachineAssembly,
      id:String,
      off:Array<String>):Void {
    for (i in 0...assembly.designRequirementList.length) {
      switch assembly.designRequirementList[i] {
        case ServiceRemoval(name, movers, legs, prerequisites, at) if (name == id):
          final combined = prerequisites.copy();
          for (member in off) {
            if (!combined.contains(member)) combined.push(member);
          }
          assembly.designRequirementList[i] = materia.machine.design.DesignRequirements.copy(ServiceRemoval(name,
            movers,
            legs,
            combined,
            at),
            same);
          assembly.changed();
          return;
        case _:
      }
    }
    throw 'No local service procedure "$id"';
  }

  public static function replaceComponent(assembly:MachineAssembly,
      id:String,
      component:MachineComponent):Void {
    final entry = assembly.mechanical.member(id);
    if (entry == null || component == null) throw 'Cannot replace unknown local member "$id"';
    // Preserve the interface used by this assembly before mutating the member.
    for (connector in entry.component.connectors()) component.connector(connector.name);
    for (port in entry.component.ports()) {
      final replacement = component.port(port.name);
      if (replacement.kind != port.kind
        || replacement.role != port.role || !materia.machine.component.PortInterfaces.compatible(replacement.iface,
        port.iface)) {
        throw 'Replacement changes the port interface "$id/${port.name}"';
      }
    }
    assembly.mechanical.replaceMember(id, component);
    assembly.changed();
  }

  public static function addMember(assembly:MachineAssembly,
      id:String,
      component:MachineComponent,
      ?pose:AssemblyFrame):Void {
    if (id == null || id == "" || component == null) throw "Assembly component needs an id and component";
    assembly.mechanical.addMember(id, component, pose ?? AssemblyFrames.identity());
    assembly.memberGroups.set(id, assembly.activeGroup);
    assembly.changed();
  }

  public static function include(assembly:MachineAssembly,
      id:String,
      child:MachineAssembly,
      ?pose:AssemblyFrame):Void {
    if (id == null || id == ""
      || child == null || child == assembly) {
      throw "Included assembly needs a distinct id and assembly";
    }
    InstancePath.segment(id);
    for (member in assembly.mechanical.members) {
      if (member.id.startsWith(id + "/"))
        throw 'Included assembly "$id" would hide member "${member.id}"';
    }
    child.validateStructure();
    assembly.mechanical.addSubassembly({
      id: id,
      assembly: child.snapshot(),
      pose: pose == null ? null : pose
    });
    assembly.memberGroups.set(id, assembly.activeGroup);
    assembly.changed();
  }

  public static function includeAsGroup(assembly:MachineAssembly,
      path:String,
      id:String,
      child:MachineAssembly,
      ?pose:AssemblyFrame,
      keepMemberIds:Bool = false):Void {
    if (keepMemberIds) {
      if (child == null || child == assembly
        || pose != null) {
        throw "Inline group needs a distinct assembly in the containing frame";
      }
      InstancePath.segment(id);
      checkedGroup(path);
      final exposedPorts = assembly.services.exposures.length;
      child.copyInto(assembly);
      assembly.services.exposures.truncate(exposedPorts);
      for (memberId in child.mechanical.order) {
        final local = child.memberGroups.get(memberId);
        assignGroup(assembly, memberId, local == null || local == "Ungrouped" ? path : path + "/" + local);
      }
      assembly.changed();
      return;
    }
    assembly.withGroup(path, () -> include(assembly, id, child, pose));
    assembly.groupIncludes.set(id, true);
    assembly.changed();
  }

  public static function addJoint(assembly:MachineAssembly, joint:KinematicJoint, ?tolerance:Float):Void {
    assembly.requireOperationId(joint.id);
    if (joint.type != AssemblyJointType.Fixed
      && joint.type != AssemblyJointType.Revolute && joint.type != AssemblyJointType.Continuous
      && joint.type != AssemblyJointType.Prismatic) {
      throw 'Unsupported assembly joint "${joint.type}"';
    }
    assembly.requireConnector(joint.parent, joint.parentConnector);
    assembly.requireConnector(joint.child, joint.childConnector);
    var saved = MechanicalAssembly.copyJoint(joint, same);
    if (joint.role == AssemblyJointRole.Closure && tolerance != null) {
      saved = {
        id: saved.id,
        type: saved.type,
        role: saved.role,
        parent: saved.parent,
        parentConnector: saved.parentConnector,
        child: saved.child,
        childConnector: saved.childConnector,
        axis: saved.axis,
        limits: saved.limits,
        defaultValue: saved.defaultValue,
        closureTolerance: tolerance,
        driven: saved.driven,
        includePath: saved.includePath,
        passive: saved.passive,
        stop: saved.stop,
        biasForce: saved.biasForce
      };
    }
    assembly.mechanical.joints.push(saved);
    assembly.changed();
  }

  public static function setJointJerkLimit(assembly:MachineAssembly,
      jointId:String,
      maximum:Float,
      source:String):Void {
    if (!Math.isFinite(maximum) || maximum < 0 || source == null || source.trim()
      == "") {
      throw "A stated joint jerk ceiling needs a finite nonnegative value and nonempty source";
    }
    for (i in 0...assembly.mechanical.joints.length) {
      final joint = assembly.mechanical.joints[i];
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type))
          throw 'Assembly joint "$jointId" needs a scalar tree coordinate for its jerk ceiling';
        final limits = joint.limits;
        assembly.mechanical.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: {
            lower: limits.lower,
            upper: limits.upper,
            velocity: limits.velocity,
            effort: limits.effort,
            overtravel: limits.overtravel,
            acceleration: limits.acceleration,
            jerk: {maximum: maximum, source: source},
            rackingTolerance: limits.rackingTolerance,
            assumptions: limits.assumptions,
            detents: limits.detents,
            rest: limits.rest
          },
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
        assembly.changed();
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  public static function setPassive(assembly:MachineAssembly, jointId:String, passive:Bool = true):Void {
    for (i in 0...assembly.mechanical.joints.length) {
      final joint = assembly.mechanical.joints[i];
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type)
          || (passive && joint.driven == true)) {
          throw 'Assembly joint "$jointId" cannot be passive';
        }
        var nextPassive:Null<Bool> = null;
        if (passive) {
          for (motor in assembly.drives.motors) {
            if (motor.joint
              == jointId) {
              throw 'Passive assembly joint "$jointId" cannot have a motor';
            }
          }
          for (cylinder in assembly.drives.cylinders) {
            if (cylinder.joint
              == jointId) {
              throw 'Passive assembly joint "$jointId" cannot have a cylinder';
            }
          }
          nextPassive = true;
        }
        assembly.mechanical.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: joint.limits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: nextPassive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
        assembly.changed();
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  public static function setJointStop(assembly:MachineAssembly,
      jointId:String,
      stop:materia.assembly.AssemblyJointStop):Void {
    AssemblyDefinitionCodec.validateStop(stop, jointId);
    for (i in 0...assembly.mechanical.joints.length) {
      final joint = assembly.mechanical.joints[i];
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type)
          || joint.limits.lower == null || joint.limits.upper == null || joint.limits.lower
          >= joint.limits.upper) {
          throw 'Assembly joint "$jointId" needs bounded tree travel for its end stops';
        }
        assembly.mechanical.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: joint.limits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: {timeConstantSec: stop.timeConstantSec, dampingRatio: stop.dampingRatio},
          biasForce: joint.biasForce
        };
        assembly.changed();
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  public static function addCoupling(assembly:MachineAssembly,
      id:String,
      source:String,
      target:String,
      ratio:Float,
      ?options:CouplingOptions):Void {
    if (assembly.drives.transmission(id)
      != null) {
      throw 'Transmission coupling "$id" is read-only; edit its parts or allowances';
    }
    assembly.requireOperationId(id);
    if (source == null || source == ""
      || target == null || target == "") {
      throw 'Assembly coupling "$id" needs source and target';
    }
    final offset = options?.offset ?? 0;
    final efficiency = options?.efficiency;
    final stiffness = options?.stiffness;
    final backlash = options?.backlash;
    final drag = options?.drag;
    final assumed = options?.assumed;
    final assumptions = options?.assumptions;
    final dampingRatio = options?.dampingRatio;
    final stiffnessLaw = options?.stiffnessLaw;
    final calibration = options?.calibration;
    final coupling:materia.assembly.AssemblyDefinition.AssemblyJointCoupling = {
      id: id,
      source: source,
      target: target,
      ratio: ratio,
      offset: offset,
      efficiency: efficiency,
      stiffness: stiffness,
      stiffnessLaw: stiffnessLaw == null ? null
        : materia.assembly.AssemblyDefinitionFlattener.copyComplianceLaw(stiffnessLaw, key -> key),
      calibration: calibration == null ? null
        : materia.assembly.BeltCalibration.BeltCalibrations.copy(calibration, same),
      dampingRatio: dampingRatio,
      backlash: backlash,
      drag: drag,
      assumptions: assumptions != null && assumptions.length > 0
        ? [for (value in assumptions) {quantity: value.quantity, label: value.label}]
        : null,
      assumed: assumed != null && assumed.length > 0 ? [for (label in assumed) label] : null
    };
    assembly.mechanical.couplings.push(coupling);
    assembly.changed();
  }

  public static function addMemberConnector(assembly:MachineAssembly,
      instanceId:String,
      name:String,
      frame:AssemblyFrame):Void {
    if (name == null || name == "") throw "Assembly connector needs a name";
    assembly.requireMember(instanceId);
    if (assembly.connectorFrame(instanceId, name) != null) throw 'Duplicate assembly connector "$instanceId/$name"';
    assembly.mechanical.memberConnectors.push({
      instanceId: instanceId,
      name: name,
      frame: frame
    });
    assembly.changed();
  }

  public static function exposeConnector(assembly:MachineAssembly,
      name:String,
      instanceId:String,
      connectorName:String):Void {
    if (name == null || name == "") throw "External assembly connector needs a name";
    assembly.requireConnector(instanceId, connectorName);
    if (connectorNames(assembly).contains(name)) throw 'Duplicate external assembly connector "$name"';
    assembly.mechanical.connectorExposures.push({
      name: name,
      instanceId: instanceId,
      connectorName: connectorName
    });
  }

  public static function connectorNames(assembly:MachineAssembly):Array<String> {
    final result = [for (entry in assembly.mechanical.connectorExposures) entry.name];
    for (entry in assembly.mechanical.subassemblies) {
      for (name in connectorNames(entry.assembly)) {
        result.push(entry.id
          + "/" + name);
      }
    }
    return result;
  }

  public static function connector(assembly:MachineAssembly,
      name:String,
      prefix:String = ""):MachineAssemblyConnector {
    for (entry in assembly.mechanical.connectorExposures) {
      if (entry.name == name) {
        return {
          instanceId: MachineAssembly.join(prefix, entry.instanceId),
          connectorName: entry.connectorName
        };
      }
    }
    final split = name.splitOnce("/");
    if (split != null && split.before != "") {
      final entry = assembly.mechanical.subassembly(split.before);
      if (entry != null) return connector(entry.assembly, split.after, MachineAssembly.join(prefix, entry.id));
    }
    throw 'Missing assembly connector "$name"';
  }

  public static function connectPorts(assembly:MachineAssembly,
      id:String,
      fromPort:PortRef,
      toPort:PortRef,
      ?line:BomItem,
      lineMass:AssemblyBomMass = Unknown):Void {
    var from = assembly.resolvePort(fromPort.instanceId, fromPort.portName);
    var to = assembly.resolvePort(toPort.instanceId, toPort.portName);
    final first = assembly.requirePort(from);
    final second = assembly.requirePort(to);
    if ((first.role == Consumer && second.role != Consumer) || (first.role == Passive && second.role == Supply)) {
      final old = from;
      from = to;
      to = old;
    }
    if (line == null) {
      switch lineMass {
        case Point(_, _) | Attached(_, _, _):
          throw "Connection line mass needs a BOM item";
        case Unknown:
      }
    }
    assembly.requireOperationId(id);
    assembly.services.connections.push({
      id: id,
      fromInstance: from.instanceId,
      fromPort: from.portName,
      toInstance: to.instanceId,
      toPort: to.portName
    });
    assembly.changed();
    if (line != null) assembly.addBomItem(line, 1, lineMass);
  }

  public static function exposePort(assembly:MachineAssembly,
      name:String,
      instanceId:String,
      portName:String):Void {
    if (name == null || name == "") throw "External assembly port needs a name";
    assembly.requirePort(ServiceNetwork.portRef(instanceId, portName));
    if (assembly.hasPort(name)) throw 'Duplicate external assembly port "$name"';
    assembly.services.exposures.push({name: name, instanceId: instanceId, portName: portName});
    assembly.changed();
  }

  public static function resolvedLimits(limits:Null<AssemblyJointLimits>):AssemblyJointLimits return limits ?? {
    lower: null, upper: null, velocity: null, effort: null
  };
}
