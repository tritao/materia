package materia.hxon;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointCoordinate;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyRootPose;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.hxon.AssemblyHxonSchema.HxonAssembly;
import materia.hxon.AssemblyHxonSchema.HxonAssemblyCoupling;
import materia.hxon.AssemblyHxonSchema.HxonAssemblyJoint;
import materia.hxon.AssemblyHxonSchema.HxonAssemblyMate;
import materia.hxon.AssemblyHxonSchema.HxonAssemblyOccurrence;
import materia.hxon.AssemblyHxonSchema.HxonAssemblyState;
import spatialkit.LengthUnit;
import spatialkit.Millimetres;
import spatialkit.Radians;
import std.document.Block;
import std.document.Document;
import std.document.Field;
import std.document.Problem;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.json.Json;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxonDocument;
import std.schema.HxonPath;
import std.schema.Quantity;
import std.schema.Schema;
import std.wire.JsonWire;

/** Authored component metadata alongside the compiled `AssemblyComponentDefinition`. */
typedef AssemblyComponentMetadata = {
  final id:String;
  final partSource:Null<String>;
  final material:Null<String>;
}

/** Authored assembly metadata compiled from an `.assembly.hxon` header. */
typedef AssemblyHxonMetadata = {
  final description:Null<String>;
  final author:Null<String>;
  final components:Map<String, AssemblyComponentMetadata>;
}

private typedef CompileOutput = {
  final definition:AssemblyDefinition;
  final state:AssemblyStateRecord;
  final metadata:AssemblyHxonMetadata;
}

/** A field of a block as source text; null leaves the field out, for its default. */
private typedef FieldText = {
  final name:String;
  final text:Null<String>;
}

/**
 * Writes the differences between two definitions into HXON source. Only the fields that differ are touched, so the comments
 * and formulas of everything else stay.
 */
private class AssemblyRewrite {
  /** Poses this close are the same, so that solving mates does not write rounding over a formula. */
  static inline final POSE_TOLERANCE = 1e-9;

  /** The path of every block: two blocks cannot share one. */
  final paths:Map<String, Bool> = [];
  var lastId = 1000;

  public function new(var document:Document, final mmPerUnit:Float) {
    final pending = document.roots.copy();
    while (true) {
      final block = pending.pop();
      if (block == null) break;
      paths.set(HxonPath.blockPath(block), true);
      for (child in block.children) pending.push(child);
    }
  }

  /** The source of `data`, which compiled to `before`, changed to compile to `after`. */
  public function apply(data:HxonAssembly, before:AssemblyDefinition, after:AssemblyDefinition):Result<String, String> {
    for (component in after.definitions) {
      final old = before.definitions.find(item -> item.id == component.id);
      if (old == null) {
        try insert(document.roots[0], "component", component.id, "id", component.id,
          [{name: "robot_flange_connector", text: optional(component.robotFlangeConnector)}]);
      }
      if (old == component) continue;
      final source = data.component.find(item -> (item.id ?? nameOf(item.header)) == component.id);
      for (connector in component.connectors) {
        final was = old?.connectors?.find(item -> item.name == connector.name);
        final fields = connectorFields(connector, was?.frame);
        if (was != null) {
          final block = source?.connector?.find(item -> (item.name ?? nameOf(item.header)) == connector.name);
          try update(block?.header?.id, 'connector "${connector.name}"', connectorFields(was), fields);
        } else {
          final parent = old == null ? document.roots[0].children[document.roots[0].children.length - 1]
            : try editable(source?.header?.id, 'component "${component.id}"');
          try insert(parent, "connector", component.id + " " + connector.name, "name", connector.name, fields);
        }
      }
    }

    final placed = data.occurrence.copy();
    for (group in data.group) {
      for (item in group.occurrence) placed.push(item);
    }
    for (item in after.occurrences) {
      final old = before.occurrences.find(other -> other.id == item.id);
      if (old == item) continue;
      final fields = occurrenceFields(item, old?.initialPose);
      if (old == null) {
        try insert(document.roots[0], "occurrence", item.id, "id", item.id, fields);
      } else {
        final source = placed.find(other -> (other.id ?? nameOf(other.header)) == item.id);
        try update(source?.header?.id, 'occurrence "${item.id}"', occurrenceFields(old), fields);
      }
    }

    // Solving mates can also move a joint's default value.
    for (joint in after.joints) {
      final old = before.joints.find(item -> item.id == joint.id);
      if (old == null || (old.defaultValue - joint.defaultValue).abs() < POSE_TOLERANCE) continue;
      final block = try editable(data.joint.find(item -> (item.id ?? nameOf(item.header)) == joint.id)?.header?.id,
        'joint "${joint.id}"');
      final value = joint.type == AssemblyJointType.Prismatic ? millimetres(joint.defaultValue)
        : '${joint.defaultValue}rad';
      document = try checked(document.setField(block, "default_value", value));
    }

    final mates = after.mates ?? [];
    function sourceOf(id:String):Null<String>
      return data.mate.find(item -> (item.id ?? nameOf(item.header)) == id)?.header?.id;
    for (old in before.mates ?? []) {
      if (!mates.exists(item -> item.id == old.id)) {
        final block = try editable(sourceOf(old.id), 'mate "${old.id}"');
        document = try checked(document.restructure([Delete(block)], HxonPath.blockPath));
      }
    }
    for (mate in mates) {
      final old = (before.mates ?? []).find(item -> item.id == mate.id);
      if (old == mate) continue;
      if (old == null) {
        try insert(document.roots[0], "mate", mate.id, "id", mate.id, mateFields(mate));
      } else {
        try update(sourceOf(mate.id), 'mate "${mate.id}"', mateFields(old), mateFields(mate));
      }
    }
    return Ok(document.source);
  }

  /** Sets, or leaves out, the fields of block `id` whose text is not what it was. Both lists name the same fields. */
  function update(id:Null<String>, what:String, before:Array<FieldText>,
      after:Array<FieldText>):Result<Void, String> {
    for (index => field in after) {
      if (before[index].text == field.text) continue;
      final text = field.text;
      if (text == null) try leaveOut(id, what, field.name);
      else document = try checked(document.setField(try editable(id, what), field.name, text));
      // The quaternion says the whole rotation, so angles beside it would only mislead.
      if (field.name == "quaternion") {
        for (angle in ["rx", "ry", "rz"]) try leaveOut(id, what, angle);
      }
    }
    return Ok();
  }

  function leaveOut(id:Null<String>, what:String, name:String):Result<Void, String> {
    final field = (try editable(id, what)).field(name);
    if (field != null) document = try checked(document.removeField(field));
    return Ok();
  }

  /** Adds a block whose field `key` names what it holds, under a label no other block's path has. */
  function insert(parent:Block, kind:String, name:String, key:String, value:String,
      fields:Array<FieldText>):Result<Void, String> {
    var label = name;
    var copy = 1;
    while (paths.exists(kind + "." + HxonPath.slug(label))) label = '$name ${++copy}';
    paths.set(kind + "." + HxonPath.slug(label), true);
    do lastId++ while (document.byId('$lastId') != null);
    final lines = ['  $key = ${quote(value)}'];
    for (field in fields) {
      if (field.text != null) lines.push('  ${field.name} = ${field.text}');
    }
    final source = '$kind ${quote(label)} #$lastId {\n${lines.join("\n")}\n}';
    document = try checked(document.restructure([Insert(parent, source)], HxonPath.blockPath));
    return Ok();
  }

  function editable(id:Null<String>, what:String):Result<Block, String> {
    final block = id == null ? null : document.byId(id);
    return block == null ? Err('The source block of $what needs a #id to be edited') : Ok(block);
  }

  function checked(edited:Result<Document, Problem>):Result<Document, String>
    return edited.mapErr(problem -> problem.describe(document.source));

  function connectorFields(connector:AssemblyConnector, ?was:AssemblyFrame):Array<FieldText>
    return poseFields(connector.frame, was).concat([{name: "reference", text: optional(connector.reference)}]);

  function occurrenceFields(item:AssemblyComponentOccurrence, ?was:AssemblyFrame):Array<FieldText> {
    final fields:Array<FieldText> = [
      {name: "component", text: quote(item.definition)},
      {name: "grounded", text: item.grounded == null ? null : '${item.grounded}'},
      {name: "visible", text: item.visible == null ? null : '${item.visible}'},
      {name: "group_path", text: optional(item.groupPath)}
    ];
    return fields.concat(poseFields(item.initialPose, was));
  }

  /** A pose as fields, written as `was` when it is as good as there. */
  function poseFields(pose:AssemblyFrame, ?was:AssemblyFrame):Array<FieldText> {
    final frame = was != null && near(was, pose) ? was : pose;
    final turned = frame.qx != 0 || frame.qy != 0 || frame.qz != 0;
    function length(value:Float):Null<String> return value == 0 ? null : millimetres(value);
    return [
      {name: "x", text: length(frame.x)},
      {name: "y", text: length(frame.y)},
      {name: "z", text: length(frame.z)},
      {name: "quaternion", text: turned ? '[${frame.qx}, ${frame.qy}, ${frame.qz}, ${frame.qw}]' : null}
    ];
  }

  function mateFields(mate:AssemblyMate):Array<FieldText> {
    final axis = mate.axis;
    final value = mate.value;
    final offset = mate.kind == AssemblyMateKind.Distance || mate.kind == AssemblyMateKind.Planar;
    return [
      {name: "kind", text: quote(mate.kind)},
      {name: "first", text: quote(mate.first)},
      {name: "first_connector", text: quote(mate.firstConnector)},
      {name: "second", text: quote(mate.second)},
      {name: "second_connector", text: quote(mate.secondConnector)},
      {name: "axis", text: axis.x == 0 && axis.y == 0 && axis.z == 1 ? null : '[${axis.x}, ${axis.y}, ${axis.z}]'},
      {name: "offset", text: offset && value != null ? millimetres(value) : null},
      {name: "angle", text: mate.kind == AssemblyMateKind.Angle && value != null ? '${value}rad' : null}
    ];
  }

  function millimetres(value:Float):String return '${value * mmPerUnit}mm';

  static function near(a:AssemblyFrame, b:AssemblyFrame):Bool return (a.x - b.x).abs() < POSE_TOLERANCE
    && (a.y - b.y).abs() < POSE_TOLERANCE && (a.z - b.z).abs() < POSE_TOLERANCE
    && (a.qx - b.qx).abs() < POSE_TOLERANCE && (a.qy - b.qy).abs() < POSE_TOLERANCE
    && (a.qz - b.qz).abs() < POSE_TOLERANCE && (a.qw - b.qw).abs() < POSE_TOLERANCE;

  static function quote(text:String):String return Json.print(Text(text));

  static function optional(text:Null<String>):Null<String> return text == null ? null : quote(text);

  static function nameOf(header:BlockHeader):String return header.labels[0] ?? header.id ?? header.kind;
}

/** Bound `.assembly.hxon` document compiled to validated `AssemblyDefinition` + `AssemblyStateRecord` with lossless editing. */
class AssemblyHxon {
  public final definition:AssemblyDefinition;
  public final state:AssemblyStateRecord;
  public final metadata:AssemblyHxonMetadata;

  function new(public final document:HxonDocument<HxonAssembly>, compiled:CompileOutput) {
    this.definition = compiled.definition;
    this.state = compiled.state;
    this.metadata = compiled.metadata;
  }

  public var binding:Binding<HxonAssembly> {
    get return document.binding;
  }

  public var source:String {
    get return document.source;
  }

  public var data:HxonAssembly {
    get return document.value;
  }

  /** Parse an `.assembly.hxon` source string and compile it to validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<AssemblyHxon, String> {
    final resolvedContext = context ?? Units.metricMm();
    final doc = schema == null
      ? try AssemblyHxonSchema.open(source, resolvedContext)
      : try HxonDocument.open<HxonAssembly>(source, schema, resolvedContext);
    return fromDocument(doc);
  }

  /** Compile an already-bound `HxonDocument<HxonAssembly>` into validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function fromDocument(document:HxonDocument<HxonAssembly>):Result<AssemblyHxon, String> {
    final compiled = try compile(document.value);
    return Ok(AssemblyHxon(document, compiled));
  }

  /** Load an `.assembly.hxon` file from disk and compile it to validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<AssemblyHxon, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  /** Look up an authored HXON block by its `#id`. */
  public function blockById(id:String):Null<Block> return document.blockById(id);

  /** Apply lossless literal field edits via `HxonDocument.edit` and recompile the assembly. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<AssemblyHxon, String> {
    return fromDocument(try document.edit(changes));
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<AssemblyHxon, String> {
    return fromDocument(try document.editField(blockId, fieldName, value));
  }

  /** Losslessly insert or replace a field expression via `HxonDocument.setField` and recompile. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.setField(blockId, fieldName, expressionText, replace));
  }

  /** Losslessly remove an optional field assignment via `HxonDocument.removeField` and recompile. */
  public function removeField(blockId:String, fieldName:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.removeField(blockId, fieldName));
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the assembly. */
  public function restructure(changes:Array<StructureEdit>):Result<AssemblyHxon, String> {
    return fromDocument(try document.restructure(changes));
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.renameBlock(blockId, newLabel));
  }

  /** Move a block (such as an occurrence between groups or a connector between components) losslessly. */
  public function moveBlock(blockId:String, targetParentId:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.moveBlock(blockId, targetParentId));
  }

  /** Insert a child block fragment into `parentBlockId` losslessly and recompile. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.insertBlock(parentBlockId, blockSource));
  }

  /** Delete an unreferenced block losslessly and recompile. */
  public function deleteBlock(blockId:String):Result<AssemblyHxon, String> {
    return fromDocument(try document.deleteBlock(blockId));
  }

  /**
   * The assembly changed to `next`, whose components, connectors, occurrences, mates and joint defaults may differ. Only the fields that
   * differ change in the source. `Err` for a difference this does not write, such as a joint's changed limits.
   */
  public function withDefinition(next:AssemblyDefinition):Result<AssemblyHxon, String> {
    final mmPerUnit = LengthUnit.metresPerUnit(data.length_unit) * 1000.0;
    final source = try AssemblyRewrite(document.document, mmPerUnit).apply(data, definition, next);
    final changed = try fromDocument(try document.rebindSource(source));
    return structure(changed.definition) == structure(next) ? Ok(changed)
      : Err("The change cannot be written to the assembly's HXON source");
  }

  /**
   * New HXON source for an assembly of components, occurrences and mates. `Err` when it has more than those, such as joints
   * or nested assemblies.
   */
  public static function ofDefinition(definition:AssemblyDefinition):Result<AssemblyHxon, String> {
    final unit = definition.lengthUnit ?? "mm";
    final blank = try AssemblyHxonSchema.open('assembly ${Json.print(Text(definition.id))} #a001 {\n'
      + '  version = ${AssemblyDefinitionCodec.VERSION}\n  length_unit = ${Json.print(Text(unit))}\n}\n',
      Units.metricMm());
    final empty = definition with {definitions: [], occurrences: [], mates: null};
    final source = try AssemblyRewrite(blank.document, LengthUnit.metresPerUnit(unit) * 1000.0)
      .apply(blank.value, empty, definition);
    final written = try fromDocument(try blank.rebindSource(source));
    return structure(written.definition) == structure(definition) ? Ok(written)
      : Err("The assembly has more than components, occurrences and mates, so it has no HXON source");
  }

  /** `definition` as text without what is measured, in no particular order: what a rewritten source must keep. */
  static function structure(definition:AssemblyDefinition):String {
    final still = AssemblyFrame(0, 0, 0, 0, 0, 0, 1);
    final up = AssemblyVector(0, 0, 1);
    final definitions = [for (item in definition.definitions) item with {
      connectors: [for (connector in item.connectors) connector with {frame: still}]
    }];
    final occurrences = [for (item in definition.occurrences) item with {initialPose: still}];
    final mates = [for (mate in definition.mates ?? []) mate with {axis: up, value: null}];
    definitions.sort((a, b) -> a.id < b.id ? -1 : 1);
    occurrences.sort((a, b) -> a.id < b.id ? -1 : 1);
    mates.sort((a, b) -> a.id < b.id ? -1 : 1);
    final couplings = definition.couplings ?? [];
    return JsonWire.encode(definition with {
      lengthUnit: definition.lengthUnit ?? "mm",
      definitions: definitions,
      occurrences: occurrences,
      joints: [for (joint in definition.joints) joint with {defaultValue: 0}],
      mates: mates.length == 0 ? null : mates,
      couplings: couplings.length == 0 ? null : couplings
    });
  }

  static function compile(doc:HxonAssembly):Result<CompileOutput, String> {
    if (doc.version != AssemblyDefinitionCodec.VERSION)
      return Err('assembly schema v${doc.version} is unsupported; expected v${AssemblyDefinitionCodec.VERSION}');
    if (doc.state.length > 1)
      return Err('assembly "${labelOf(doc.header)}" expects at most one state block, got ${doc.state.length}');

    final assemblyId = labelOf(doc.header);
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(doc.length_unit);
    } catch (error:Exception) {
      return Err('assembly "$assemblyId" invalid length_unit "${doc.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;

    final definitions:Array<AssemblyComponentDefinition> = [];
    final componentLookup = Map<String, String>();
    final componentMeta = Map<String, AssemblyComponentMetadata>();
    for (comp in doc.component) {
      final compId = comp.id ?? labelOf(comp.header);
      final connectors:Array<AssemblyConnector> = [];
      for (conn in comp.connector) {
        final frame = compileFrame({
          x: conn.x,
          y: conn.y,
          z: conn.z,
          rx: conn.rx,
          ry: conn.ry,
          rz: conn.rz,
          quaternion: conn.quaternion
        }, mmPerUnit, 'connector "${labelOf(conn.header)}"')?;
        final compiledConn:AssemblyConnector = conn.reference != null ? {
          name: conn.name ?? labelOf(conn.header),
          frame: frame,
          reference: conn.reference
        } : {
          name: conn.name ?? labelOf(conn.header),
          frame: frame
        };
        connectors.push(compiledConn);
      }
      final compiledComp:AssemblyComponentDefinition = comp.robot_flange_connector != null ? {
        id: compId,
        connectors: connectors,
        robotFlangeConnector: comp.robot_flange_connector
      } : {
        id: compId,
        connectors: connectors
      };
      definitions.push(compiledComp);
      indexName(componentLookup, comp.header, compId);
      componentMeta.set(compId, {
        id: compId,
        partSource: comp.part_source,
        material: comp.material
      });
    }

    final occurrences:Array<AssemblyComponentOccurrence> = [];
    final occurrenceLookup = Map<String, String>();
    for (occ in doc.occurrence) {
      switch compileOccurrence(occ, null, componentLookup, occurrenceLookup, mmPerUnit) {
        case Ok(compiledOcc): occurrences.push(compiledOcc);
        case Err(error): return Err(error);
      }
    }
    for (group in doc.group) {
      final groupPath = group.path ?? labelOf(group.header);
      for (occ in group.occurrence) {
        switch compileOccurrence(occ, groupPath, componentLookup, occurrenceLookup, mmPerUnit) {
          case Ok(compiledOcc): occurrences.push(compiledOcc);
          case Err(error): return Err(error);
        }
      }
    }

    final joints:Array<KinematicJoint> = [];
    final jointLookup = Map<String, String>();
    final jointTypesById = Map<String, AssemblyJointType>();
    for (jointData in doc.joint) {
      switch compileJoint(jointData, occurrenceLookup, mmPerUnit) {
        case Ok(compiledJoint):
          joints.push(compiledJoint);
          indexName(jointLookup, jointData.header, compiledJoint.id);
          jointTypesById.set(compiledJoint.id, compiledJoint.type);
        case Err(error):
          return Err(error);
      }
    }

    final mates:Array<AssemblyMate> = [];
    for (mateData in doc.mate) {
      switch compileMate(mateData, occurrenceLookup, mmPerUnit) {
        case Ok(compiledMate): mates.push(compiledMate);
        case Err(error): return Err(error);
      }
    }

    final couplings:Array<AssemblyJointCoupling> = [];
    for (couplingData in doc.coupling) {
      switch compileCoupling(couplingData, jointLookup) {
        case Ok(compiledCoupling): couplings.push(compiledCoupling);
        case Err(error): return Err(error);
      }
    }

    final definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: assemblyId,
      lengthUnit: doc.length_unit,
      definitions: definitions,
      occurrences: occurrences,
      joints: joints,
      mates: mates.length > 0 ? mates : null,
      couplings: couplings.length > 0 ? couplings : null
    };

    final state = compileState(assemblyId,
      doc.state.length == 1 ? doc.state[0] : null,
      jointLookup,
      jointTypesById,
      occurrenceLookup,
      mmPerUnit)?;

    try {
      AssemblyDefinitionCodec.validate(definition);
      AssemblyDefinitionCodec.validateState(definition, state);
    } catch (error:Exception) {
      return Err(error.message);
    }

    return Ok({
      definition: definition,
      state: state,
      metadata: {
        description: doc.description,
        author: doc.author,
        components: componentMeta
      }
    });
  }

  static function compileOccurrence(occ:HxonAssemblyOccurrence,
      inheritedGroup:Null<String>,
      componentLookup:Map<String, String>,
      occurrenceLookup:Map<String, String>,
      mmPerUnit:Float):Result<AssemblyComponentOccurrence, String> {
    final occId = occ.id ?? labelOf(occ.header);
    final compId = resolveName(componentLookup, occ.component);
    if (compId == null) return Err('occurrence "$occId" references unknown component "${occ.component}"');
    final pose = compileFrame({
      x: occ.x,
      y: occ.y,
      z: occ.z,
      rx: occ.rx,
      ry: occ.ry,
      rz: occ.rz,
      quaternion: occ.quaternion
    }, mmPerUnit, 'occurrence "$occId"')?;
    final resolvedGroup = occ.group_path ?? inheritedGroup;
    final compiled:AssemblyComponentOccurrence = {
      id: occId,
      definition: compId,
      initialPose: pose,
      grounded: occ.grounded,
      visible: occ.visible,
      groupPath: resolvedGroup
    };
    indexName(occurrenceLookup, occ.header, occId);
    return Ok(compiled);
  }

  static function compileMate(mate:HxonAssemblyMate,
      occurrenceLookup:Map<String, String>,
      mmPerUnit:Float):Result<AssemblyMate, String> {
    final mateId = mate.id ?? labelOf(mate.header);
    final first = resolveName(occurrenceLookup, mate.first);
    if (first == null) return Err('mate "$mateId" references unknown first occurrence "${mate.first}"');
    final second = resolveName(occurrenceLookup, mate.second);
    if (second == null) return Err('mate "$mateId" references unknown second occurrence "${mate.second}"');
    final kind = switch mate.kind {
      case "coincident": AssemblyMateKind.Coincident;
      case "coaxial": AssemblyMateKind.Coaxial;
      case "planar": AssemblyMateKind.Planar;
      case "parallel": AssemblyMateKind.Parallel;
      case "perpendicular": AssemblyMateKind.Perpendicular;
      case "distance": AssemblyMateKind.Distance;
      case "angle": AssemblyMateKind.Angle;
      case "lock": AssemblyMateKind.Lock;
      case other: return Err('mate "$mateId" has unknown kind "$other"');
    };
    final axis = compileAxis(mate.axis, 'mate "$mateId"')?;
    if (mate.offset != null && mate.angle != null)
      return Err('mate "$mateId" cannot set both offset and angle');
    var mateValue:Null<Float> = null;
    if (kind == AssemblyMateKind.Angle) {
      if (mate.offset != null) return Err('angle mate "$mateId" expects angle quantity, not offset');
      final ang = mate.angle;
      if (ang != null) mateValue = ang.value;
    } else if (kind == AssemblyMateKind.Distance || kind == AssemblyMateKind.Planar) {
      if (mate.angle != null) return Err('$kind mate "$mateId" expects offset length quantity, not angle');
      final off = mate.offset;
      if (off != null) mateValue = off.value / mmPerUnit;
    } else if (mate.offset != null || mate.angle != null) {
      return Err('$kind mate "$mateId" does not accept offset or angle');
    }
    final compiled:AssemblyMate = {
      id: mateId,
      kind: kind,
      first: first,
      firstConnector: mate.first_connector,
      second: second,
      secondConnector: mate.second_connector,
      axis: axis,
      value: mateValue
    };
    return Ok(compiled);
  }

  static function compileJoint(joint:HxonAssemblyJoint,
      occurrenceLookup:Map<String, String>,
      mmPerUnit:Float):Result<KinematicJoint, String> {
    final jointId = joint.id ?? labelOf(joint.header);
    final parent = resolveName(occurrenceLookup, joint.parent);
    if (parent == null) return Err('joint "$jointId" references unknown parent occurrence "${joint.parent}"');
    final child = resolveName(occurrenceLookup, joint.child);
    if (child == null) return Err('joint "$jointId" references unknown child occurrence "${joint.child}"');
    final type = switch joint.type {
      case "fixed": AssemblyJointType.Fixed;
      case "revolute": AssemblyJointType.Revolute;
      case "continuous": AssemblyJointType.Continuous;
      case "prismatic": AssemblyJointType.Prismatic;
      case "spherical": AssemblyJointType.Spherical;
      case "cylindrical": AssemblyJointType.Cylindrical;
      case "planar": AssemblyJointType.Planar;
      case other: return Err('joint "$jointId" has unknown type "$other"');
    };
    final role = switch joint.role {
      case "tree": AssemblyJointRole.Tree;
      case "closure": AssemblyJointRole.Closure;
      case other: return Err('joint "$jointId" has unknown role "$other"');
    };
    final axis = compileAxis(joint.axis, 'joint "$jointId"')?;
    final defaultValue = switch resolveJointCoord(joint.default_value, type, mmPerUnit, jointId, "default_value") {
      case Ok(v): v ?? 0.0;
      case Err(error): return Err(error);
    };
    final lower = resolveJointCoord(joint.lower, type, mmPerUnit, jointId, "lower")?;
    final upper = resolveJointCoord(joint.upper, type, mmPerUnit, jointId, "upper")?;
    final velocity = resolveJointRate(joint.velocity, type, mmPerUnit, jointId)?;
    final effort = resolveJointEffort(joint.effort, type, jointId, "effort")?;
    final biasForce = resolveJointEffort(joint.bias_force, type, jointId, "bias_force")?;

    final limits:AssemblyJointLimits = {
      lower: lower,
      upper: upper,
      velocity: velocity,
      effort: effort
    };
    final tol = joint.closure_tolerance;
    final compiled:KinematicJoint = {
      id: jointId,
      type: type,
      role: role,
      parent: parent,
      parentConnector: joint.parent_connector,
      child: child,
      childConnector: joint.child_connector,
      axis: axis,
      limits: limits,
      defaultValue: defaultValue,
      driven: joint.driven,
      passive: joint.passive,
      closureTolerance: tol != null ? tol.value / mmPerUnit : null,
      biasForce: biasForce
    };
    return Ok(compiled);
  }

  static function compileCoupling(coupling:HxonAssemblyCoupling,
      jointLookup:Map<String, String>):Result<AssemblyJointCoupling, String> {
    final couplingId = coupling.id ?? labelOf(coupling.header);
    final source = resolveName(jointLookup, coupling.source);
    if (source == null) return Err('coupling "$couplingId" references unknown source joint "${coupling.source}"');
    final target = resolveName(jointLookup, coupling.target);
    if (target == null) return Err('coupling "$couplingId" references unknown target joint "${coupling.target}"');
    final compiled:AssemblyJointCoupling = {
      id: couplingId,
      source: source,
      target: target,
      ratio: coupling.ratio,
      offset: coupling.offset,
      efficiency: coupling.efficiency
    };
    return Ok(compiled);
  }

  static function compileState(assemblyId:String,
      stateBlock:Null<HxonAssemblyState>,
      jointLookup:Map<String, String>,
      jointTypesById:Map<String, AssemblyJointType>,
      occurrenceLookup:Map<String, String>,
      mmPerUnit:Float):Result<AssemblyStateRecord, String> {
    final coords:Array<AssemblyJointCoordinate> = [];
    final rootPoses:Array<AssemblyRootPose> = [];
    if (stateBlock != null) {
      for (jc in stateBlock.joint_coordinate) {
        final jointId = resolveName(jointLookup, jc.joint);
        if (jointId == null)
          return Err('state joint_coordinate "${labelOf(jc.header)}" references unknown joint "${jc.joint}"');
        final jointType = jointTypesById.get(jointId);
        if (jointType == null)
          return Err('state joint_coordinate "${labelOf(jc.header)}" missing type for joint "$jointId"');
        final val = switch resolveJointCoord(jc.value, jointType, mmPerUnit, jointId, "state value") {
          case Ok(v): v ?? 0.0;
          case Err(error): return Err(error);
        };
        coords.push({joint: jointId, value: val});
      }
      for (rp in stateBlock.root_pose) {
        final occId = resolveName(occurrenceLookup, rp.occurrence);
        if (occId == null)
          return Err('state root_pose "${labelOf(rp.header)}" references unknown occurrence "${rp.occurrence}"');
        final pose = compileFrame({
          x: rp.x,
          y: rp.y,
          z: rp.z,
          rx: rp.rx,
          ry: rp.ry,
          rz: rp.rz,
          quaternion: rp.quaternion
        }, mmPerUnit, 'root_pose "${labelOf(rp.header)}"')?;
        rootPoses.push({occurrence: occId, pose: pose});
      }
    }
    return Ok({
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: assemblyId,
      jointCoordinates: coords,
      rootPoses: rootPoses
    });
  }

  static function jsonToQuantity(raw:Null<JsonValue>, owner:String):Result<Null<Quantity>, String> {
    if (raw == null) return Ok(null);
    return switch raw {
      case Null: Ok(null);
      case Object(_):
        final amount = raw.field("amount")?.asNumber();
        final dim = raw.field("dimension")?.asText();
        if (amount == null || dim == null || dim == "") Err('$owner expects a dimensional quantity');
        else Ok(Quantity(amount, dim));
      default:
        Err('$owner expects a dimensional quantity');
    };
  }

  static function resolveJointCoord(raw:Null<JsonValue>,
      type:AssemblyJointType,
      mmPerUnit:Float,
      jointId:String,
      fieldName:String):Result<Null<Float>, String> {
    final value = try jsonToQuantity(raw, 'joint "$jointId" $fieldName');
    if (value == null) return Ok(null);
    return switch type {
      case Prismatic:
        if (value.dimension != Units.LENGTH)
          Err('prismatic joint "$jointId" $fieldName expects length quantity, got ${value.dimension}');
        else Ok(value.amount / mmPerUnit);
      case Revolute, Continuous:
        if (value.dimension != Units.ANGLE)
          Err('rotary joint "$jointId" $fieldName expects angle quantity, got ${value.dimension}');
        else Ok(value.amount);
      default:
        Err('joint "$jointId" of type $type does not accept $fieldName');
    };
  }

  static function resolveJointRate(raw:Null<JsonValue>,
      type:AssemblyJointType,
      mmPerUnit:Float,
      jointId:String):Result<Null<Float>, String> {
    final value = try jsonToQuantity(raw, 'joint "$jointId" velocity');
    if (value == null) return Ok(null);
    return switch type {
      case Prismatic:
        if (value.dimension != Units.LINEAR_VELOCITY)
          Err('prismatic joint "$jointId" velocity expects linear_velocity quantity, got ${value.dimension}');
        else Ok((value.amount * 1000.0) / mmPerUnit);
      case Revolute, Continuous:
        if (value.dimension != Units.ANGULAR_VELOCITY)
          Err('rotary joint "$jointId" velocity expects angular_velocity quantity, got ${value.dimension}');
        else Ok(value.amount);
      default:
        Err('joint "$jointId" of type $type does not accept velocity');
    };
  }

  static function resolveJointEffort(raw:Null<JsonValue>,
      type:AssemblyJointType,
      jointId:String,
      fieldName:String):Result<Null<Float>, String> {
    final value = try jsonToQuantity(raw, 'joint "$jointId" $fieldName');
    if (value == null) return Ok(null);
    return switch type {
      case Prismatic:
        if (value.dimension != Units.FORCE)
          Err('prismatic joint "$jointId" $fieldName expects force quantity, got ${value.dimension}');
        else Ok(value.amount);
      case Revolute, Continuous:
        if (value.dimension != Units.TORQUE)
          Err('rotary joint "$jointId" $fieldName expects torque quantity, got ${value.dimension}');
        else Ok(value.amount);
      default:
        Err('joint "$jointId" of type $type does not accept $fieldName');
    };
  }

  static function compileFrame(input:HxonFrameInput,
      mmPerUnit:Float,
      owner:String):Result<AssemblyFrame, String> {
    final px = input.x.value / mmPerUnit;
    final py = input.y.value / mmPerUnit;
    final pz = input.z.value / mmPerUnit;
    final quaternion = input.quaternion;
    if (quaternion != null) {
      if (quaternion.length != 4) return Err('$owner quaternion requires 4 components, got ${quaternion.length}');
      final norm = Math.sqrt(quaternion[0] * quaternion[0]
        + quaternion[1] * quaternion[1]
        + quaternion[2] * quaternion[2]
        + quaternion[3] * quaternion[3]);
      if (!Math.isFinite(norm) || norm < 1e-12) return Err('$owner quaternion must be non-zero and finite');
      return Ok(AssemblyFrame(px, py, pz, quaternion[0] / norm, quaternion[1] / norm, quaternion[2] / norm,
        quaternion[3] / norm));
    }
    // Intrinsic Z-Y-X (roll=rx, pitch=ry, yaw=rz) unit quaternion
    final cx = Math.cos(input.rx.value * 0.5);
    final sx = Math.sin(input.rx.value * 0.5);
    final cy = Math.cos(input.ry.value * 0.5);
    final sy = Math.sin(input.ry.value * 0.5);
    final cz = Math.cos(input.rz.value * 0.5);
    final sz = Math.sin(input.rz.value * 0.5);
    return Ok(AssemblyFrame(px, py, pz, sx * cy * cz - cx * sy * sz, cx * sy * cz + sx * cy * sz,
      cx * cy * sz - sx * sy * cz, cx * cy * cz + sx * sy * sz));
  }

  static function compileAxis(values:Array<Float>, owner:String):Result<AssemblyVector, String> {
    if (values.length != 3) return Err('$owner axis requires 3 components, got ${values.length}');
    final length = Math.sqrt(values[0] * values[0] + values[1] * values[1] + values[2] * values[2]);
    if (!Math.isFinite(length) || length < 1e-12) return Err('$owner axis must be finite and non-zero');
    return Ok(AssemblyVector(values[0] / length, values[1] / length, values[2] / length));
  }

  static function indexName(map:Map<String, String>, header:BlockHeader, canonicalId:String):Void {
    final label = labelOf(header);
    map.set(canonicalId, canonicalId);
    map.set(label, canonicalId);
    map.set(HxonPath.slug(label), canonicalId);
    final id = header.id;
    if (id != null) map.set(id, canonicalId);
  }

  static function resolveName(map:Map<String, String>, key:String):Null<String> {
    final exact = map.get(key);
    if (exact != null) return exact;
    return map.get(HxonPath.slug(key));
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}

private typedef HxonFrameInput = {
  x:Millimetres,
  y:Millimetres,
  z:Millimetres,
  rx:Radians,
  ry:Radians,
  rz:Radians,
  quaternion:Null<Array<Float>>
}
