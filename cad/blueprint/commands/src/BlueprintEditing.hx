package materia.cad.blueprint.commands;

import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.BlueprintCommandService;
import haxeon.mcp.CommandError;
import materia.material.MaterialLibrary;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Value;

/** The `.assembly.hxon` text after one edit, and the `#id` of the block added or changed. */
struct BlueprintEdited {
  public final source:String;
  public final id:Null<String>;
}

/** The source edits behind `blueprint.edit`, over the lossless `ComponentAssembly` helpers. */
class BlueprintEditing {
  static final MATE_KINDS:ReadonlyArray<String> = [
    "fixed",
    "coaxial",
    "planar",
    "parallel",
    "perpendicular",
    "distance",
    "angle",
    "revolute",
    "prismatic"
  ];
  static final PATTERN_KINDS:ReadonlyArray<String> = ["linear", "circular", "grid", "mirror"];

  public static function apply(source:String, registry:ComponentRegistry,
      request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    _ = try checkModeFields(request);
    return switch request.mode {
      case "insert": insert(source, registry, request);
      case "add_mate": addMate(source, request);
      case "add_pattern": addPattern(source, request);
      case "set_param": setParam(source, registry, request);
      case "set_material": setMaterial(source, request);
      default: Err(invalid('Unknown mode "${request.mode}"'));
    };
  }

  /** Refuses a field that belongs to another mode, which would otherwise be ignored. */
  static function checkModeFields(request:BlueprintEditRequest):Result<Bool, CommandError> {
    final mode = request.mode;
    final inserting = mode == "insert";
    final mating = mode == "add_mate";
    final patterning = mode == "add_pattern";
    final adding = inserting || mating || patterning;
    final stray:Array<String> = [];
    function refuse(name:String, given:Bool, allowed:Bool):Void {
      if (given && !allowed) stray.push(name);
    }
    refuse("componentId", request.componentId != null, inserting);
    refuse("id", request.id != null, adding || mode == "set_material");
    refuse("label", request.label != null, adding);
    refuse("positionMm", request.positionMm != null, inserting);
    refuse("inputs", request.inputs != null, inserting);
    refuse("kind", request.kind != null, mating || patterning);
    refuse("fromInstance", request.fromInstance != null, mating);
    refuse("fromPort", request.fromPort != null, mating);
    refuse("toInstance", request.toInstance != null, mating);
    refuse("toPort", request.toPort != null, mating);
    refuse("offsetMm", request.offsetMm != null, mating);
    refuse("angleDeg", request.angleDeg != null, mating);
    refuse("mateAxis", request.mateAxis != null, mating);
    refuse("min", request.min != null, mating);
    refuse("max", request.max != null, mating);
    refuse("sourceOccurrence", request.sourceOccurrence != null, patterning);
    refuse("count", request.count != null, patterning);
    refuse("spacingMm", request.spacingMm != null, patterning);
    refuse("axis", request.axis != null, patterning);
    refuse("count2", request.count2 != null, patterning);
    refuse("spacing2Mm", request.spacing2Mm != null, patterning);
    refuse("axis2", request.axis2 != null, patterning);
    refuse("centerMm", request.centerMm != null, patterning);
    refuse("totalAngleDeg", request.totalAngleDeg != null, patterning);
    refuse("planeOriginMm", request.planeOriginMm != null, patterning);
    refuse("planeNormal", request.planeNormal != null, patterning);
    refuse("name", request.name != null, mode == "set_param");
    refuse("value", request.value != null, mode == "set_param");
    refuse("material", request.material != null, mode == "set_material");
    return stray.length == 0 ? Ok(true) : Err(invalid('Mode $mode does not take ${stray.join(", ")}'));
  }

  static function insert(source:String, registry:ComponentRegistry,
      request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    final componentId = try needed(request.mode, "componentId", request.componentId);
    final position = try vector("positionMm", request.positionMm);
    final inputs = Map<String, Value>();
    for (entry in request.inputs ?? []) {
      inputs.set(entry.name, try BlueprintCommandHandler.parseOverrideValue(entry.value).mapErr(invalid));
    }
    final added = try ComponentAssembly.insertComponent(source, registry, componentId,
      request.label ?? request.id ?? componentId,
      InsertComponentOptions(id: request.id, x: position == null ? 0.0 : position[0],
      y: position == null ? 0.0 : position[1],
      z: position == null ? 0.0 : position[2], inputs:))
      .mapErr(failed);
    return Ok(BlueprintEdited(added.source, added.id));
  }

  static function addMate(source:String, request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    final mode = request.mode;
    final kind = try needed(mode, "kind", request.kind);
    if (!MATE_KINDS.contains(kind))
      return Err(invalid('Unknown mate kind "$kind" (expected: ${MATE_KINDS.join(", ")})'));
    final from = try needed(mode, "fromInstance", request.fromInstance);
    final fromPort = try needed(mode, "fromPort", request.fromPort);
    final to = try needed(mode, "toInstance", request.toInstance);
    final toPort = try needed(mode, "toPort", request.toPort);
    final jointed = kind == "revolute" || kind == "prismatic";
    if (!jointed && (request.mateAxis != null || request.min != null || request.max != null))
      return Err(invalid('A $kind mate does not take mateAxis, min or max'));
    final offset = request.offsetMm;
    final angle = request.angleDeg;
    if (kind == "distance" && offset == null) return Err(invalid("A distance mate needs offsetMm"));
    if (kind == "angle" && angle == null) return Err(invalid("An angle mate needs angleDeg"));
    final shift:Null<Array<Float>> = offset == null || kind == "distance" ? null : [0.0, 0.0, offset];
    final roll:Null<Float> = kind == "angle" ? null : angle;

    // A fixed mate also clears the moved occurrence's authored pose, so that the mate places it.
    if (kind == "fixed") {
      final snapped = try ComponentAssembly.snapMate(source, from, fromPort, to, toPort,
        {id: request.id, label: request.label, roll: roll, offset: shift}).mapErr(failed);
      return Ok(BlueprintEdited(snapped.source, snapped.id));
    }
    final added = try ComponentAssembly.addMate(source, from, fromPort, to, toPort, {
      kind: kind,
      id: request.id,
      label: request.label,
      axis: request.mateAxis,
      min: request.min,
      max: request.max,
      roll: roll,
      offset: shift
    }).mapErr(failed);
    var edited = added.source;
    if (kind == "distance" && offset != null) edited = try setMateField(edited, added.id, "distance", '${offset}mm');
    if (kind == "angle" && angle != null) edited = try setMateField(edited, added.id, "angle", '${angle}deg');
    return Ok(BlueprintEdited(edited, added.id));
  }

  static function setMateField(source:String, mateId:String, name:String,
      expression:String):Result<String, CommandError> {
    final doc = try Document.parse(source).mapErr(error -> failed(error.describe(source)));
    final mate = doc.byId(mateId);
    if (mate == null) return Err(failed('Missing mate #$mateId'));
    return switch doc.setField(mate, name, expression) {
      case Ok(next): Ok(next.source);
      case Err(problem): Err(failed(problem.describe(source)));
    };
  }

  static function addPattern(source:String, request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    final mode = request.mode;
    final kind = try needed(mode, "kind", request.kind);
    if (!PATTERN_KINDS.contains(kind))
      return Err(invalid('Unknown pattern kind "$kind" (expected: ${PATTERN_KINDS.join(", ")})'));
    final occurrence = try needed(mode, "sourceOccurrence", request.sourceOccurrence);
    _ = try checkPatternFields(kind, request);
    final added = try ComponentAssembly.addPattern(source, kind == "grid" ? "linear" : kind, occurrence, {
      id: request.id,
      label: request.label,
      count: request.count,
      spacingMm: request.spacingMm,
      axis: try vector("axis", request.axis),
      count2: request.count2,
      spacing2Mm: request.spacing2Mm,
      axis2: try vector("axis2", request.axis2),
      centerMm: try vector("centerMm", request.centerMm),
      totalAngleDeg: request.totalAngleDeg,
      planeOriginMm: try vector("planeOriginMm", request.planeOriginMm),
      planeNormal: try vector("planeNormal", request.planeNormal)
    }).mapErr(failed);
    return Ok(BlueprintEdited(added.source, added.id));
  }

  static function checkPatternFields(kind:String, request:BlueprintEditRequest):Result<Bool, CommandError> {
    final mirrored = kind == "mirror";
    final circular = kind == "circular";
    final grid = kind == "grid";
    final stray:Array<String> = [];
    function refuse(name:String, given:Bool, allowed:Bool):Void {
      if (given && !allowed) stray.push(name);
    }
    refuse("count", request.count != null, !mirrored);
    refuse("spacingMm", request.spacingMm != null, !mirrored && !circular);
    refuse("axis", request.axis != null, !mirrored);
    refuse("count2", request.count2 != null, grid);
    refuse("spacing2Mm", request.spacing2Mm != null, grid);
    refuse("axis2", request.axis2 != null, grid);
    refuse("centerMm", request.centerMm != null, circular);
    refuse("totalAngleDeg", request.totalAngleDeg != null, circular);
    refuse("planeOriginMm", request.planeOriginMm != null, mirrored);
    refuse("planeNormal", request.planeNormal != null, mirrored);
    if (stray.length > 0) return Err(invalid('A $kind pattern does not take ${stray.join(", ")}'));
    if (!mirrored && request.count == null) return Err(invalid('A $kind pattern needs count'));
    if (!mirrored && !circular && request.spacingMm == null) return Err(invalid('A $kind pattern needs spacingMm'));
    if (grid && (request.count2 == null || request.spacing2Mm == null))
      return Err(invalid("A grid pattern needs count2 and spacing2Mm"));
    return Ok(true);
  }

  static function setParam(source:String, registry:ComponentRegistry,
      request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    final name = try needed(request.mode, "name", request.name);
    final value = try needed(request.mode, "value", request.value);
    final current = try ComponentAssembly.open(source, registry).mapErr(failed);
    final param = current.param(name);
    if (param == null) return Err(CommandError("unknown_param", 'Unknown assembly parameter "$name"'));
    if (param.formula)
      return Err(failed('Parameter "$name" is a formula; edit the expression in HXON'));
    final edited = try BlueprintCommandHandler.applyParamOverrides(source, registry,
      [BlueprintParamOverride(name, value)]).mapErr(failed);
    return Ok(BlueprintEdited(edited, param.id));
  }

  static function setMaterial(source:String, request:BlueprintEditRequest):Result<BlueprintEdited, CommandError> {
    final id = try needed(request.mode, "id", request.id);
    final asked = try needed(request.mode, "material", request.material);
    final material = MaterialLibrary.resolve(asked);
    if (material == null) return Err(CommandError("unknown_material", 'Unknown material "$asked"'));
    final edited = try ComponentAssembly.setInput(source, id, "material", Value.Text(material.id)).mapErr(failed);
    return Ok(BlueprintEdited(edited, id));
  }

  static function needed(mode:String, field:String, value:Null<String>):Result<String, CommandError>
    return value == null ? Err(invalid('Mode $mode needs $field')) : Ok(value);

  static function vector(field:String, value:Null<Array<Float>>):Result<Null<Array<Float>>, CommandError>
    return value != null && value.length != 3 ? Err(invalid('$field must be [x, y, z]')) : Ok(value);

  static function invalid(message:String):CommandError return CommandError("invalid_input", message);

  static function failed(message:String):CommandError return CommandError("invalid_edit", message);
}
