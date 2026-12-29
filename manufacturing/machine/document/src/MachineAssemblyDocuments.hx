package materia.machine.document;

import materia.cad.parametric.AssemblyDocuments;
import materia.cad.parametric.Definition;
import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssemblyCodec;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorDescription;
import materia.machine.robotics.EndEffectorSet;
import materia.assembly.AssemblyDefinitionFlattener;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** What kind of MachineKit assembly a document holds, with the data its kind adds. */
@:wire enum MachineDocumentKind {
  @:id(1) Assembly;
  @:id(2) Effector(endEffector:EndEffectorRecord);
  @:id(3) EffectorSet(endEffector:EndEffectorRecord, changer:ChangerRecord, tools:Array<ChangerToolRecord>);
}

/**
 * The MachineKit side of an assembly document. Members and port connections are left out of the
 * stored copy: the document's instances and relationships hold them, so editing those edits the assembly.
 */
@:wire typedef MachineDocumentRecord = {
  @:id(1) var assembly:MachineAssemblyDescription;
  @:id(2) var kind:MachineDocumentKind;
}

/** One level of a description: its path from the root and its facts. */
private typedef DocumentLevel = {
  var path:String;
  var machine:MachineLevelRecord;
}

/** Stores mechanical data through CadKit and MachineKit facts beside it. */
class MachineAssemblyDocuments {
  public static inline final PORT_CONNECTION:String = "machinekit.port-connection";
  static inline final PREFIX:String = "machinekit.assembly.";

  public static function defineAssembly(document:Document, assembly:MachineAssembly):Element {
    final ownTransaction = !document.hasActiveTransaction();
    final transaction = ownTransaction ? document.beginTransaction() : null;
    try {
      final root = writeAssembly(document, assembly);
      transaction?.commit();
      return root;
    } catch (error:Exception) {
      transaction?.cancel();
      throw error;
    }
  }

  public static function describeDocument(assembly:MachineAssembly, ?live:ComponentRegistry):MachineDocumentRecord {
    final set = assembly as? EndEffectorSet;
    if (set != null) {
      final description = set.describeSet(live);
      return {
        assembly: description.base.assembly,
        kind: MachineDocumentKind.EffectorSet(description.base.endEffector, description.changer, description.tools)
      };
    }
    final effector = assembly as? EndEffector;
    if (effector != null) {
      final description = effector.describeEndEffector(live);
      return {assembly: description.assembly, kind: MachineDocumentKind.Effector(description.endEffector)};
    }
    return {assembly: MachineAssemblyCodec.describe(assembly, live), kind: MachineDocumentKind.Assembly};
  }

  static function writeAssembly(document:Document, assembly:MachineAssembly):Element {
    // The generated codec checks all members, including tools, before creating document objects.
    final registry = ComponentRegistry();
    final record:MachineDocumentRecord =
      switch JsonWire.decode<MachineDocumentRecord>(JsonWire.encode(describeDocument(assembly, registry))) {
        case Ok(copied): copied;
        case Err(error): throw WireFailure(error);
      };
    final description = record.assembly;
    MachineAssemblyCodec.encode(description);
    final tools = toolsOf(record.kind);
    for (tool in tools) MachineAssemblyCodec.encode(tool.tool.assembly);
    rebuild(record, registry);
    for (existing in document.allElements()) {
      if (propertyText(existing,
        "cadkit.assembly.kind") == "root" && propertyText(existing,
        "cadkit.assembly.id") == description.mechanical.id) {
        removeToolInstances(document,
          existing);
      }
    }
    final members = membersByPath(description);
    final recipes:Map<String, Definition> = [];
    final root = AssemblyDocuments.fromDefinition(document,
      description.mechanical, (scope, occurrence, component) -> {
        if (component == null) return null;
        final member = members.get(scope + occurrence.id);
        if (member == null) return null;
        return recipeDefinition(document, member, registry, recipes);
      });
    final stored:MachineDocumentRecord = {assembly: stripped(description), kind: switch record.kind {
      case EffectorSet(effector, changer, toolEntries):
        MachineDocumentKind.EffectorSet(effector, changer, [for (tool in toolEntries) {
          id: tool.id, tool: {
            assembly: stripped(tool.tool.assembly),
            endEffector: tool.tool.endEffector
          }
        }]);
      case kind:
        kind;
    }
    };
    root.setProperty(TypedProperty.text(PREFIX + "schemaVersion", '${MachineAssembly.SCHEMA_VERSION}'));
    root.setProperty(TypedProperty.text(PREFIX + "side", JsonWire.encode(stored)));
    final endpoints = Map<String, Element>();
    for (element in document.allElements()) {
      if (element.kind == "instance" && belongsToCadKit(element, root)) {
        final path = propertyText(element, "cadkit.assembly.path");
        if (path != null && members.exists(path)) {
          element.setProperty(TypedProperty.text(PREFIX + "occurrence", path));
          element.setProperty(TypedProperty.text("machinekit.occurrence", path));
          endpoints.set(path, element);
        }
      }
    }
    for (level in levels(description)) {
      for (connection in level.machine.portConnections) {
        writeConnection(document,
          connection,
          level.path,
          null,
          endpoints);
      }
    }
    for (tool in tools) {
      final toolEndpoints:Map<String, Element> = [];
      final flatTool = AssemblyDefinitionFlattener.flatten(tool.tool.assembly.mechanical);
      final toolMembers = membersByPath(tool.tool.assembly);
      for (path => value in toolMembers) {
        final member = value;
        final definition = recipeDefinition(document, member, registry, recipes);
        if (definition == null) throw 'Tool member "${tool.id}/$path" has no recipe';
        final instance = document.createInstance(tool.id + "/" + path, definition);
        for (occurrence in flatTool.occurrences) {
          if (occurrence.id
            == path) {
            instance.setPlacement(materia.cad.parametric.PlacementFrames.fromAssemblyFrame(occurrence.initialPose));
          }
        }
        instance.setProperty(TypedProperty.elementReference(PREFIX + "owner",
          ElementReference(document.id, root.id)));
        instance.setProperty(TypedProperty.text(PREFIX + "tool", tool.id));
        instance.setProperty(TypedProperty.text(PREFIX + "occurrence", path));
        instance.setProperty(TypedProperty.text("machinekit.occurrence", tool.id + "/" + path));
        toolEndpoints.set(path, instance);
      }
      for (level in levels(tool.tool.assembly)) {
        for (connection in level.machine.portConnections) {
          writeConnection(document,
            connection,
            level.path,
            tool.id,
            toolEndpoints);
        }
      }
    }
    return root;
  }

  static function writeConnection(document:Document,
      connection:PortConnectionRecord,
      level:String,
      tool:Null<String>,
      endpoints:Map<String, Element>):Void {
    final source = endpoints.get(join(level, connection.fromInstance));
    final target = endpoints.get(join(level, connection.toInstance));
    final scope = tool == null ? "" : '$tool/';
    if (source == null
      || target == null) {
      throw 'Port connection "$scope${join(level, connection.id)}" references a missing member';
    }
    final relationship = document.createRelationship(PORT_CONNECTION,
      ElementReference(document.id, source.id),
      ElementReference(document.id, target.id));
    if (tool != null) put(relationship, "tool", tool);
    if (level != "") put(relationship, "level", level);
    put(relationship, "id", connection.id);
    put(relationship, "fromPort", connection.fromPort);
    put(relationship, "toPort", connection.toPort);
  }

  static function toolsOf(kind:MachineDocumentKind):Array<ChangerToolRecord> return switch kind {
    case EffectorSet(_, _, tools):
      tools;
    case _:
      [];
  };

  static function stripMachineLevel(machine:MachineLevelRecord):MachineLevelRecord return {
    members: [],
    memberConnectors: machine.memberConnectors,
    connectorExposures: machine.connectorExposures,
    portConnections: [],
    portExposures: machine.portExposures,
    transmissions: machine.transmissions,
    beltPaths: machine.beltPaths,
    motors: machine.motors,
    encoders: machine.encoders,
    bomExtras: machine.bomExtras,
    cylinders: machine.cylinders,
    sensors: machine.sensors,
    switches: machine.switches,
    designRequirements: machine.designRequirements,
    counterbalances: machine.counterbalances,
    switchSources: machine.switchSources
  };

  /** A copy with no members or port connections; the document holds those. */
  static function stripped(description:MachineAssemblyDescription):MachineAssemblyDescription {
    final copy:MachineAssemblyDescription =
      switch JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(description)) {
        case Ok(copied): copied;
        case Err(error): throw WireFailure(error);
      };
    return {
      schemaVersion: copy.schemaVersion,
      mechanical: copy.mechanical,
      machine: stripMachineLevel(copy.machine),
      subassemblies: [for (record in copy.subassemblies) {
        path: record.path,
        definition: record.definition,
        machine: stripMachineLevel(record.machine)
      }]
    };
  }

  static function levels(description:MachineAssemblyDescription):Array<DocumentLevel> {
    final result:Array<DocumentLevel> = [{path: "", machine: description.machine}];
    for (record in description.subassemblies) result.push({path: record.path, machine: record.machine});
    return result;
  }

  static function membersByPath(description:MachineAssemblyDescription):Map<String, MemberRecord> {
    final result = Map<String, MemberRecord>();
    for (level in levels(description)) {
      for (member in level.machine.members) {
        result.set(join(level.path,
          member.occurrence),
          member);
      }
    }
    return result;
  }

  /** Each member path of the nested definition, with the level that owns it and its local name. */
  static function memberLevels(description:MachineAssemblyDescription):Map<String, {level:String, local:String}> {
    final result = Map<String, {level:String, local:String}>();
    final table = Map<String, materia.assembly.AssemblyDefinition.AssemblySubdefinition>();
    final mechanical = description.mechanical;
    if (mechanical.assemblies != null) {
      for (entry in mechanical.assemblies) table.set(entry.id, entry);
    }
    walkMembers(mechanical.occurrences, "", table, result);
    return result;
  }

  static function walkMembers(occurrences:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence>,
      level:String,
      table:Map<String, materia.assembly.AssemblyDefinition.AssemblySubdefinition>,
      result:Map<String, {level:String, local:String}>):Void for (occurrence in occurrences) {
    final path = join(level, occurrence.id);
    if (occurrence.assembly == null) {
      result.set(path, {level: level, local: occurrence.id});
    }
    else {
      final entry = table.get(occurrence.assembly);
      if (entry == null) throw 'Unknown nested assembly "${occurrence.assembly}"';
      walkMembers(entry.occurrences, path, table, result);
    }
  }

  static function join(level:String, id:String):String return level == "" ? id : level + "/" + id;

  static function removeToolInstances(document:Document, root:Element):Void {
    final owned = [for (element in document.allElements()) if (belongsToMachineKit(element, root)) element];
    final ids:Map<String, Bool> = [];
    for (element in owned) ids.set(element.id.value, true);
    for (relationship in document.allRelationships()) {
      if (ids.exists(relationship.source.elementId.value)
        || ids.exists(relationship.target.elementId.value)) {
        document.removeRelationship(relationship.id);
      }
    }
    for (element in owned) document.removeElement(element.id);
  }

  static function recipeDefinition(document:Document,
      member:MemberRecord,
      registry:ComponentRegistry,
      cache:Map<String, Definition>):Null<Definition> {
    var type:ComponentType;
    final values = materia.machine.component.ComponentValues();
    switch member.source {
      case Code(_):
        return null;
      case Typed(id, saved):
        type = registry.byId(id);
        for (entry in saved) values.set(entry.name, MachineAssemblyCodec.componentValue(entry.value));
    }
    final key = type.key(values);
    var definition = cache.get(key);
    if (definition == null) {
      definition = MachineKitDocuments.define(document, type, values);
      cache.set(key, definition);
    }
    return definition;
  }

  static function propertyText(element:Element, name:String):Null<String> {
    final property = element.property(name);
    return property?.value?.asString();
  }

  static function belongsToCadKit(element:Element, root:Element):Bool {
    final owner = element.property("cadkit.assembly.owner");
    if (owner == null || owner.type != TypedProperty.TypeElementReference) return false;
    final reference = owner.value.asReference();
    return reference.documentId == root.document.id.value && reference.targetId == root.id.value;
  }

  static function belongsToMachineKit(element:Element, root:Element):Bool {
    final owner = element.property(PREFIX + "owner");
    if (owner == null || owner.type != TypedProperty.TypeElementReference) return false;
    final reference = owner.value.asReference();
    return reference.documentId == root.document.id.value && reference.targetId == root.id.value;
  }

  static function memberRecord(element:InstanceElement, local:String, live:Null<ComponentRegistry>):MemberRecord {
    final component = MachineKitRecipes.component(element);
    final type = component.componentType();
    if (type == null) throw 'Saved member "$local" has no recipe';
    live?.include(type);
    return {occurrence: local, source: MachineAssemblyCodec.memberSource(component)};
  }

  /** The document's assembly as data, with members and port connections read from the document. */
  public static function describeAssembly(root:Element, ?live:ComponentRegistry):MachineDocumentRecord {
    final version = propertyText(root, PREFIX + "schemaVersion");
    if (version != '${MachineAssembly.SCHEMA_VERSION}')
      throw 'schema v$version is unsupported; expected v${MachineAssembly.SCHEMA_VERSION}';
    final property = root.property(PREFIX + "side");
    if (property == null) throw "Assembly document has no MachineKit side record";
    final savedText = property.value.asString();
    final saved:MachineDocumentRecord = switch JsonWire.decode<MachineDocumentRecord>(savedText) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final description:MachineAssemblyDescription = {
      schemaVersion: saved.assembly.schemaVersion,
      mechanical: AssemblyDocuments.toDefinition(root),
      machine: saved.assembly.machine,
      subassemblies: saved.assembly.subassemblies
    };
    final record:MachineDocumentRecord = {assembly: description, kind: saved.kind};
    final owners = memberLevels(description);
    final levelByPath = Map<String, MachineLevelRecord>();
    for (level in levels(description)) levelByPath.set(level.path, level.machine);
    final tools = Map<String, MachineAssemblyDescription>();
    for (tool in toolsOf(record.kind)) tools.set(tool.id, tool.tool.assembly);
    final toolOwners = Map<String, Map<String, {level:String, local:String}>>();
    final toolLevels = Map<String, Map<String, MachineLevelRecord>>();
    for (id => value in tools) {
      final tool = value;
      toolOwners.set(id, memberLevels(tool));
      final byPath = Map<String, MachineLevelRecord>();
      for (level in levels(tool)) byPath.set(level.path, level.machine);
      toolLevels.set(id, byPath);
    }
    final endpoints = Map<String, String>();
    final toolEndpoints:Map<String, {tool:String, occurrence:String}> = [];
    for (element in root.document.allElements()) {
      final path = propertyText(element, PREFIX + "occurrence");
      if (path == null) continue;
      final toolId = propertyText(element, PREFIX + "tool");
      if (toolId != null && belongsToMachineKit(element, root)) {
        final ownersOfTool = toolOwners.get(toolId);
        final levelsOfTool = toolLevels.get(toolId);
        final owner = ownersOfTool?.get(path);
        if (owner == null || levelsOfTool == null) throw 'Tool instance "$toolId/$path" is not a tool member';
        toolEndpoints.set(element.id.value, {tool: toolId, occurrence: path});
        final toolInstance = element as? InstanceElement
          ?? throw Exception('Expected InstanceElement for tool occurrence "$path"');
        requireLevel(levelsOfTool,
          owner.level).members.push(memberRecord(toolInstance, owner.local, live));
        continue;
      }
      if (!belongsToCadKit(element, root)) continue;
      final owner = owners.get(path);
      if (owner == null) throw 'Instance "$path" is not an assembly member';
      endpoints.set(element.id.value, path);
      final memberInstance = element as? InstanceElement
        ?? throw Exception('Expected InstanceElement for occurrence "$path"');
      requireLevel(levelByPath,
        owner.level).members.push(memberRecord(memberInstance, owner.local, live));
    }
    for (relationship in root.document.allRelationships()) {
      if (relationship.typeName == PORT_CONNECTION) {
        var level = propertyTextRelationship(relationship, "level");
        if (level == null) level = "";
        final toolId = propertyTextRelationship(relationship, "tool");
        var from:Null<String>;
        var to:Null<String>;
        var target:Null<MachineLevelRecord>;
        if (toolId != null) {
          final fromTool = toolEndpoints.get(relationship.source.elementId.value);
          final toTool = toolEndpoints.get(relationship.target.elementId.value);
          if (fromTool == null || toTool == null) continue;
          if (fromTool.tool != toolId
            || toTool.tool != toolId) {
            throw 'Tool port connection crosses tool scopes: "$toolId"';
          }
          from = fromTool.occurrence;
          to = toTool.occurrence;
          final levelsOfTool = toolLevels.get(toolId);
          target = levelsOfTool?.get(level);
        } else {
          from = endpoints.get(relationship.source.elementId.value);
          to = endpoints.get(relationship.target.elementId.value);
          if (from == null && to == null) continue;
          if (from == null || to == null) throw "Port connection crosses assembly documents";
          target = levelByPath.get(level);
        }
        if (target == null) throw 'Port connection names unknown level "$level"';
        final prefix = level == "" ? "" : level + "/";
        if (!from.startsWith(prefix) || !to.startsWith(prefix)) throw 'Port connection leaves its level "$level"';
        target.portConnections.push({
          id: read(relationship, "id"),
          fromInstance: from.removePrefix(prefix),
          fromPort: read(relationship, "fromPort"),
          toInstance: to.removePrefix(prefix),
          toPort: read(relationship, "toPort")
        });
      }
    }
    for (tool in tools) sortLevels(tool);
    sortLevels(description);
    return record;
  }

  static function requireLevel(levels:Map<String, MachineLevelRecord>, path:String):MachineLevelRecord {
    final level = levels.get(path);
    if (level == null) throw 'Unknown assembly level "$path"';
    return level;
  }

  static function sortLevels(description:MachineAssemblyDescription):Void for (level in levels(description)) {
    level.machine.members.sort((a, b) -> std.Comparison.compare(a.occurrence, b.occurrence));
    level.machine.portConnections.sort((a, b) -> std.Comparison.compare(a.id, b.id));
  }

  public static function rebuildAssembly(root:Element,
      ?registry:ComponentRegistry):MachineAssembly {
    final live = ComponentRegistry();
    final record = describeAssembly(root, live);
    if (registry != null) {
      for (type in live.all()) {
        if (registry.byId(type.id) != type)
          throw 'Component registry differs from document binding for "${type.id}"';
      }
    }
    return rebuild(record, live);
  }

  static function rebuild(record:MachineDocumentRecord,
      ?registry:ComponentRegistry):MachineAssembly return switch record.kind {
        case Assembly:
          MachineAssembly.fromDescription(record.assembly, registry);
        case Effector(effector):
          EndEffector.fromDescription({assembly: record.assembly, endEffector: effector}, registry);
        case EffectorSet(effector, changer, tools):
          EndEffectorSet.fromDescription({
            base: {assembly: record.assembly, endEffector: effector},
            changer: changer,
            tools: tools
          },
            registry);
      };

  static function put(relationship:materia.cad.parametric.Relationship,
      name:String, value:String):Void relationship.setProperty(TypedProperty.text(PREFIX + name,
    value));

  static function read(relationship:materia.cad.parametric.Relationship, name:String):String {
    final property = relationship.property(PREFIX + name);
    if (property == null) throw 'Port connection is missing "$name"';
    return property.value.asString();
  }

  static function propertyTextRelationship(relationship:materia.cad.parametric.Relationship, name:String):Null<String> {
    final property = relationship.property(PREFIX + name);
    return property?.value?.asString();
  }
}
