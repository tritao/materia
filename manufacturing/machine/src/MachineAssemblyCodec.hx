package materia.machine.assembly;

import std.wire.WireFailure;
import materia.cad.modeling.Vector;
import materia.machine.component.Same;
import std.wire.JsonWire;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyExposedConnector;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblySubdefinition;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssemblyDescription.DescriptionVersion;
import materia.machine.assembly.MachineAssemblyDescription.MachineLevelRecord;
import materia.machine.assembly.MachineAssemblyDescription.MemberConnectorRecord;
import materia.machine.assembly.MachineAssemblyDescription.MemberRecord;
import materia.machine.assembly.MachineAssemblyDescription.MemberSource;
import materia.machine.assembly.MachineAssemblyDescription.SavedBomMass;
import materia.machine.assembly.MachineAssemblyDescription.SavedValue;
import materia.machine.assembly.MachineAssemblyDescription.SubassemblyRecord;

/** One level's share of the nested mechanical definition. */
private typedef LevelMechanical = {
  var definitions:Array<AssemblyComponentDefinition>;
  var occurrences:Array<AssemblyComponentOccurrence>;
  var joints:Array<KinematicJoint>;
  var couplings:Array<AssemblyJointCoupling>;
  var exposedConnectors:Array<AssemblyExposedConnector>;
}

/**
 * Writes and reads `MachineAssemblyDescription`. Each subassembly becomes an entry of the nested
 * ProjectKit definition's table, with the facts of its own level beside it. A joint or exposure that
 * reaches into a subassembly goes through a connector that subassembly exposes, named `~path/connector`.
 */
class MachineAssemblyCodec {
  static function __init__():Void MachineKitBuiltins.ensureRegistered();
  public static function describe(assembly:MachineAssembly, ?live:ComponentRegistry):MachineAssemblyDescription {
    assembly.validateStructure();
    final table:Array<AssemblySubdefinition> = [];
    final records:Array<SubassemblyRecord> = [];
    final level = describeLevel(assembly, "", [], table, records, live);
    final mechanical:AssemblyDefinition = table.length > 0 ? {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "assembly",
      lengthUnit: "mm",
      definitions: level.mechanical.definitions,
      occurrences: level.mechanical.occurrences,
      joints: level.mechanical.joints,
      couplings: level.mechanical.couplings,
      assemblies: table,
      exposedConnectors: level.mechanical.exposedConnectors
    } : {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "assembly",
      lengthUnit: "mm",
      definitions: level.mechanical.definitions,
      occurrences: level.mechanical.occurrences,
      joints: level.mechanical.joints,
      couplings: level.mechanical.couplings,
      exposedConnectors: level.mechanical.exposedConnectors
    };
    canonicalize(mechanical);
    AssemblyDefinitionCodec.validate(mechanical);
    records.sort((a, b) -> std.Comparison.compare(a.path, b.path));
    return {
      schemaVersion: MachineAssembly.SCHEMA_VERSION,
      mechanical: mechanical,
      machine: level.machine,
      subassemblies: records
    };
  }

  /** The generated codec, after rejecting every member that has no recipe to rebuild it. */
  public static function encode(description:MachineAssemblyDescription):String {
    final problems = Diagnostics();
    checkSavable(description.machine, "", problems);
    for (record in description.subassemblies) checkSavable(record.machine, record.path + "/", problems);
    problems.throwIfErrors();
    return JsonWire.encode(description);
  }

  public static function checkSavable(machine:MachineLevelRecord,
      prefix:String,
      problems:Diagnostics):Void for (member in machine.members) if (member.source is Code(designation)) {
    problems.error("assembly.code-member",
      prefix + member.occurrence,
      'Code-only member "$designation" has no rebuild recipe');
  }

  public static function decode(text:String):MachineAssemblyDescription {
    final version:DescriptionVersion = switch JsonWire.decode<DescriptionVersion>(text) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    requireVersion(version.schemaVersion);
    return switch JsonWire.decode<MachineAssemblyDescription>(text) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
  }

  public static function requireVersion(version:Null<Int>):Void if (version != MachineAssembly.SCHEMA_VERSION)
    throw 'schema v$version is unsupported; expected v${MachineAssembly.SCHEMA_VERSION}';

  static function describeLevel(assembly:MachineAssembly,
      path:String,
      extraConnectors:Map<String, Array<MemberConnectorRecord>>,
      table:Array<AssemblySubdefinition>,
      records:Array<SubassemblyRecord>, live:Null<ComponentRegistry>):{
        mechanical:LevelMechanical,
        machine:MachineLevelRecord
      } {
    final mechanical = assembly.mechanical;
    final flat = assembly.derived();
    final level:LevelMechanical = {definitions: [], occurrences: [], joints: [], couplings: [], exposedConnectors: []};
    final entries = Map<String, AssemblySubdefinition>();
    // Connectors added on a subassembly's members, by subassembly and the path below it.
    final nestedConnectors = Map<String, Map<String, Array<MemberConnectorRecord>>>();
    final below = (instanceId:String) -> {
      final slash = instanceId.find("/");
      if (slash == null || slash.equals(instanceId.startIndex())) return null;
      final head = instanceId.slice(instanceId.startIndex(), slash);
      return mechanical.subassembly(head) != null ? {
        head: head, tail: instanceId.slice(instanceId.indexAfter(slash))
      } : null;
    };
    final addNested = (record:MemberConnectorRecord) -> {
      final split = below(record.instanceId);
      if (split == null) return false;
      var byPath = nestedConnectors.get(split.head);
      if (byPath == null) {
        byPath = Map();
        nestedConnectors.set(split.head, byPath);
      }
      var list = byPath.get(split.tail);
      if (list == null) {
        list = [];
        byPath.set(split.tail, list);
      }
      list.push({instanceId: split.tail, name: record.name, frame: record.frame});
      return true;
    };
    final ownExtra = Map<String, Array<MemberConnectorRecord>>();
    final added:Array<MemberConnectorRecord> = [];
    for (value in extraConnectors) {
      for (record in value) added.push(record);
    }
    for (record in mechanical.memberConnectors) added.push(record);
    for (record in added) {
      if (!addNested(record)) {
        var own = ownExtra.get(record.instanceId);
        if (own == null) {
          own = [];
          ownExtra.set(record.instanceId, own);
        }
        own.push(record);
      }
    }
    // Members share a definition when their recipe identity and connector frames agree.
    final shared:Map<String, Array<AssemblyComponentDefinition>> = [];
    // Sorted, so the member that names a shared definition does not depend on the order of edits.
    final order = mechanical.order.copy();
    std.Comparison.sort(order);
    for (id in order) {
      final member = mechanical.member(id);
      if (member == null) {
        final sub = mechanical.requireSubassembly(id);
        final childPath = path == "" ? id : path + "/" + id;
        final extra = nestedConnectors.get(id);
        final child = describeLevel(sub.assembly, childPath, extra ?? [], table, records, live);
        final tableId = 'machinekit-sub-${table.length}';
        final entry:AssemblySubdefinition = {
          id: tableId,
          definitions: child.mechanical.definitions,
          occurrences: child.mechanical.occurrences,
          joints: child.mechanical.joints,
          couplings: child.mechanical.couplings,
          exposedConnectors: child.mechanical.exposedConnectors
        };
        table.push(entry);
        entries.set(id, entry);
        records.push({path: childPath, definition: tableId, machine: child.machine});
        final occurrence:AssemblyComponentOccurrence = assembly.isGroupInclude(id) ? {
          id: id,
          definition: tableId,
          assembly: tableId,
          groupPath: assembly.memberGroups.get(id),
          initialPose: sub.pose ?? AssemblyFrames.identity(),
          includeFolder: false
        } : {
          id: id,
          definition: tableId,
          assembly: tableId,
          groupPath: assembly.memberGroups.get(id),
          initialPose: sub.pose ?? AssemblyFrames.identity()
        };
        level.occurrences.push(occurrence);
        continue;
      }
      final connectors:Array<materia.assembly.AssemblyRecord.AssemblyConnector> =
        [for (connector in member.component.connectors()) {
          name: connector.name, frame: connector.frame
        }];
      final extra = ownExtra.get(id);
      if (extra != null) {
        for (record in extra) {
          connectors.push({
            name: record.name,
            frame: record.frame
          });
        }
      }
      connectors.sort((a, b) -> std.Comparison.compare(a.name, b.name));
      final collision = materia.machine.component.CollisionHullFacet.of(member.component);
      final collisionHulls = collision?.hulls;
      final key = MachineAssembly.definitionKey(id, member.component);
      var candidates = shared.get(key);
      var definition:Null<AssemblyComponentDefinition> = null;
      if (candidates != null) {
        for (candidate in candidates) {
          if (sameConnectors(candidate.connectors,
            connectors) && sameHulls(candidate.collisionHulls, collisionHulls)) {
            definition = candidate;
          }
        }
      }
      if (definition == null) {
        final flange = materia.machine.component.RobotFlangeFacet.of(member.component);
        definition = {
          id: id,
          connectors: connectors,
          robotFlangeConnector: flange?.connector,
          collisionHulls: collision == null ? null : [for (hull in collision.hulls) hull.copy()]
        };
        level.definitions.push(definition);
        if (candidates == null) {
          candidates = [];
          shared.set(key, candidates);
        }
        candidates.push(definition);
      }
      level.occurrences.push({
        id: id,
        definition: definition.id,
        initialPose: member.pose,
        groupPath: assembly.memberGroups.get(id),
        selectionKinds: AssemblySets.kinds(member.component)
      });
    }
    final endpoint = (instanceId:String, connector:String) -> {
      final split = below(instanceId);
      if (split == null) return {occurrence: instanceId, connector: connector};
      final subEntry = entries.get(split.head);
      if (subEntry == null) throw 'Missing subassembly "${split.head}"';
      return {occurrence: split.head, connector: expose(subEntry, table, split.tail, connector)};
    };
    for (joint in mechanical.joints) {
      final saved = MechanicalAssembly.copyJoint(derivedJoint(flat, joint), id -> id);
      final parent = endpoint(joint.parent, joint.parentConnector);
      final child = endpoint(joint.child, joint.childConnector);
      level.joints.push({
        id: saved.id,
        type: saved.type,
        role: saved.role,
        parent: parent.occurrence,
        parentConnector: parent.connector,
        child: child.occurrence,
        childConnector: child.connector,
        axis: saved.axis,
        limits: saved.limits,
        defaultValue: saved.defaultValue,
        closureTolerance: saved.closureTolerance,
        driven: saved.driven,
        includePath: saved.includePath,
        passive: saved.passive,
        stop: saved.stop,
        biasForce: saved.biasForce
      });
    }
    MechanicalAssembly.groundPlaced(level.occurrences, level.joints);
    for (coupling in mechanical.couplings) {
      level.couplings.push(MechanicalAssembly.copyCoupling(derivedCoupling(flat, coupling),
        id -> id));
    }
    for (exposure in mechanical.connectorExposures) {
      final target = endpoint(exposure.instanceId, exposure.connectorName);
      level.exposedConnectors.push({name: exposure.name, occurrence: target.occurrence, connector: target.connector});
    }
    return {mechanical: level, machine: levelRecord(assembly, live)};
  }

  /** The name subassembly `entry` exposes member connector `path/connector` under, adding it if needed. */
  static function expose(entry:AssemblySubdefinition,
      table:Array<AssemblySubdefinition>, path:String, connector:String):String {
    var direct = false;
    for (occurrence in entry.occurrences) {
      if (occurrence.id == path && occurrence.assembly == null) direct = true;
    }
    var occurrence = path;
    var inner = connector;
    if (!direct) {
      final split = path.splitOnce("/");
      if (split == null) throw 'Missing nested member "$path"';
      occurrence = split.before;
      var nested:Null<AssemblySubdefinition> = null;
      for (candidate in entry.occurrences) {
        if (candidate.id == occurrence
          && candidate.assembly != null) {
          for (item in table) {
            if (item.id == candidate.assembly) nested = item;
          }
        }
      }
      if (nested == null) throw 'Missing nested member "$path"';
      inner = expose(nested, table, split.after, connector);
    }
    final exposedConnectors = entry.exposedConnectors;
    if (exposedConnectors == null) throw 'Missing exposedConnectors on subassembly "${entry.id}"';
    for (exposed in exposedConnectors) {
      if (exposed.occurrence == occurrence
        && exposed.connector == inner) {
        return exposed.name;
      }
    }
    final name = '~$path/$connector';
    for (exposed in exposedConnectors) {
      if (exposed.name == name) throw 'Exposed connector "$name" is taken';
    }
    exposedConnectors.push({name: name, occurrence: occurrence, connector: inner});
    return name;
  }

  static function derivedJoint(flat:FlatAssembly, joint:KinematicJoint):KinematicJoint {
    for (entry in flat.definition.joints) {
      if (entry.id == joint.id) return entry;
    }
    return joint;
  }

  static function derivedCoupling(flat:FlatAssembly, coupling:AssemblyJointCoupling):AssemblyJointCoupling {
    if (flat.definition.couplings
      != null) {
      for (entry in flat.definition.couplings) {
        if (entry.id == coupling.id) return entry;
      }
    }
    return coupling;
  }

  static function levelRecord(assembly:MachineAssembly, live:Null<ComponentRegistry>):MachineLevelRecord {
    final members:Array<MemberRecord> = [for (member in assembly.mechanical.members) {
      if (live != null) {
        final type = member.component.type;
        if (type != null) live.include(type);
      }
      final machining = member.component.machinedCuts();
      machining.length > 0
        ? {occurrence: member.id, source: memberSource(member.component), machining: machining.copy()}
        : {occurrence: member.id, source: memberSource(member.component)};
    }];
    members.sort((a, b) -> std.Comparison.compare(a.occurrence, b.occurrence));
    final connections = [for (entry in assembly.services.connections) {
      id: entry.id,
      fromInstance: entry.fromInstance, fromPort: entry.fromPort, toInstance: entry.toInstance, toPort: entry.toPort
    }];
    connections.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final transmissions = [for (entry in assembly.drives.transmissions) DriveSystem.copyTransmission(entry, id -> id)];
    transmissions.sort((a, b) -> std.Comparison.compare(a.coupling, b.coupling));
    final motors = [for (entry in assembly.drives.motors) DriveSystem.copyMotor(entry, id -> id)];
    motors.sort((a, b) -> std.Comparison.compare(a.actuator, b.actuator));
    final encoders = [for (entry in assembly.drives.encoders) DriveSystem.copyEncoder(entry, id -> id)];
    encoders.sort((a, b) -> std.Comparison.compare(a.encoder, b.encoder));
    final counterbalances = [for (entry in assembly.drives.counterbalances) DriveSystem.copyCounterbalance(entry,
      id -> id)];
    counterbalances.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return {members: members,
      designRequirements: [for (r in assembly.designRequirementList) materia.machine.design.DesignRequirements.copy(r,
      id -> id)], memberConnectors: [for (entry in assembly.mechanical.memberConnectors) {
        instanceId: entry.instanceId, name: entry.name, frame: entry.frame
      }], connectorExposures: [for (entry in assembly.mechanical.connectorExposures) {
        name: entry.name, instanceId: entry.instanceId, connectorName: entry.connectorName
      }], portConnections: connections, portExposures: [for (entry in assembly.services.exposures) {
        name: entry.name, instanceId: entry.instanceId, portName: entry.portName
      }], transmissions: transmissions,
      beltPaths: [for (entry in assembly.drives.beltPaths) DriveSystem.copyBeltPath(entry,
      id -> id)], motors: motors,
      encoders: encoders,
      counterbalances: counterbalances,
      cylinders: {final saved = [for (entry in assembly.drives.cylinders) DriveSystem.copyCylinder(entry,
      id -> id)];
    saved.sort((a, b) -> std.Comparison.compare(a.actuator, b.actuator));
    saved;
    }, sensors: {final saved = [for (entry in assembly.drives.sensors) DriveSystem.copySensor(entry, id -> id)];
    saved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    saved;
    }, switchSources: {final saved = [for (entry in assembly.drives.switchSources) DriveSystem.copySwitchSource(entry,
      id -> id)];
    saved.sort((a, b) -> std.Comparison.compare(a.sensor, b.sensor));
    saved;
    }, switches: [for (entry in assembly.drives.switches) DriveSystem.copySwitch(entry,
      id -> id)], bomExtras: [for (entry in assembly.inventory.items) {item: {
        partNumber: entry.item.partNumber,
        description: entry.item.description,
        quantity: entry.item.quantity,
        material: entry.item.material,
        familyId: entry.item.familyId,
        manufacturingVariant: entry.item.manufacturingVariant,
        manufacturingProcess: entry.item.manufacturingProcess,
        typeId: entry.item.typeId,
        valuesKey: entry.item.valuesKey,
        fingerprint: entry.item.fingerprint,
        procurement: entry.item.procurement,
        maturity: entry.item.maturity,
        requirements: materia.machine.component.Procurement.ProcurementCodec.copyRequirements(entry.item.requirements),
        properties: entry.item.properties,
        measure: entry.item.measure, cuts: entry.item.cuts
      }, quantity: entry.quantity, mass: switch entry.mass {
        case Unknown:
          SavedBomMass.Unknown;
        case Point(kg, centre):
          SavedBomMass.Point(kg, centre.x, centre.y, centre.z);
        case Attached(kg, id, centre):
          SavedBomMass.Attached(kg, id, centre.x, centre.y, centre.z);
      }
    }]};
  }

  public static function memberSource(component:MachineComponent):MemberSource {
    final recipe = component.componentType();
    if (recipe == null) return MemberSource.Code(component.designation);
    final values = component.values();
    final names = values.names();
    std.Comparison.sort(names);
    return MemberSource.Typed(recipe.id, [for (name in names) {
      name: name, value: savedValue(name, values.get(name))
    }]);
  }

  public static function savedValue(name:String, value:Null<ComponentValue>):SavedValue return switch value {
    case Number(number):
      SavedValue.Number(number);
    case Integer(integer):
      SavedValue.Integer(integer);
    case Boolean(flag):
      SavedValue.Boolean(flag);
    case Token(token):
      SavedValue.Token(token);
    case Unset:
      SavedValue.Unset;
    case null:
      throw 'Missing value "$name"';
  };

  public static function componentValue(value:SavedValue):ComponentValue return switch value {
    case SavedValue.Number(number):
      ComponentValue.Number(number);
    case SavedValue.Integer(integer):
      ComponentValue.Integer(integer);
    case SavedValue.Boolean(flag):
      ComponentValue.Boolean(flag);
    case SavedValue.Token(token):
      ComponentValue.Token(token);
    case SavedValue.Unset:
      ComponentValue.Unset;
  };

  /** Build one member through its recipe. */
  public static function rebuildMember(member:MemberRecord, registry:ComponentRegistry):MachineComponent {
    final component = switch member.source {
      case Code(designation):
        throw 'Code-only member "$designation" has no rebuild recipe';
      case Typed(typeId, saved):
        final values = ComponentValues();
        for (entry in saved) values.set(entry.name, componentValue(entry.value));
        registry.byId(typeId).create(values);
    };
    final machining = member.machining;
    if (machining != null && machining.length > 0) component.machine(machining);
    return component;
  }

  public static function read(description:MachineAssemblyDescription,
      target:MachineAssembly,
      ?registry:ComponentRegistry):Void {
    if (description == null || description.machine == null) throw "Missing machine assembly description";
    requireVersion(description.schemaVersion);
    if (registry == null) registry = MachineKitComponents.defaultRegistry();
    final mechanical = description.mechanical;
    AssemblyDefinitionCodec.validate(mechanical);
    final table = Map<String, AssemblySubdefinition>();
    if (mechanical.assemblies != null) {
      for (entry in mechanical.assemblies) table.set(entry.id, entry);
    }
    final records = Map<String, SubassemblyRecord>();
    for (record in description.subassemblies) {
      if (records.exists(record.path)) throw 'Duplicate subassembly record "${record.path}"';
      records.set(record.path, record);
    }
    final root:LevelMechanical = {
      definitions: mechanical.definitions,
      occurrences: mechanical.occurrences,
      joints: mechanical.joints,
      couplings: mechanical.couplings ?? [],
      exposedConnectors: mechanical.exposedConnectors ?? []
    };
    readLevel(target, "", root, description.machine, table, records, registry);
  }

  static function readLevel(target:MachineAssembly,
      path:String,
      level:LevelMechanical,
      machine:MachineLevelRecord,
      table:Map<String, AssemblySubdefinition>,
      records:Map<String, SubassemblyRecord>,
      registry:ComponentRegistry):Void {
    if (machine == null || machine.designRequirements == null
      || machine.counterbalances == null) {
      throw "Missing machine design requirements or counterbalances: " + path;
    }
    final sources = Map<String, MemberRecord>();
    for (member in machine.members) {
      if (sources.exists(member.occurrence)) throw 'Duplicate member source "${member.occurrence}"';
      sources.set(member.occurrence, member);
    }
    final subassemblies = Map<String, AssemblySubdefinition>();
    for (occurrence in level.occurrences) {
      // The group path is optional: a record without one (an editor document's) leaves the member ungrouped.
      final groupPath:Null<String> = occurrence.groupPath;
      if (groupPath != null) target.memberGroups.set(occurrence.id, MachineAssembly.checkedGroup(groupPath));
      if (occurrence.assembly != null) {
        final entry = table.get(occurrence.assembly);
        final childPath = path == "" ? occurrence.id : path + "/" + occurrence.id;
        final record = records.get(childPath);
        if (entry == null || record == null || record.definition != entry.id) throw 'Missing subassembly "$childPath"';
        final child = MachineAssembly();
        readLevel(child,
          childPath,
          {
            definitions: entry.definitions,
            occurrences: entry.occurrences,
            joints: entry.joints,
            couplings: entry.couplings ?? [],
            exposedConnectors: entry.exposedConnectors ?? []
          },
          record.machine,
          table,
          records,
          registry);
        subassemblies.set(occurrence.id, entry);
        target.mechanical.addSubassembly({
          id: occurrence.id,
          assembly: child,
          pose: occurrence.initialPose
        });
        if (occurrence.includeFolder == false) target.groupIncludes.set(occurrence.id, true);
        target.changed();
        continue;
      }
      final member = sources.get(occurrence.id);
      if (member == null) throw 'Missing member source "${occurrence.id}"';
      final component = rebuildMember(member, registry);
      final definition = [for (entry in level.definitions) if (entry.id == occurrence.definition) entry][0];
      final hulls = definition.collisionHulls;
      if (hulls != null) {
        final collision = materia.machine.component.CollisionHullFacet.of(component);
        if (collision == null)
          component.attachFacet(materia.machine.component.CollisionHullFacet(hulls));
        else if (!sameHulls(collision.hulls,
          hulls)) {
          throw 'Collision hulls disagree with recipe for "${occurrence.id}"';
        }
      }
      target.addMember(occurrence.id, component, occurrence.initialPose);
      final memberGroup:Null<String> = occurrence.groupPath;
      if (memberGroup != null) target.assignGroup(occurrence.id, memberGroup);
    }
    for (connector in machine.memberConnectors) {
      target.addMemberConnector(connector.instanceId,
        connector.name,
        connector.frame);
    }
    // A joint end on a subassembly goes through the connector it exposes; follow it to the member.
    final resolve = (occurrence:String, connector:String) -> {
      final entry = subassemblies.get(occurrence);
      if (entry == null) return {instanceId: occurrence, connectorName: connector};
      final inner = exposedMember(entry, table, connector);
      return {instanceId: occurrence + "/" + inner.instanceId, connectorName: inner.connectorName};
    };
    for (joint in level.joints) {
      final parent = resolve(joint.parent, joint.parentConnector);
      final child = resolve(joint.child, joint.childConnector);
      if (joint.role == AssemblyJointRole.Tree) {
        target.addMateOnAxis(joint.id,
          joint.type,
          parent.instanceId,
          parent.connectorName,
          child.instanceId,
          child.connectorName,
          {axis: joint.axis, value: joint.defaultValue, limits: joint.limits});
      }
      else {
        target.addConstraintOnAxis(joint.id,
          joint.type,
          parent.instanceId,
          parent.connectorName,
          child.instanceId,
          child.connectorName,
          {axis: joint.axis, tolerance: joint.closureTolerance, limits: joint.limits});
      }
      if (joint.passive == true) target.setPassive(joint.id);
      if (joint.stop != null) target.setJointStop(joint.id, joint.stop);
    }
    for (coupling in level.couplings) {
      target.addCoupling(coupling.id,
        coupling.source,
        coupling.target,
        coupling.ratio,
        {
          offset: coupling.offset,
          efficiency: coupling.efficiency,
          stiffness: coupling.stiffness,
          backlash: coupling.backlash,
          drag: coupling.drag,
          assumed: coupling.assumed,
          assumptions: coupling.assumptions,
          dampingRatio: coupling.dampingRatio,
          stiffnessLaw: coupling.stiffnessLaw,
          calibration: coupling.calibration
        });
    }
    for (r in machine.designRequirements) target.addDesignRequirement(r);
    for (beltPath in machine.beltPaths) target.addBeltPath(beltPath);
    // A transmission whose coupling is gone goes too. The rest take their ratios from their parts as
    // they are now, not as they were saved; a change is reported.
    for (transmission in machine.transmissions) {
      if (target.mechanical.coupling(transmission.coupling)
        != null) {
        target.drives.transmissions.push(DriveSystem.copyTransmission(transmission,
          id -> id));
      }
    }
    target.changed();
    if (target.drives.transmissions.length > 0) {
      final flat = target.derived();
      for (transmission in target.drives.transmissions) {
        final saved = target.mechanical.coupling(transmission.coupling);
        if (saved == null) continue;
        final current = derivedCoupling(flat, saved);
        if (!sameNumbers(couplingValues(saved), couplingValues(current))
          || !sameSprings(saved.stiffnessLaw, current.stiffnessLaw)
          || !sameCalibration(saved.calibration, current.calibration)
          || !sameLabels(saved.assumed, current.assumed)) {
          target.diagnostics.warning("transmission.snapshot",
            transmission.coupling,
            'Transmission "${transmission.coupling}" changed; its current parts replace the stored coupling');
        }
      }
    }
    for (connection in machine.portConnections) {
      target.connectPorts(connection.id,
        connection.fromInstance,
        connection.fromPort,
        connection.toInstance,
        connection.toPort);
    }
    for (entry in machine.portExposures) target.exposePort(entry.name, entry.instanceId, entry.portName);
    // Motors too: their actuators follow the motor parts as they are now.
    for (motor in machine.motors) target.addMotorRecord(motor);
    for (cylinder in machine.cylinders) target.addCylinderRecord(cylinder);
    for (entry in machine.counterbalances) target.addCounterbalance(entry.id, entry.joint, entry.cylinder);
    for (sensor in machine.sensors) target.addSensorRecord(sensor);
    if (machine.switchSources != null) {
      for (source in machine.switchSources) target.bindSwitchSource(source.sensor, source.instanceId, source.portName);
    }
    for (contact in machine.switches) {
      target.addTripSwitch(contact.id,
        contact.joint,
        contact.part,
        {instanceId: contact.trigger, connectorName: contact.triggerConnector},
        contact.side,
        {
          role: contact.role,
          seed: contact.seed,
          driveJoint: contact.driveJoint,
          limitOnceReferenced: contact.limitOnceReferenced == true
        });
    }
    for (contact in machine.switches) {
      if (contact.homeAfter != null
        && contact.homeAfter.length > 0) {
        target.homeAfter(contact.joint,
          contact.homeAfter);
      }
    }
    // Encoders after the motors they read, whose actuators they point at.
    for (encoder in machine.encoders) target.addEncoderRecord(encoder);
    for (entry in machine.connectorExposures) target.exposeConnector(entry.name, entry.instanceId, entry.connectorName);
    for (entry in machine.bomExtras) {
      final mass:AssemblyBomMass = switch entry.mass {
        case SavedBomMass.Unknown:
          AssemblyBomMass.Unknown;
        case SavedBomMass.Point(kg, x, y, z):
          AssemblyBomMass.Point(kg, Vector(x, y, z));
        case SavedBomMass.Attached(kg, id, x, y, z):
          AssemblyBomMass.Attached(kg, id, Vector(x, y, z));
      };
      target.addBomItem(entry.item, entry.quantity, mass);
    }
  }

  static function couplingValues(coupling:AssemblyJointCoupling):Array<Null<Float>> return [
    coupling.ratio,
    coupling.offset,
    coupling.efficiency,
    coupling.stiffness,
    coupling.backlash,
    coupling.drag,
    coupling.dampingRatio
  ];

  /** The member path and connector behind exposed connector `name` of a table entry. */
  static function exposedMember(entry:AssemblySubdefinition, table:Map<String, AssemblySubdefinition>, name:String):{
    instanceId:String,
    connectorName:String
  } {
    if (entry.exposedConnectors != null) {
      for (exposed in entry.exposedConnectors) {
        if (exposed.name == name) {
          for (occurrence in entry.occurrences) {
            if (occurrence.id == exposed.occurrence && occurrence.assembly != null) {
              final nested = table.get(occurrence.assembly);
              if (nested == null) throw 'Missing nested definition "${occurrence.assembly}"';
              final inner = exposedMember(nested, table, exposed.connector);
              return {instanceId: exposed.occurrence + "/" + inner.instanceId, connectorName: inner.connectorName};
            }
          }
          return {instanceId: exposed.occurrence, connectorName: exposed.connector};
        }
      }
    }
    throw 'Subassembly "${entry.id}" exposes no connector "$name"';
  }

  static function canonicalize(definition:AssemblyDefinition):Void {
    definition.definitions.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (component in definition.definitions) {
      component.connectors.sort((a, b) -> std.Comparison.compare(a.name,
        b.name));
    }
    definition.occurrences.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    definition.joints.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    definition.couplings?.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    definition.exposedConnectors?.sort((a, b) -> std.Comparison.compare(a.name,
      b.name));
    if (definition.assemblies != null) {
      for (nested in definition.assemblies) {
        nested.definitions.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        for (component in nested.definitions)
          component.connectors.sort((a, b) -> std.Comparison.compare(a.name, b.name));
        nested.occurrences.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        nested.joints.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        nested.couplings?.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        nested.exposedConnectors?.sort((a, b) -> std.Comparison.compare(a.name,
          b.name));
      }
    }
  }

  /** Whether two connector lists hold the same connectors, compared one by one (lists are reference types). */
  static function sameConnectors(a:Array<materia.assembly.AssemblyRecord.AssemblyConnector>,
      b:Array<materia.assembly.AssemblyRecord.AssemblyConnector>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i].name != b[i].name || a[i].reference != b[i].reference
        || !Same.frame(a[i].frame, b[i].frame)) {
        return false;
      }
    }
    return true;
  }

  static function sameSprings(a:Null<Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>>,
      b:Null<Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>>):Bool {
    if (a == null || b == null) return a == null && b == null;
    return JsonWire.encode(a) == JsonWire.encode(b);
  }

  static function sameCalibration(a:Null<materia.assembly.BeltCalibration>,
      b:Null<materia.assembly.BeltCalibration>):Bool {
    if (a == null || b == null) return a == null && b == null;
    return JsonWire.encode(a) == JsonWire.encode(b);
  }

  static function sameNumbers(a:Array<Null<Float>>, b:Array<Null<Float>>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static function sameLabels(a:Null<Array<String>>, b:Null<Array<String>>):Bool {
    if (a == null || b == null) return a == null && b == null;
    return Same.strings(a, b);
  }

  /**
   * Whether two lists of hulls hold the same numbers. `Equality.equals` compares arrays that are not declared value types by
   * reference, so two equal lists of point arrays would never match; the numbers are compared one by one.
   */
  static function sameHulls(a:Null<Array<Array<Float>>>, b:Null<Array<Array<Float>>>):Bool {
    if (a == null || b == null) return a == null && b == null;
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i].length != b[i].length) return false;
      for (j in 0...a[i].length) {
        if (a[i][j] != b[i][j]) return false;
      }
    }
    return true;
  }
}
