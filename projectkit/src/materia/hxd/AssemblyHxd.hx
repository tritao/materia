package materia.hxd;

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
import materia.hxd.AssemblyHxdSchema.HxdAssembly;
import materia.hxd.AssemblyHxdSchema.HxdAssemblyCoupling;
import materia.hxd.AssemblyHxdSchema.HxdAssemblyJoint;
import materia.hxd.AssemblyHxdSchema.HxdAssemblyMate;
import materia.hxd.AssemblyHxdSchema.HxdAssemblyOccurrence;
import materia.hxd.AssemblyHxdSchema.HxdAssemblyState;
import spatialkit.LengthUnit;
import spatialkit.Millimetres;
import spatialkit.Radians;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxdDocument;
import std.schema.HxdPath;
import std.schema.Quantity;
import std.schema.Schema;

/** Authored component metadata alongside the compiled `AssemblyComponentDefinition`. */
typedef AssemblyComponentMetadata = {
  final id:String;
  final partSource:Null<String>;
  final material:Null<String>;
}

/** Authored assembly metadata compiled from an `.assembly.hxd` header. */
typedef AssemblyHxdMetadata = {
  final description:Null<String>;
  final author:Null<String>;
  final components:Map<String, AssemblyComponentMetadata>;
}

private typedef CompileOutput = {
  final definition:AssemblyDefinition;
  final state:AssemblyStateRecord;
  final metadata:AssemblyHxdMetadata;
}

/** Bound `.assembly.hxd` document compiled to validated `AssemblyDefinition` + `AssemblyStateRecord` with lossless editing. */
class AssemblyHxd {
  public final document:HxdDocument<HxdAssembly>;
  public final definition:AssemblyDefinition;
  public final state:AssemblyStateRecord;
  public final metadata:AssemblyHxdMetadata;

  function new(document:HxdDocument<HxdAssembly>, compiled:CompileOutput) {
    this.document = document;
    this.definition = compiled.definition;
    this.state = compiled.state;
    this.metadata = compiled.metadata;
  }

  public var binding(get, never):Binding<HxdAssembly>;

  function get_binding():Binding<HxdAssembly> return document.binding;

  public var source(get, never):String;

  function get_source():String return document.source;

  public var data(get, never):HxdAssembly;

  function get_data():HxdAssembly return document.value;

  /** Parse an `.assembly.hxd` source string and compile it to validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<AssemblyHxd, String> {
    final resolvedContext = context ?? Units.metricMm();
    final doc = schema == null
      ? try AssemblyHxdSchema.open(source, resolvedContext)
      : try HxdDocument.open<HxdAssembly>(source, schema, resolvedContext);
    return fromDocument(doc);
  }

  /** Compile an already-bound `HxdDocument<HxdAssembly>` into validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function fromDocument(document:HxdDocument<HxdAssembly>):Result<AssemblyHxd, String> {
    final compiled = try compile(document.value);
    return Ok(new AssemblyHxd(document, compiled));
  }

  /** Load an `.assembly.hxd` file from disk and compile it to validated `AssemblyDefinition` + `AssemblyStateRecord`. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<AssemblyHxd, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  /** Look up an authored HXD block by its `#id`. */
  public function blockById(id:String):Null<Block> return document.blockById(id);

  /** Apply lossless literal field edits via `HxdDocument.edit` and recompile the assembly. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<AssemblyHxd, String> {
    return fromDocument(try document.edit(changes));
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<AssemblyHxd, String> {
    return fromDocument(try document.editField(blockId, fieldName, value));
  }

  /** Losslessly insert or replace a field expression via `HxdDocument.setField` and recompile. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.setField(blockId, fieldName, expressionText, replace));
  }

  /** Losslessly remove an optional field assignment via `HxdDocument.removeField` and recompile. */
  public function removeField(blockId:String, fieldName:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.removeField(blockId, fieldName));
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the assembly. */
  public function restructure(changes:Array<StructureEdit>):Result<AssemblyHxd, String> {
    return fromDocument(try document.restructure(changes));
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.renameBlock(blockId, newLabel));
  }

  /** Move a block (such as an occurrence between groups or a connector between components) losslessly. */
  public function moveBlock(blockId:String, targetParentId:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.moveBlock(blockId, targetParentId));
  }

  /** Insert a child block fragment into `parentBlockId` losslessly and recompile. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.insertBlock(parentBlockId, blockSource));
  }

  /** Delete an unreferenced block losslessly and recompile. */
  public function deleteBlock(blockId:String):Result<AssemblyHxd, String> {
    return fromDocument(try document.deleteBlock(blockId));
  }

  static function compile(doc:HxdAssembly):Result<CompileOutput, String> {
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
    final componentLookup = new Map<String, String>();
    final componentMeta = new Map<String, AssemblyComponentMetadata>();
    for (comp in doc.component) {
      final compId = comp.id ?? labelOf(comp.header);
      final connectors:Array<AssemblyConnector> = [];
      for (conn in comp.connector) {
        final frame = switch compileFrame(conn.x,
          conn.y,
          conn.z,
          conn.rx,
          conn.ry,
          conn.rz,
          conn.quaternion,
          mmPerUnit,
          'connector "${labelOf(conn.header)}"') {
            case Ok(f): f;
            case Err(error): return Err(error);
          };
        final compiledConn:AssemblyConnector = {
          name: conn.name ?? labelOf(conn.header),
          frame: frame
        };
        if (conn.reference != null) compiledConn.reference = conn.reference;
        connectors.push(compiledConn);
      }
      final compiledComp:AssemblyComponentDefinition = {
        id: compId,
        connectors: connectors
      };
      if (comp.robot_flange_connector != null) compiledComp.robotFlangeConnector = comp.robot_flange_connector;
      definitions.push(compiledComp);
      indexName(componentLookup, comp.header, compId);
      componentMeta.set(compId, {
        id: compId,
        partSource: comp.part_source,
        material: comp.material
      });
    }

    final occurrences:Array<AssemblyComponentOccurrence> = [];
    final occurrenceLookup = new Map<String, String>();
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
    final jointLookup = new Map<String, String>();
    final jointTypesById = new Map<String, AssemblyJointType>();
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
      joints: joints
    };
    if (mates.length > 0) definition.mates = mates;
    if (couplings.length > 0) definition.couplings = couplings;

    final state = switch compileState(assemblyId,
      doc.state.length == 1 ? doc.state[0] : null,
      jointLookup,
      jointTypesById,
      occurrenceLookup,
      mmPerUnit) {
        case Ok(s): s;
        case Err(error): return Err(error);
      };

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

  static function compileOccurrence(occ:HxdAssemblyOccurrence,
      inheritedGroup:Null<String>,
      componentLookup:Map<String, String>,
      occurrenceLookup:Map<String, String>,
      mmPerUnit:Float):Result<AssemblyComponentOccurrence, String> {
    final occId = occ.id ?? labelOf(occ.header);
    final compId = resolveName(componentLookup, occ.component);
    if (compId == null) return Err('occurrence "$occId" references unknown component "${occ.component}"');
    final pose = switch compileFrame(occ.x,
      occ.y,
      occ.z,
      occ.rx,
      occ.ry,
      occ.rz,
      occ.quaternion,
      mmPerUnit,
      'occurrence "$occId"') {
        case Ok(f): f;
        case Err(error): return Err(error);
      };
    final compiled:AssemblyComponentOccurrence = {
      id: occId,
      definition: compId,
      initialPose: pose
    };
    if (occ.grounded != null) compiled.grounded = occ.grounded;
    if (occ.visible != null) compiled.visible = occ.visible;
    final resolvedGroup = occ.group_path ?? inheritedGroup;
    if (resolvedGroup != null) compiled.groupPath = resolvedGroup;
    indexName(occurrenceLookup, occ.header, occId);
    return Ok(compiled);
  }

  static function compileMate(mate:HxdAssemblyMate,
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
    final axis = switch compileAxis(mate.axis, 'mate "$mateId"') {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    if (mate.offset != null && mate.angle != null)
      return Err('mate "$mateId" cannot set both offset and angle');
    final compiled:AssemblyMate = {
      id: mateId,
      kind: kind,
      first: first,
      firstConnector: mate.first_connector,
      second: second,
      secondConnector: mate.second_connector,
      axis: axis
    };
    if (kind == AssemblyMateKind.Angle) {
      if (mate.offset != null) return Err('angle mate "$mateId" expects angle quantity, not offset');
      final ang = mate.angle;
      if (ang != null) compiled.value = ang.value;
    } else if (kind == AssemblyMateKind.Distance || kind == AssemblyMateKind.Planar) {
      if (mate.angle != null) return Err('$kind mate "$mateId" expects offset length quantity, not angle');
      final off = mate.offset;
      if (off != null) compiled.value = off.value / mmPerUnit;
    } else if (mate.offset != null || mate.angle != null) {
      return Err('$kind mate "$mateId" does not accept offset or angle');
    }
    return Ok(compiled);
  }

  static function compileJoint(joint:HxdAssemblyJoint,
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
    final axis = switch compileAxis(joint.axis, 'joint "$jointId"') {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    final defaultValue = switch resolveJointCoord(joint.default_value, type, mmPerUnit, jointId, "default_value") {
      case Ok(v): v ?? 0.0;
      case Err(error): return Err(error);
    };
    final lower = switch resolveJointCoord(joint.lower, type, mmPerUnit, jointId, "lower") {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    final upper = switch resolveJointCoord(joint.upper, type, mmPerUnit, jointId, "upper") {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    final velocity = switch resolveJointRate(joint.velocity, type, mmPerUnit, jointId) {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    final effort = switch resolveJointEffort(joint.effort, type, jointId, "effort") {
      case Ok(v): v;
      case Err(error): return Err(error);
    };
    final biasForce = switch resolveJointEffort(joint.bias_force, type, jointId, "bias_force") {
      case Ok(v): v;
      case Err(error): return Err(error);
    };

    final limits:AssemblyJointLimits = {
      lower: lower,
      upper: upper,
      velocity: velocity,
      effort: effort
    };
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
      defaultValue: defaultValue
    };
    if (joint.driven != null) compiled.driven = joint.driven;
    if (joint.passive != null) compiled.passive = joint.passive;
    final tol = joint.closure_tolerance;
    if (tol != null) compiled.closureTolerance = tol.value / mmPerUnit;
    if (biasForce != null) compiled.biasForce = biasForce;
    return Ok(compiled);
  }

  static function compileCoupling(coupling:HxdAssemblyCoupling,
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
      offset: coupling.offset
    };
    if (coupling.efficiency != null) compiled.efficiency = coupling.efficiency;
    return Ok(compiled);
  }

  static function compileState(assemblyId:String,
      stateBlock:Null<HxdAssemblyState>,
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
        final pose = switch compileFrame(rp.x,
          rp.y,
          rp.z,
          rp.rx,
          rp.ry,
          rp.rz,
          rp.quaternion,
          mmPerUnit,
          'root_pose "${labelOf(rp.header)}"') {
            case Ok(f): f;
            case Err(error): return Err(error);
          };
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
        else Ok(new Quantity(amount, dim));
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

  static function compileFrame(x:Millimetres,
      y:Millimetres,
      z:Millimetres,
      rx:Radians,
      ry:Radians,
      rz:Radians,
      quaternion:Null<Array<Float>>,
      mmPerUnit:Float,
      owner:String):Result<AssemblyFrame, String> {
    final px = x.value / mmPerUnit;
    final py = y.value / mmPerUnit;
    final pz = z.value / mmPerUnit;
    if (quaternion != null) {
      if (quaternion.length != 4) return Err('$owner quaternion requires 4 components, got ${quaternion.length}');
      final norm = Math.sqrt(quaternion[0] * quaternion[0]
        + quaternion[1] * quaternion[1]
        + quaternion[2] * quaternion[2]
        + quaternion[3] * quaternion[3]);
      if (!Math.isFinite(norm) || norm < 1e-12) return Err('$owner quaternion must be non-zero and finite');
      return Ok({
        x: px,
        y: py,
        z: pz,
        qx: quaternion[0] / norm,
        qy: quaternion[1] / norm,
        qz: quaternion[2] / norm,
        qw: quaternion[3] / norm
      });
    }
    // Intrinsic Z-Y-X (roll=rx, pitch=ry, yaw=rz) unit quaternion
    final cx = Math.cos(rx.value * 0.5);
    final sx = Math.sin(rx.value * 0.5);
    final cy = Math.cos(ry.value * 0.5);
    final sy = Math.sin(ry.value * 0.5);
    final cz = Math.cos(rz.value * 0.5);
    final sz = Math.sin(rz.value * 0.5);
    return Ok({
      x: px,
      y: py,
      z: pz,
      qx: sx * cy * cz - cx * sy * sz,
      qy: cx * sy * cz + sx * cy * sz,
      qz: cx * cy * sz - sx * sy * cz,
      qw: cx * cy * cz + sx * sy * sz
    });
  }

  static function compileAxis(values:Array<Float>, owner:String):Result<AssemblyVector, String> {
    if (values.length != 3) return Err('$owner axis requires 3 components, got ${values.length}');
    final length = Math.sqrt(values[0] * values[0] + values[1] * values[1] + values[2] * values[2]);
    if (!Math.isFinite(length) || length < 1e-12) return Err('$owner axis must be finite and non-zero');
    return Ok({x: values[0] / length, y: values[1] / length, z: values[2] / length});
  }

  static function indexName(map:Map<String, String>, header:BlockHeader, canonicalId:String):Void {
    final label = labelOf(header);
    map.set(canonicalId, canonicalId);
    map.set(label, canonicalId);
    map.set(HxdPath.slug(label), canonicalId);
    final id = header.id;
    if (id != null) map.set(id, canonicalId);
  }

  static function resolveName(map:Map<String, String>, key:String):Null<String> {
    final exact = map.get(key);
    if (exact != null) return exact;
    return map.get(HxdPath.slug(key));
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}
