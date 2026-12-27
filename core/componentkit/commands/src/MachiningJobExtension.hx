package componentkit.commands;

import componentkit.commands.DocumentKindContribution.DocumentKindCheckResult;
import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import componentkit.commands.ExtensionCatalog.MateriaExtension;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Machine port and spindle occurrence bindings declared inside a `machiningJob` document. */
struct MachiningJobMachineBindings {
  public final toolPort:String;
  public final workOriginPort:String;
  public final spindleOccurrence:Null<String>;
}

/** Kinematic axis-to-joint/stage binding declared inside a `machiningJob` document. */
struct MachiningJobAxisBinding {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Stock blank dimensions (in mm) and material declared inside a `machiningJob` document. */
struct MachiningJobStock {
  public final label:String;
  public final material:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final origin:Array<Float>;
}

/** Cutting tool definition (dimensions in mm) declared inside a `machiningJob` document. */
struct MachiningJobTool {
  public final id:String;
  public final label:String;
  public final diameter:Float;
  public final flutes:Int;
  public final rpm:Float;
}

/** Cutting operation (depths/bounds in mm) declared inside a `machiningJob` document. */
struct MachiningJobOperation {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final toolId:String;
  public final feedrate:Float;
  public final depth:Float;
  public final stepdown:Null<Float>;
  public final boundsX:Null<Float>;
  public final boundsY:Null<Float>;
}

/** Construction payload for `MachiningJobAttachment`. */
typedef MachiningJobAttachmentSpec = {
  path:Null<String>,
  label:String,
  units:String,
  assemblyName:Null<String>,
  machine:Null<MachiningJobMachineBindings>,
  axes:Array<MachiningJobAxisBinding>,
  stock:MachiningJobStock,
  tools:Array<MachiningJobTool>,
  operations:Array<MachiningJobOperation>,
  envelopeX:Float,
  envelopeY:Float,
  envelopeZ:Float
}

/**
 * Pure-data runtime attachment capability produced when a `.job.hxon` machining job is attached
 * to a project session, ready for Play Mode and MuJoCo execution without UI or physics coupling.
 */
class MachiningJobAttachment implements ExtensionCapability {
  public final path:Null<String>;
  public final label:String;
  public final units:String;
  public final assemblyName:Null<String>;
  public final machine:Null<MachiningJobMachineBindings>;
  public final axes:Array<MachiningJobAxisBinding>;
  public final stock:MachiningJobStock;
  public final tools:Array<MachiningJobTool>;
  public final operations:Array<MachiningJobOperation>;
  public final envelopeX:Float;
  public final envelopeY:Float;
  public final envelopeZ:Float;

  public function new(spec:MachiningJobAttachmentSpec) {
    path = spec.path;
    label = spec.label;
    units = spec.units;
    assemblyName = spec.assemblyName;
    machine = spec.machine;
    axes = spec.axes;
    stock = spec.stock;
    tools = spec.tools;
    operations = spec.operations;
    envelopeX = spec.envelopeX;
    envelopeY = spec.envelopeY;
    envelopeZ = spec.envelopeZ;
  }

  /** Look up a declared cutting tool by `#id`. */
  public function toolById(id:String):Null<MachiningJobTool> return tools.find(t -> t.id == id);

  /** Look up a declared axis binding (`"x"`, `"y"`, or `"z"`). */
  public function axis(name:String):Null<MachiningJobAxisBinding> {
    final lower = name.trim().toLowerCase();
    return axes.find(a -> a.name == lower);
  }
}

private typedef ParsedMachiningJob = {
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
}

/**
 * Built-in pure-data `MateriaExtension` for `"machining-job"` (`*.job.hxon`) overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates
 * target port/occurrence/joint bindings and cutting-envelope travel limits against an evaluated
 * ADR-006 `EvaluatedAssembly`.
 */
class MachiningJobExtension implements MateriaExtension {
  public static inline final EXTENSION_ID = "materia.machining-job";
  public static inline final DOCUMENT_KIND = "machining-job";

  final docKind = MachiningJobDocumentKind();

  public function new() {}

  public function id():String return EXTENSION_ID;

  public function documentKinds():Array<DocumentKindContribution> return [docKind];
}

/** `DocumentKindContribution` for `"machining-job"` (`*.job.hxon`, root block `machiningJob`). */
class MachiningJobDocumentKind implements DocumentKindContribution {
  static final VALID_OP_KINDS = ["facing", "pocket", "profile", "drill"];
  static final VALID_AXES = ["x", "y", "z"];

  public function new() {}

  public function kind():String return MachiningJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool return path.toLowerCase().endsWith(".job.hxon");

  public function matchesRoot(rootKind:String):Bool return rootKind == "machiningJob";

  public function check(path:Null<String>, source:String):Result<DocumentKindCheckResult, String> {
    final parsed = switch parseJob(source) {
      case Ok(job): job;
      case Err(problem):
        return Ok(DocumentKindCheckResult(kind(), false, null, [problem]));
    };
    final errors = validateStandalone(parsed);
    return Ok(DocumentKindCheckResult(kind(), errors.length == 0, summarizeJob(path, parsed, null), errors));
  }

  public function inspect(path:Null<String>, source:String):Result<JsonValue, String> {
    final parsed = try parseJob(source);
    return Ok(summarizeJob(path, parsed, null));
  }

  public function validateAttachment(path:Null<String>, source:String,
      assembly:EvaluatedAssembly):Result<DocumentKindCheckResult, String> {
    final parsed = switch parseJob(source) {
      case Ok(job): job;
      case Err(problem):
        return Ok(DocumentKindCheckResult(kind(), false, null, [problem]));
    };
    final checked = validateAgainstAssembly(parsed, assembly);
    final attachmentJson = obj([
      JsonField("assembly", Text(assembly.name)),
      JsonField("axes", List(checked.axisChecks))
    ]);
    return Ok(DocumentKindCheckResult(kind(), checked.errors.length == 0,
      summarizeJob(path, parsed, attachmentJson), checked.errors));
  }

  public function buildAttachmentPayload(path:Null<String>, source:String,
      assembly:Null<EvaluatedAssembly>):Result<Null<ExtensionCapability>, String> {
    final parsed = try parseJob(source);
    final errors = assembly != null
      ? validateAgainstAssembly(parsed, assembly).errors
      : validateStandalone(parsed);
    if (errors.length > 0) return Err(errors.join("; "));
    final attachment:ExtensionCapability = MachiningJobAttachment({
      path: path,
      label: parsed.label,
      units: parsed.units,
      assemblyName: assembly?.name,
      machine: parsed.machine,
      axes: parsed.axes.copy(),
      stock: parsed.stock,
      tools: parsed.tools.copy(),
      operations: parsed.operations.copy(),
      envelopeX: parsed.envelopeX,
      envelopeY: parsed.envelopeY,
      envelopeZ: parsed.envelopeZ
    });
    return Ok(attachment);
  }

  static function validateAgainstAssembly(parsed:ParsedMachiningJob, assembly:EvaluatedAssembly):{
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
              if (tool.rpm > maxRpm + 1e-6) {
                errors.push('Tool #${tool.id} (${tool.rpm} rpm) exceeds spindle #${m.spindleOccurrence} maxRpm (${maxRpm} rpm)');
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

  static function parseJob(source:String):Result<ParsedMachiningJob, String> {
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
          final sx = try requireLengthMm(child, "x", "stock", unitScale);
          final sy = try requireLengthMm(child, "y", "stock", unitScale);
          final sz = try requireLengthMm(child, "z", "stock", unitScale);
          final origin = try optionalVec3Mm(child, "origin", "stock", unitScale);
          stock = MachiningJobStock(stockLabel, material, sx, sy, sz, origin);
        case "tool":
          final tid = child.id;
          if (tid == null || tid.trim() == "") return Err("tool block requires an #id");
          if (toolsById.exists(tid)) return Err('Duplicate tool #$tid');
          final tLabel = child.labels.length > 0 ? child.labels[0].trim() : tid;
          final diameter = try requireLengthMm(child, "diameter", 'tool #$tid', unitScale);
          final flutesRaw = try requireFloat(child, "flutes", 'tool #$tid');
          final flutes = flutesRaw.round().toInt();
          if (flutes < 1 || Math.abs(flutesRaw - flutes) > 1e-6) {
            return Err('tool #$tid flutes must be a positive integer');
          }
          final rpm = try requireFloat(child, "rpm", 'tool #$tid');
          final t = MachiningJobTool(tid, tLabel, diameter, flutes, rpm);
          toolsById.set(tid, t);
          tools.push(t);
        case "operation":
          final opId = child.id ?? (if (child.labels.length > 0) child.labels[0].trim() else "");
          if (opId == "") return Err("operation block requires a label or #id");
          if (seenOps.exists(opId)) return Err('Duplicate operation "$opId"');
          seenOps.set(opId, true);
          final opLabel = child.labels.length > 0 ? child.labels[0].trim() : opId;
          final opKind = (try requireString(child, "kind", 'operation "$opId"')).toLowerCase();
          if (!VALID_OP_KINDS.contains(opKind)) {
            return Err('operation "$opId" has unknown kind "$opKind" (expected ${VALID_OP_KINDS.join(", ")})');
          }
          final toolRef = try requireStringOrRef(child, "tool", 'operation "$opId"');
          if (!toolsById.exists(toolRef)) {
            return Err('operation "$opId" references unknown tool #$toolRef');
          }
          final feedrate = try requireFloat(child, "feedrate", 'operation "$opId"');
          final depth = try requireLengthMm(child, "depth", 'operation "$opId"', unitScale);
          final stepdown = try optionalLengthMm(child, "stepdown", 'operation "$opId"', unitScale);
          final boundsX = try optionalLengthMm(child, "bounds_x", 'operation "$opId"', unitScale);
          final boundsY = try optionalLengthMm(child, "bounds_y", 'operation "$opId"', unitScale);
          operations.push(MachiningJobOperation(opId, opLabel, opKind, toolRef, feedrate, depth, stepdown,
            boundsX, boundsY));
        default:
          return Err('Unknown block "${child.kind}" inside machiningJob');
      }
    }

    if (stock == null) return Err("machiningJob requires a stock block");
    if (tools.length == 0) return Err("machiningJob requires at least one tool block");
    if (operations.length == 0) return Err("machiningJob requires at least one operation block");

    var envX = stock.x;
    var envY = stock.y;
    var envZ = stock.z;
    for (op in operations) {
      if (op.boundsX != null && op.boundsX > envX) envX = op.boundsX;
      if (op.boundsY != null && op.boundsY > envY) envY = op.boundsY;
      if (op.depth > envZ) envZ = op.depth;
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
      envelopeZ: envZ
    });
  }

  static function validateStandalone(job:ParsedMachiningJob):Array<String> {
    final errors:Array<String> = [];
    if (job.stock.x <= 0.0 || job.stock.y <= 0.0 || job.stock.z <= 0.0) {
      errors.push("Stock dimensions x, y, and z must be positive");
    }
    for (t in job.tools) {
      if (t.diameter <= 0.0) errors.push('Tool #${t.id} diameter must be positive');
      if (t.rpm <= 0.0) errors.push('Tool #${t.id} rpm must be positive');
    }
    for (op in job.operations) {
      if (op.feedrate <= 0.0) errors.push('Operation "${op.id}" feedrate must be positive');
      if (op.depth <= 0.0) errors.push('Operation "${op.id}" depth must be positive');
      if (op.stepdown != null && op.stepdown <= 0.0) {
        errors.push('Operation "${op.id}" stepdown must be positive');
      }
      if (op.depth > job.stock.z + 1e-6) {
        errors.push('Operation "${op.id}" depth (${round3(op.depth)}mm) exceeds stock thickness (${round3(job.stock.z)}mm)');
      }
      if (op.boundsX != null && (op.boundsX <= 0.0 || op.boundsX > job.stock.x + 1e-6)) {
        errors.push('Operation "${op.id}" bounds_x (${round3(op.boundsX)}mm) exceeds stock x (${round3(job.stock.x)}mm)');
      }
      if (op.boundsY != null && (op.boundsY <= 0.0 || op.boundsY > job.stock.y + 1e-6)) {
        errors.push('Operation "${op.id}" bounds_y (${round3(op.boundsY)}mm) exceeds stock y (${round3(job.stock.y)}mm)');
      }
    }
    return errors;
  }

  static function summarizeJob(path:Null<String>, job:ParsedMachiningJob,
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
        JsonField("origin", List([for (v in job.stock.origin) Number(round3(v))]))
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
          JsonField("diameter", Number(round3(t.diameter))),
          JsonField("flutes", Integer(t.flutes)),
          JsonField("rpm", Number(round3(t.rpm)))
        ])
      ])),
      JsonField("operations", List([
        for (op in job.operations) obj([
          JsonField("id", Text(op.id)),
          JsonField("label", Text(op.label)),
          JsonField("kind", Text(op.kind)),
          JsonField("tool", Text(op.toolId)),
          JsonField("feedrate", Number(round3(op.feedrate))),
          JsonField("depth", Number(round3(op.depth))),
          JsonField("stepdown", op.stepdown == null ? Null : Number(round3(op.stepdown))),
          JsonField("bounds_x", op.boundsX == null ? Null : Number(round3(op.boundsX))),
          JsonField("bounds_y", op.boundsY == null ? Null : Number(round3(op.boundsY)))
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

  static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  static function round3(v:Float):Float return v.roundTo(3);
}
