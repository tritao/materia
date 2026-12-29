package materia.jobs;

import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAxisBinding;
import materia.jobs.MachiningJobExtension.MachiningJobDocumentKind;
import materia.jobs.MachiningJobExtension.MachiningJobFixture;
import materia.jobs.MachiningJobExtension.MachiningJobMachineBindings;
import materia.jobs.MachiningJobExtension.MachiningJobOperation;
import materia.jobs.MachiningJobExtension.MachiningJobSetup;
import materia.jobs.MachiningJobExtension.MachiningJobStock;
import materia.jobs.MachiningJobExtension.MachiningJobTool;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

internal typedef ParsedMachiningJob = {
  final label:String;
  final units:String;
  final machine:Null<MachiningJobMachineBindings>;
  final axes:Array<MachiningJobAxisBinding>;
  final stock:MachiningJobStock;
  final tools:Array<MachiningJobTool>;
  final operations:Array<MachiningJobOperation>;
  final envelopeX:Float;
  final envelopeY:Float;
  final envelopeZ:Float;
  final part:Null<String>;
  final setups:Array<MachiningJobSetup>;
}

/** Parses a `machiningJob` document, validates it alone or against an assembly, and summarizes it as JSON. */
internal class MachiningJobParser {
  static final VALID_OP_KINDS:ReadonlyArray<String> = [
    "facing", "pocket", "profile", "drill", "face_turn", "od_rough", "od_finish", "groove", "bore_turn", "thread_turn",
    "waterline_rough", "waterline_finish", "surface_parallel"
  ];
  static final VALID_ORIENTATIONS:ReadonlyArray<String> = [
    "top", "bottom", "front", "back", "left", "right", "lathe_z"
  ];
  static final VALID_WORK_OFFSETS:ReadonlyArray<String> = ["G54", "G55", "G56", "G57", "G58", "G59"];
  static final VALID_INDEX_AXES:ReadonlyArray<String> = ["A", "B", "C"];
  static final VALID_AXES:ReadonlyArray<String> = ["x", "y", "z"];
  static final VALID_SIDES:ReadonlyArray<String> = ["outside", "inside"];
  static final VALID_TOOL_TYPES:ReadonlyArray<String> = [
    "flat", "ball", "drill", "chamfer", "face_mill", "turn_rough", "turn_finish", "groove", "bore", "thread"
  ];
  static inline final DEFAULT_SAFE_Z_MM:Float = 5.0;

  public static function validateAgainstAssembly(parsed:ParsedMachiningJob, assembly:EvaluatedAssembly):{
    errors:Array<String>,
    axisChecks:Array<JsonValue>
  } {
    final errors = validateStandalone(parsed);
    final axisChecks:Array<JsonValue> = [];

    if (parsed.machine != null) {
      final m = parsed.machine;
      if (!portExists(assembly, m.toolPort)) {
        errors.push('Unknown tool_port "${m.toolPort}" in assembly "${assembly.name}"');
      }
      if (!portExists(assembly, m.workOriginPort)) {
        errors.push('Unknown work_origin_port "${m.workOriginPort}" in assembly "${assembly.name}"');
      }
      if (m.spindleOccurrence != null) {
        final occ = assembly.occurrence(m.spindleOccurrence);
        if (occ == null) {
          errors.push('Unknown spindle_occurrence "#${m.spindleOccurrence}" in assembly "${assembly.name}"');
        } else {
          final maxRpm = numericInput(occ.resolvedInputs.get("maxRpm"));
          if (maxRpm != null) {
            for (tool in parsed.tools) {
              final rpm = tool.rpm;
              if (rpm != null && rpm > maxRpm + 1e-6) {
                errors.push('Tool #${tool.id} (${rpm} rpm) exceeds spindle #${m.spindleOccurrence} maxRpm (${maxRpm} rpm)');
              }
            }
          }
        }
      }
    }

    for (axis in parsed.axes) {
      var jointSpan:Null<Float> = null;
      var stageTravel:Null<Float> = null;
      final sources:Array<String> = [];

      if (axis.joint != null) {
        final jointId = axis.joint;
        final mate = assembly.mates.find(m -> m.id == jointId || m.label == jointId);
        if (mate == null) {
          errors.push('Axis "${axis.name}" references unknown joint "#$jointId" in assembly "${assembly.name}"');
        } else if (!mate.isKinematic()) {
          errors.push('Axis "${axis.name}" references non-kinematic mate "#$jointId" (kind="${mate.kind}")');
        } else if (mate.hasLimits() && mate.min != null && mate.max != null) {
          final span = mate.max - mate.min;
          jointSpan = span;
          sources.push('joint #$jointId span=${round3(span)}mm');
        }
      }

      if (axis.stage != null) {
        final stageId = axis.stage;
        final occ = assembly.occurrence(stageId);
        if (occ == null) {
          errors.push('Axis "${axis.name}" references unknown stage occurrence "#$stageId" in assembly "${assembly.name}"');
        } else {
          final travel = numericInput(occ.resolvedInputs.get("travel"));
          if (travel != null) {
            stageTravel = travel;
            sources.push('stage #$stageId travel=${round3(travel)}mm');
          }
        }
      }

      final available:Null<Float> = if (jointSpan != null && stageTravel != null) {
        Math.min(jointSpan, stageTravel);
      } else {
        jointSpan ?? stageTravel;
      };
      final required = switch axis.name {
        case "x": parsed.envelopeX;
        case "y": parsed.envelopeY;
        case "z": parsed.envelopeZ;
        default: 0.0;
      };
      final withinEnvelope = available == null || required <= available + 1e-6;
      if (!withinEnvelope && available != null) {
        errors.push('Axis "${axis.name}" travel envelope exceeded: job requires ${round3(required)}mm, assembly provides ${round3(available)}mm (${sources.join(", ")})');
      }
      axisChecks.push(obj([
        JsonField("axis", Text(axis.name)),
        JsonField("joint", axis.joint == null ? Null : Text(axis.joint)),
        JsonField("stage", axis.stage == null ? Null : Text(axis.stage)),
        JsonField("requiredMm", Number(round3(required))),
        JsonField("availableMm", available == null ? Null : Number(round3(available))),
        JsonField("withinEnvelope", Bool(withinEnvelope))
      ]));
    }

    return {errors: errors, axisChecks: axisChecks};
  }

  public static function parseJob(source:String):Result<ParsedMachiningJob, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "machiningJob") {
      return Err("Expected one machiningJob root block");
    }
    final root = doc.roots[0];
    if (root.labels.length != 1 || root.labels[0].trim() == "") {
      return Err("machiningJob block requires one non-empty label");
    }
    final versionVal = try requireFloat(root, "version", "machiningJob");
    if (versionVal != 1.0) return Err('Unsupported machiningJob version $versionVal (expected 1)');
    final units = optionalString(root, "units") ?? "mm";
    if (units != "mm" && units != "in") return Err('Unsupported machiningJob units "$units" (expected "mm" or "in")');
    final unitScale = units == "in" ? 25.4 : 1.0;

    var machine:Null<MachiningJobMachineBindings> = null;
    final axes:Array<MachiningJobAxisBinding> = [];
    final seenAxes = Map<String, Bool>();
    var stock:Null<MachiningJobStock> = null;
    final setups:Array<MachiningJobSetup> = [];
    final part = optionalString(root, "part");
    if (root.field("part") != null && part == null) return Err("machiningJob.part must be a non-empty string");
    final tools:Array<MachiningJobTool> = [];
    final toolsById = Map<String, MachiningJobTool>();
    final operations:Array<MachiningJobOperation> = [];
    final seenOps = Map<String, Bool>();

    for (child in root.children) {
      switch child.kind {
        case "machine":
          if (machine != null) return Err("Duplicate machine block in machiningJob");
          final toolPort = try requireString(child, "tool_port", "machine");
          final workOrigin = try requireString(child, "work_origin_port", "machine");
          final spindleOcc = optionalString(child, "spindle_occurrence");
          machine = MachiningJobMachineBindings(toolPort, workOrigin, spindleOcc);
        case "axis":
          if (child.labels.length != 1) return Err("axis block requires one label (x, y, or z)");
          final axisName = child.labels[0].trim().toLowerCase();
          if (!VALID_AXES.contains(axisName)) return Err('Invalid axis "$axisName" (expected x, y, or z)');
          if (seenAxes.exists(axisName)) return Err('Duplicate axis "$axisName"');
          seenAxes.set(axisName, true);
          final jointRef = optionalStringOrRef(child, "joint");
          final stageRef = optionalStringOrRef(child, "stage");
          if (jointRef == null && stageRef == null) {
            return Err('Axis "$axisName" must specify at least one of joint or stage');
          }
          axes.push(MachiningJobAxisBinding(axisName, jointRef, stageRef));
        case "stock":
          if (stock != null) return Err("Duplicate stock block in machiningJob");
          final stockLabel = child.labels.length > 0 ? child.labels[0].trim() : "Stock";
          final material = try requireString(child, "material", "stock");
          stock = try parseStock(child, stockLabel, material, unitScale);
        case "setup":
          final parsed = try parseSetup(child, unitScale, setups.length + 1);
          if (setups.exists(other -> other.id == parsed.id)) return Err('Duplicate setup #${parsed.id}');
          final shared = setups.find(other -> other.workOffset == parsed.workOffset);
          if (shared != null) {
            return Err('setups #${shared.id} and #${parsed.id} both use ${parsed.workOffset}; give each its own work_offset');
          }
          setups.push(parsed);
        case "tool":
          final tool = try parseTool(child, unitScale);
          if (toolsById.exists(tool.id)) return Err('Duplicate tool #${tool.id}');
          toolsById.set(tool.id, tool);
          tools.push(tool);
        case "operation":
          final op = try parseOperation(child, unitScale, part != null);
          if (seenOps.exists(op.id)) return Err('Duplicate operation "${op.id}"');
          seenOps.set(op.id, true);
          if (!toolsById.exists(op.toolId)) {
            return Err('operation "${op.id}" references unknown tool #${op.toolId}');
          }
          operations.push(op);
        default:
          return Err('Unknown block "${child.kind}" inside machiningJob');
      }
    }

    if (stock == null) return Err("machiningJob requires a stock block");
    if (tools.length == 0) return Err("machiningJob requires at least one tool block");
    if (operations.length == 0) return Err("machiningJob requires at least one operation block");
    for (op in operations) {
      final reference = op.setup;
      if (reference != null && !setups.exists(s -> s.id == reference)) {
        return Err('operation "${op.id}" references unknown setup #$reference');
      }
    }

    var envX = stock.x;
    var envY = stock.y;
    var envZ = stock.z;
    for (op in operations) {
      if (op.boundsX != null && op.boundsX > envX) envX = op.boundsX;
      if (op.boundsY != null && op.boundsY > envY) envY = op.boundsY;
      final depth = op.depth;
      if (depth != null && depth > envZ) envZ = depth;
    }

    return Ok({
      label: root.labels[0].trim(),
      units: units,
      machine: machine,
      axes: axes,
      stock: stock,
      tools: tools,
      operations: operations,
      envelopeX: envX,
      envelopeY: envY,
      envelopeZ: envZ,
      part: part,
      setups: setups
    });
  }

  /** A block `x`, `y`, `z`, or round stock as `diameter` and `length`, whose envelope is then derived from them. */
  static function parseStock(block:Block, label:String, material:String,
      unitScale:Float):Result<MachiningJobStock, String> {
    final origin = try optionalVec3Mm(block, "origin", "stock", unitScale);
    final shape = optionalString(block, "shape");
    if (block.field("shape") != null && shape != "box" && shape != "cylinder") {
      return Err('stock.shape must be "box" or "cylinder"');
    }
    final round = shape == "cylinder" || block.field("diameter") != null || block.field("length") != null;
    if (!round) {
      final x = try requireLengthMm(block, "x", "stock", unitScale);
      final y = try requireLengthMm(block, "y", "stock", unitScale);
      final z = try requireLengthMm(block, "z", "stock", unitScale);
      return Ok(MachiningJobStock(label, material, x, y, z, origin));
    }
    if (shape == "box") return Err("box stock takes x, y and z, not diameter and length");
    if (block.field("diameter") != null || block.field("length") != null) {
      final diameter = try requireLengthMm(block, "diameter", "stock", unitScale);
      final length = try requireLengthMm(block, "length", "stock", unitScale);
      return Ok(MachiningJobStock(label, material, diameter, diameter, length, origin, diameter, length));
    }
    final x = try requireLengthMm(block, "x", "stock", unitScale);
    final y = try requireLengthMm(block, "y", "stock", unitScale);
    final z = try requireLengthMm(block, "z", "stock", unitScale);
    final diameter = Math.max(x, y);
    return Ok(MachiningJobStock(label, material, diameter, diameter, z, origin, diameter, z));
  }

  static function parseSetup(block:Block, unitScale:Float, number:Int):Result<MachiningJobSetup, String> {
    final id = block.id ?? 'setup_$number';
    final label = block.labels.length > 0 ? block.labels[0].trim() : 'Setup $number';
    final setupOwner = 'setup #$id';
    final workOffset = (optionalString(block, "work_offset") ?? "G54").toUpperCase();
    if (!VALID_WORK_OFFSETS.contains(workOffset) || (block.field("work_offset") != null
      && optionalString(block, "work_offset") == null)) {
      return Err('$setupOwner.work_offset must be one of ${VALID_WORK_OFFSETS.join(", ")}');
    }
    final orientation = (optionalString(block, "orientation") ?? "top").toLowerCase();
    if (!VALID_ORIENTATIONS.contains(orientation) || (block.field("orientation") != null
      && optionalString(block, "orientation") == null)) {
      return Err('$setupOwner.orientation must be one of ${VALID_ORIENTATIONS.join(", ")}');
    }
    final indexAxis = optionalString(block, "index_axis")?.toUpperCase();
    if (block.field("index_axis") != null && (indexAxis == null || !VALID_INDEX_AXES.contains(indexAxis))) {
      return Err('$setupOwner.index_axis must be one of ${VALID_INDEX_AXES.join(", ")}');
    }
    final indexAngle = try optionalAngleDeg(block, "index_angle", setupOwner);
    if ((indexAxis == null) != (indexAngle == null)) {
      return Err('$setupOwner needs both index_axis and index_angle, or neither');
    }
    final origin = block.field("origin") == null ? null : try optionalVec3Mm(block, "origin", "setup", unitScale);
    final safeZ = try optionalLengthMm(block, "safe_z", "setup", unitScale);
    final fixtures:Array<MachiningJobFixture> = [];
    for (child in block.children) {
      if (child.kind != "fixture") return Err('Unknown block "${child.kind}" inside setup');
      if (child.labels.length != 1 || child.labels[0].trim() == "") return Err("fixture block requires one name");
      final name = child.labels[0].trim();
      final owner = 'fixture "$name"';
      final x = try requireRangeMm(child, "x", owner, unitScale);
      final y = try requireRangeMm(child, "y", owner, unitScale);
      final z = try requireRangeMm(child, "z", owner, unitScale);
      fixtures.push(MachiningJobFixture(name, x[0], x[1], y[0], y[1], z[0], z[1]));
    }
    return Ok(MachiningJobSetup(origin, safeZ ?? DEFAULT_SAFE_Z_MM, fixtures, id, label, workOffset, orientation,
      indexAxis, indexAngle));
  }

  static function optionalAngleDeg(block:Block, name:String, owner:String):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    final value = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch value {
      case Number(n, "angle") if (Math.isFinite(n)): Ok((n:Null<Float>));
      case Number(n, "") if (Math.isFinite(n)): Ok((n:Null<Float>));
      default: Err('$owner.$name must evaluate to an angle or a number of degrees');
    };
  }

  static function requireRangeMm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required range "$name"');
    return switch field.expression {
      case Items(values) if (values.length == 2):
        final low = try exprToLengthMm(values[0], '$owner.$name[0]', bareScale);
        final high = try exprToLengthMm(values[1], '$owner.$name[1]', bareScale);
        low < high ? Ok([low, high]) : Err('$owner.$name must be an increasing [min, max] range');
      default: Err('$owner.$name must be a [min, max] range');
    };
  }

  static function parseTool(block:Block, unitScale:Float):Result<MachiningJobTool, String> {
    final id = block.id;
    if (id == null || id.trim() == "") return Err("tool block requires an #id");
    final owner = 'tool #$id';
    final label = block.labels.length > 0 ? block.labels[0].trim() : id;
    final catalog = optionalString(block, "catalog");
    if (block.field("catalog") != null && catalog == null) return Err('$owner.catalog must be a non-empty string');
    // A catalog entry supplies whatever the tool block leaves out.
    final diameter = catalog == null
      ? try requireLengthMm(block, "diameter", owner, unitScale)
      : try optionalLengthMm(block, "diameter", owner, unitScale);
    final flutesRaw = catalog == null
      ? try requireFloat(block, "flutes", owner)
      : try optionalFloat(block, "flutes", owner);
    var flutes:Null<Int> = null;
    if (flutesRaw != null) {
      final rounded = flutesRaw.round().toInt();
      if (rounded < 1 || Math.abs(flutesRaw - rounded) > 1e-6) return Err('$owner flutes must be a positive integer');
      flutes = rounded;
    }
    final rpm = catalog == null ? try requireFloat(block, "rpm", owner) : try optionalFloat(block, "rpm", owner);
    final fluteLength = try optionalLengthMm(block, "flute_length", owner, unitScale);
    final toolType = optionalString(block, "tool_type");
    if (toolType != null && !VALID_TOOL_TYPES.contains(toolType)) {
      return Err('$owner has unknown tool_type "$toolType" (expected ${VALID_TOOL_TYPES.join(", ")})');
    }
    return Ok(MachiningJobTool(id, label, catalog, diameter, flutes, rpm, fluteLength, toolType));
  }

  static function parseOperation(block:Block, unitScale:Float, hasPart:Bool):Result<MachiningJobOperation, String> {
    final id = block.id ?? (if (block.labels.length > 0) block.labels[0].trim() else "");
    if (id == "") return Err("operation block requires a label or #id");
    final owner = 'operation "$id"';
    final label = block.labels.length > 0 ? block.labels[0].trim() : id;
    final kind = (try requireString(block, "kind", owner)).toLowerCase();
    if (!VALID_OP_KINDS.contains(kind)) {
      return Err('$owner has unknown kind "$kind" (expected ${VALID_OP_KINDS.join(", ")})');
    }
    final toolId = try requireStringOrRef(block, "tool", owner);
    final face = optionalString(block, "face");
    if (block.field("face") != null && face == null) return Err('$owner.face must be a face name');
    final feature = optionalStringOrRef(block, "feature");
    if (block.field("feature") != null && feature == null) return Err('$owner.feature must be a #reference');
    if (face != null && feature != null) return Err('$owner cannot select both a face and a feature');
    final selected = face != null || feature != null;
    if (selected && !hasPart) return Err('$owner selects part geometry, but the job declares no part');
    final side = optionalString(block, "side");
    if (block.field("side") != null && (side == null || !VALID_SIDES.contains(side))) {
      return Err('$owner.side must be "outside" or "inside"');
    }
    if (side != null && kind != "profile") return Err('$owner.side applies to profile operations only');
    final turning = MachiningJobDocumentKind.isTurningKind(kind);
    final surfacing = MachiningJobDocumentKind.isSurfacingKind(kind);
    if (surfacing && !hasPart) return Err('$owner machines the part surface, but the job declares no part');
    final derived = selected || turning || surfacing;
    final feedrate = derived
      ? try optionalFloat(block, "feedrate", owner)
      : try requireFloat(block, "feedrate", owner);
    final depth = derived
      ? try optionalLengthMm(block, "depth", owner, unitScale)
      : try requireLengthMm(block, "depth", owner, unitScale);
    final stepdown = try optionalLengthMm(block, "stepdown", owner, unitScale);
    final boundsX = try optionalLengthMm(block, "bounds_x", owner, unitScale);
    final boundsY = try optionalLengthMm(block, "bounds_y", owner, unitScale);
    final stepover = try optionalFloat(block, "stepover", owner);
    final setup = optionalStringOrRef(block, "setup");
    if (block.field("setup") != null && setup == null) return Err('$owner.setup must be a setup ID or #reference');
    final allowance = try optionalLengthMm(block, "allowance", owner, unitScale);
    final pitch = try optionalLengthMm(block, "pitch", owner, unitScale);
    final zStart = try optionalLengthMm(block, "z_start", owner, unitScale);
    final zEnd = try optionalLengthMm(block, "z_end", owner, unitScale);
    final grooveWidth = try optionalLengthMm(block, "groove_width", owner, unitScale);
    if (!turning && (pitch != null || grooveWidth != null)) {
      return Err('$owner: pitch and groove_width apply to turning operations only');
    }
    if (!turning && !surfacing && (allowance != null || zStart != null || zEnd != null)) {
      return Err('$owner: allowance, z_start and z_end apply to turning and 3D milling operations only');
    }
    if (surfacing && depth != null) return Err('$owner: a 3D operation takes z_start and z_end, not depth');
    if (surfacing && kind != "surface_parallel" && (selected || boundsX != null || boundsY != null)) {
      return Err('$owner: a waterline operation takes no face, feature or bounds');
    }
    final angle = try optionalAngleDeg(block, "angle", owner);
    final scallop = try optionalLengthMm(block, "scallop", owner, unitScale);
    if (kind != "surface_parallel" && (angle != null || scallop != null)) {
      return Err('$owner: angle and scallop apply to surface_parallel operations only');
    }
    if (kind == "thread_turn" && pitch == null) return Err('$owner needs a thread pitch');
    return Ok(MachiningJobOperation(id, label, kind, toolId, feedrate, depth, stepdown, boundsX, boundsY, face,
      feature, side, stepover, setup, allowance, pitch, zStart, zEnd, grooveWidth, angle, scallop));
  }

  static function optionalFloat(block:Block, name:String, owner:String):Result<Null<Float>, String> {
    if (block.field(name) == null) return Ok(null);
    return requireFloat(block, name, owner).map(v -> (v:Null<Float>));
  }

  public static function validateStandalone(job:ParsedMachiningJob):Array<String> {
    final errors:Array<String> = [];
    if (job.stock.x <= 0.0 || job.stock.y <= 0.0 || job.stock.z <= 0.0) {
      errors.push("Stock dimensions x, y, and z must be positive");
    }
    for (t in job.tools) {
      final diameter = t.diameter;
      final rpm = t.rpm;
      final fluteLength = t.fluteLength;
      if (diameter != null && diameter <= 0.0) errors.push('Tool #${t.id} diameter must be positive');
      if (rpm != null && rpm <= 0.0) errors.push('Tool #${t.id} rpm must be positive');
      if (fluteLength != null && fluteLength <= 0.0) errors.push('Tool #${t.id} flute_length must be positive');
    }
    for (op in job.operations) {
      final feedrate = op.feedrate;
      final depth = op.depth;
      final stepover = op.stepover;
      if (feedrate != null && feedrate <= 0.0) errors.push('Operation "${op.id}" feedrate must be positive');
      if (depth != null && depth <= 0.0) errors.push('Operation "${op.id}" depth must be positive');
      if (stepover != null && (stepover <= 0.0 || stepover > 1.0)) {
        errors.push('Operation "${op.id}" stepover must be a fraction of the tool diameter in (0, 1]');
      }
      if (op.stepdown != null && op.stepdown <= 0.0) {
        errors.push('Operation "${op.id}" stepdown must be positive');
      }
      final allowance = op.allowance;
      final pitch = op.pitch;
      final grooveWidth = op.grooveWidth;
      final zStart = op.zStart;
      final zEnd = op.zEnd;
      if (allowance != null && allowance < 0.0) errors.push('Operation "${op.id}" allowance must not be negative');
      final scallop = op.scallop;
      if (scallop != null && scallop <= 0.0) errors.push('Operation "${op.id}" scallop must be positive');
      if (pitch != null && pitch <= 0.0) errors.push('Operation "${op.id}" pitch must be positive');
      if (grooveWidth != null && grooveWidth <= 0.0) errors.push('Operation "${op.id}" groove_width must be positive');
      if (zStart != null && zEnd != null && zStart <= zEnd) {
        errors.push('Operation "${op.id}" z_start must be above z_end');
      }
      // A setup turned onto its side sees another stock dimension as its height and width.
      final first = job.setups.length > 0 ? job.setups[0] : null;
      final setup = job.setups.find(s -> s.id == op.setup) ?? first;
      final turned = setup != null && (setup.indexAxis != null
        || (setup.orientation != "top" && setup.orientation != "bottom" && setup.orientation != "lathe_z"));
      final largest = Math.max(job.stock.x, Math.max(job.stock.y, job.stock.z));
      final limitX = turned ? largest : job.stock.x;
      final limitY = turned ? largest : job.stock.y;
      final limitZ = turned ? largest : job.stock.z;
      if (depth != null && depth > limitZ + 1e-6) {
        errors.push('Operation "${op.id}" depth (${round3(depth)}mm) exceeds stock thickness (${round3(limitZ)}mm)');
      }
      if (op.boundsX != null && (op.boundsX <= 0.0 || op.boundsX > limitX + 1e-6)) {
        errors.push('Operation "${op.id}" bounds_x (${round3(op.boundsX)}mm) exceeds stock x (${round3(limitX)}mm)');
      }
      if (op.boundsY != null && (op.boundsY <= 0.0 || op.boundsY > limitY + 1e-6)) {
        errors.push('Operation "${op.id}" bounds_y (${round3(op.boundsY)}mm) exceeds stock y (${round3(limitY)}mm)');
      }
    }
    for (setup in job.setups) {
      if (setup.safeZ <= 0.0) errors.push('Setup #${setup.id} safe_z must be positive');
    }
    return errors;
  }

  public static function summarizeJob(path:Null<String>, job:ParsedMachiningJob,
      attachment:Null<JsonValue>):JsonValue {
    final machine = job.machine;
    final machineJson:JsonValue = if (machine == null) {
      Null;
    } else {
      final spindle = machine.spindleOccurrence;
      obj([
        JsonField("tool_port", Text(machine.toolPort)),
        JsonField("work_origin_port", Text(machine.workOriginPort)),
        JsonField("spindle_occurrence", spindle == null ? Null : Text(spindle))
      ]);
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text(MachiningJobExtension.DOCUMENT_KIND)),
      JsonField("path", path == null ? Null : Text(path)),
      JsonField("label", Text(job.label)),
      JsonField("units", Text(job.units)),
      JsonField("part", textOrNull(job.part)),
      JsonField("machine", machineJson),
      JsonField("axes", List([
        for (a in job.axes) obj([
          JsonField("name", Text(a.name)),
          JsonField("joint", a.joint == null ? Null : Text(a.joint)),
          JsonField("stage", a.stage == null ? Null : Text(a.stage))
        ])
      ])),
      JsonField("stock", obj([
        JsonField("label", Text(job.stock.label)),
        JsonField("material", Text(job.stock.material)),
        JsonField("x", Number(round3(job.stock.x))),
        JsonField("y", Number(round3(job.stock.y))),
        JsonField("z", Number(round3(job.stock.z))),
        JsonField("origin", List([for (v in job.stock.origin) Number(round3(v))])),
        JsonField("diameter", numberOrNull(job.stock.diameter)),
        JsonField("length", numberOrNull(job.stock.length))
      ])),
      JsonField("setups", List([
        for (s in job.setups) obj([
          JsonField("id", Text(s.id)),
          JsonField("label", Text(s.label)),
          JsonField("work_offset", Text(s.workOffset)),
          JsonField("orientation", Text(s.orientation)),
          JsonField("index_axis", textOrNull(s.indexAxis)),
          JsonField("index_angle", numberOrNull(s.indexAngleDeg))
        ])
      ])),
      JsonField("envelope", obj([
        JsonField("x", Number(round3(job.envelopeX))),
        JsonField("y", Number(round3(job.envelopeY))),
        JsonField("z", Number(round3(job.envelopeZ)))
      ])),
      JsonField("tools", List([
        for (t in job.tools) obj([
          JsonField("id", Text(t.id)),
          JsonField("label", Text(t.label)),
          JsonField("catalog", textOrNull(t.catalog)),
          JsonField("diameter", numberOrNull(t.diameter)),
          JsonField("flutes", t.flutes == null ? Null : Integer(t.flutes)),
          JsonField("rpm", numberOrNull(t.rpm))
        ])
      ])),
      JsonField("operations", List([
        for (op in job.operations) obj([
          JsonField("id", Text(op.id)),
          JsonField("label", Text(op.label)),
          JsonField("kind", Text(op.kind)),
          JsonField("tool", Text(op.toolId)),
          JsonField("feedrate", numberOrNull(op.feedrate)),
          JsonField("depth", numberOrNull(op.depth)),
          JsonField("stepdown", numberOrNull(op.stepdown)),
          JsonField("bounds_x", numberOrNull(op.boundsX)),
          JsonField("bounds_y", numberOrNull(op.boundsY)),
          JsonField("face", textOrNull(op.face)),
          JsonField("feature", textOrNull(op.feature)),
          JsonField("setup", textOrNull(op.setup))
        ])
      ]))
    ];
    if (attachment != null) fields.push(JsonField("attachment", attachment));
    return obj(fields);
  }

  static function portExists(assembly:EvaluatedAssembly, portRef:String):Bool {
    if (assembly.ports.exists(p -> p.name == portRef)) return true;
    final split = portRef.splitOnce(".");
    if (split == null) return false;
    final occ = assembly.occurrence(split.before.trim());
    if (occ == null) return false;
    final portName = split.after.trim();
    return occ.blueprint?.port(portName) != null;
  }

  static function numericInput(val:Null<Value>):Null<Float> {
    if (val == null) return null;
    return switch val {
      case Number(n, _): Math.isFinite(n) ? n : null;
      default: null;
    };
  }

  static function evalExpr(expr:Expression):Result<Value, String> {
    final eval = Evaluator(ComponentAssembly.context(), ["v" => expr]);
    return eval.resolve("v").mapErr(e -> '$e');
  }

  static function requireString(block:Block, name:String, owner:String):Result<String, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    return switch field.expression {
      case Text(s) if (s.trim() != ""): Ok(s.trim());
      default: Err('$owner.$name must be a non-empty string');
    };
  }

  static function optionalString(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function requireStringOrRef(block:Block, name:String, owner:String):Result<String, String> {
    final value = optionalStringOrRef(block, name);
    return value != null ? Ok(value) : Err('$owner missing required string or #reference field "$name"');
  }

  static function optionalStringOrRef(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      case Reference(id) if (id.trim() != ""): id.trim();
      default: null;
    };
  }

  static function requireFloat(block:Block, name:String, owner:String):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): Ok(n);
      default: Err('$owner.$name must evaluate to a finite number');
    };
  }

  static function requireLengthMm(block:Block, name:String, owner:String, bareScale:Float):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required length field "$name"');
    return exprToLengthMm(field.expression, '$owner.$name', bareScale);
  }

  static function optionalLengthMm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return exprToLengthMm(field.expression, '$owner.$name', bareScale).map(v -> (v:Null<Float>));
  }

  static function optionalVec3Mm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok([0.0, 0.0, 0.0]);
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  static function exprToLengthMm(expr:Expression, label:String, bareScale:Float):Result<Float, String> {
    final val = try evalExpr(expr).mapErr(e -> '$label: $e');
    return switch val {
      case Number(n, "length") if (Math.isFinite(n)): Ok(n);
      case Number(n, "") if (Math.isFinite(n)): Ok(n * bareScale);
      default: Err('$label must evaluate to a length quantity or number');
    };
  }

  static function textOrNull(value:Null<String>):JsonValue return value == null ? Null : Text(value);

  static function numberOrNull(value:Null<Float>):JsonValue return value == null ? Null : Number(round3(value));

  public static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  static function round3(v:Float):Float return v.roundTo(3);
}
