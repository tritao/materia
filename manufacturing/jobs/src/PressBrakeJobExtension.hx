package materia.jobs;

import materia.component.extensions.DocumentKindContribution.CycleTimeEstimate;
import materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult;
import materia.component.extensions.DocumentKindContribution;
import materia.component.extensions.ExtensionCapability;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.json.JsonField;
import std.json.JsonValue;

/** Machine port and occurrence bindings declared inside a `pressBrakeJob` document. */
struct PressBrakeMachineBindings {
  public final diePort:String;
  public final backgaugePort:String;
  public final ramOccurrence:Null<String>;
}

/** Kinematic backgauge/ram axis-to-joint/stage binding declared inside a `pressBrakeJob` document. */
struct PressBrakeAxisBinding {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Sheet-metal blank specification (dimensions in mm, UTS in MPa) declared inside a `pressBrakeJob` document. */
struct PressBrakeSheet {
  public final label:String;
  public final material:String;
  public final thicknessMm:Float;
  public final widthMm:Float;
  public final lengthMm:Float;
  public final tensileMpa:Float;
}

/** Single bending station (angles in deg, dimensions in mm, tonnage in metric tonnes). */
struct PressBrakeBendStation {
  public final id:String;
  public final label:String;
  public final angleDeg:Float;
  public final bendLengthMm:Float;
  public final vDieOpeningMm:Float;
  public final punchRadiusMm:Float;
  public final backgaugeXMm:Float;
  public final backgaugeRMm:Float;
  public final ramStrokeMm:Float;
  public final bendSpeedMmS:Float;
  public final dwellS:Float;
  public final requiredTonnageT:Float;
}

/** Construction payload for `PressBrakeJobAttachment`. */
typedef PressBrakeJobAttachmentSpec = {
  path:Null<String>,
  label:String,
  units:String,
  assemblyName:Null<String>,
  machine:Null<PressBrakeMachineBindings>,
  axes:Array<PressBrakeAxisBinding>,
  sheet:PressBrakeSheet,
  bends:Array<PressBrakeBendStation>,
  maxTonnageT:Float,
  maxStrokeMm:Float,
  maxBendLengthMm:Float
}

/**
 * Pure-data runtime attachment capability produced when a `pressBrakeJob` `.job.hxon` / `.bend.hxon`
 * document is attached to a project session, ready for Play Mode and MuJoCo press-brake execution.
 */
class PressBrakeJobAttachment implements ExtensionCapability {
  public final path:Null<String>;
  public final label:String;
  public final units:String;
  public final assemblyName:Null<String>;
  public final machine:Null<PressBrakeMachineBindings>;
  public final axes:Array<PressBrakeAxisBinding>;
  public final sheet:PressBrakeSheet;
  public final bends:Array<PressBrakeBendStation>;
  public final maxTonnageT:Float;
  public final maxStrokeMm:Float;
  public final maxBendLengthMm:Float;

  public function new(spec:PressBrakeJobAttachmentSpec) {
    path = spec.path;
    label = spec.label;
    units = spec.units;
    assemblyName = spec.assemblyName;
    machine = spec.machine;
    axes = spec.axes;
    sheet = spec.sheet;
    bends = spec.bends;
    maxTonnageT = spec.maxTonnageT;
    maxStrokeMm = spec.maxStrokeMm;
    maxBendLengthMm = spec.maxBendLengthMm;
  }

  /** Look up a declared axis binding (`"x"`, `"r"`, or `"ram"`). */
  public function axis(name:String):Null<PressBrakeAxisBinding> {
    final lower = name.trim().toLowerCase();
    return axes.find(a -> a.name == lower);
  }
}

private typedef ParsedPressBrakeJob = {
  final label:String;
  final units:String;
  final machine:Null<PressBrakeMachineBindings>;
  final axes:Array<PressBrakeAxisBinding>;
  final sheet:PressBrakeSheet;
  final bends:Array<PressBrakeBendStation>;
  final maxTonnageT:Float;
  final maxStrokeMm:Float;
  final maxBendLengthMm:Float;
}

/**
 * Built-in pure-data metadata and document kind factory for `"press-brake-job"` (`*.job.hxon` /
 * `*.bend.hxon` with `pressBrakeJob` root) overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates sheet-metal
 * air-bending tonnage, V-die opening ratio, bed length, ram stroke, and backgauge X/R travel envelopes
 * against an evaluated ADR-006 `EvaluatedAssembly`.
 */
class PressBrakeJobExtension {
  public static inline final EXTENSION_ID = "materia.press-brake-job";
  public static inline final DOCUMENT_KIND = "press-brake-job";

  public static function documentKind():DocumentKindContribution return PressBrakeJobDocumentKind();
}

/** `DocumentKindContribution` for `"press-brake-job"` (`*.job.hxon` / `*.bend.hxon`, root block `pressBrakeJob`). */
class PressBrakeJobDocumentKind implements DocumentKindContribution {
  static final VALID_AXES:ReadonlyArray<String> = ["x", "r", "ram"];
  static inline final AIR_BEND_FACTOR = 1.33;
  static inline final KN_PER_TONNE = 9.80665;

  public function new() {}

  public function kind():String return PressBrakeJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool {
    final lower = path.toLowerCase();
    return lower.endsWith(".job.hxon") || lower.endsWith(".bend.hxon");
  }

  public function matchesRoot(rootKind:String):Bool return rootKind == "pressBrakeJob";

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
    final attachmentJson = JobDocumentHelpers.obj([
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
    final attachment:ExtensionCapability = PressBrakeJobAttachment({
      path: path,
      label: parsed.label,
      units: parsed.units,
      assemblyName: assembly?.name,
      machine: parsed.machine,
      axes: parsed.axes.copy(),
      sheet: parsed.sheet,
      bends: parsed.bends.copy(),
      maxTonnageT: parsed.maxTonnageT,
      maxStrokeMm: parsed.maxStrokeMm,
      maxBendLengthMm: parsed.maxBendLengthMm
    });
    return Ok(attachment);
  }

  /** Standard metric air-bending force in metric tonnes: `(1.33 * UTS_MPa * L_mm * t_mm^2) / (1000 * V_mm * 9.80665)`. */
  public static function computeAirBendTonnageT(tensileMpa:Float, bendLengthMm:Float, thicknessMm:Float,
      vDieOpeningMm:Float):Float {
    if (vDieOpeningMm <= 0.0 || thicknessMm <= 0.0 || bendLengthMm <= 0.0 || tensileMpa <= 0.0) return 0.0;
    final forceKn = (AIR_BEND_FACTOR * tensileMpa * bendLengthMm * thicknessMm * thicknessMm)
      / (1000.0 * vDieOpeningMm);
    return forceKn / KN_PER_TONNE;
  }

  static function defaultTensileMpa(material:String):Float {
    final m = material.trim().toLowerCase();
    if (m.contains("stainless") || m.contains("304") || m.contains("316")) return 600.0;
    if (m.contains("aluminum") || m.contains("aluminium") || m.contains("5052") || m.contains("6061")) return 230.0;
    if (m.contains("copper") || m.contains("brass")) return 280.0;
    return 420.0;
  }

  static function validateAgainstAssembly(parsed:ParsedPressBrakeJob, assembly:EvaluatedAssembly):{
    errors:Array<String>,
    axisChecks:Array<JsonValue>
  } {
    final errors = validateStandalone(parsed);
    final axisChecks:Array<JsonValue> = [];

    if (parsed.machine != null) {
      final m = parsed.machine;
      if (!JobDocumentHelpers.portExists(assembly, m.diePort)) {
        errors.push('Unknown die_port "${m.diePort}" in assembly "${assembly.name}"');
      }
      if (!JobDocumentHelpers.portExists(assembly, m.backgaugePort)) {
        errors.push('Unknown backgauge_port "${m.backgaugePort}" in assembly "${assembly.name}"');
      }
      if (m.ramOccurrence != null) {
        final ramOcc = assembly.occurrence(m.ramOccurrence);
        if (ramOcc == null) {
          errors.push('Unknown ram_occurrence "#${m.ramOccurrence}" in assembly "${assembly.name}"');
        } else {
          final bedWidth = JobDocumentHelpers.numericInput(ramOcc.resolvedInputs.get("bendWidthMm"));
          if (bedWidth != null && parsed.maxBendLengthMm > bedWidth + 1e-6) {
            errors.push('Sheet bend length (${JobDocumentHelpers.round3(parsed.maxBendLengthMm)}mm) exceeds press #${m.ramOccurrence} bendWidthMm (${JobDocumentHelpers.round3(bedWidth)}mm)');
          }
          final maxTonnage = JobDocumentHelpers.numericInput(ramOcc.resolvedInputs.get("tonnageT"));
          if (maxTonnage != null && parsed.maxTonnageT > maxTonnage + 1e-6) {
            errors.push('Required bending tonnage (${JobDocumentHelpers.round3(parsed.maxTonnageT)}t) exceeds press #${m.ramOccurrence} capacity (${JobDocumentHelpers.round3(maxTonnage)}t)');
          }
          final maxStroke = JobDocumentHelpers.numericInput(ramOcc.resolvedInputs.get("strokeMm"));
          if (maxStroke != null && parsed.maxStrokeMm > maxStroke + 1e-6) {
            errors.push('Required ram stroke (${JobDocumentHelpers.round3(parsed.maxStrokeMm)}mm) exceeds press #${m.ramOccurrence} strokeMm (${JobDocumentHelpers.round3(maxStroke)}mm)');
          }
        }
      }
    }

    for (axis in parsed.axes) {
      var jointMin:Null<Float> = null;
      var jointMax:Null<Float> = null;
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
          jointMin = mate.min;
          jointMax = mate.max;
          sources.push('joint #$jointId [${JobDocumentHelpers.round3(mate.min)}, ${JobDocumentHelpers.round3(mate.max)}]mm');
        }
      }

      if (axis.stage != null) {
        final stageId = axis.stage;
        final occ = assembly.occurrence(stageId);
        if (occ == null) {
          errors.push('Axis "${axis.name}" references unknown stage occurrence "#$stageId" in assembly "${assembly.name}"');
        } else {
          final travel = JobDocumentHelpers.numericInput(occ.resolvedInputs.get("travel"));
          if (travel != null) {
            stageTravel = travel;
            sources.push('stage #$stageId travel=${JobDocumentHelpers.round3(travel)}mm');
          }
        }
      }

      var minVal = Math.POSITIVE_INFINITY;
      var maxVal = Math.NEGATIVE_INFINITY;
      var withinEnvelope = true;
      for (bend in parsed.bends) {
        final coord = switch axis.name {
          case "x": bend.backgaugeXMm;
          case "r": bend.backgaugeRMm;
          case "ram": bend.ramStrokeMm;
          default: 0.0;
        };
        if (coord < minVal) minVal = coord;
        if (coord > maxVal) maxVal = coord;
        if (jointMin != null && jointMax != null && (coord < jointMin - 1e-6 || coord > jointMax + 1e-6)) {
          withinEnvelope = false;
          errors.push('Backgauge axis "${axis.name}" limit exceeded: bend "${bend.id}" target ${JobDocumentHelpers.round3(coord)}mm outside [${JobDocumentHelpers.round3(jointMin)}, ${JobDocumentHelpers.round3(jointMax)}]mm');
        }
      }

      final requiredSpan = minVal <= maxVal ? (maxVal - minVal) : 0.0;
      final availableSpan:Null<Float> = if (jointMin != null && jointMax != null && stageTravel != null) {
        Math.min(jointMax - jointMin, stageTravel);
      } else if (jointMin != null && jointMax != null) {
        jointMax - jointMin;
      } else {
        stageTravel;
      };
      if (availableSpan != null && requiredSpan > availableSpan + 1e-6) {
        withinEnvelope = false;
        errors.push('Axis "${axis.name}" travel envelope exceeded: bends span ${JobDocumentHelpers.round3(requiredSpan)}mm, assembly provides ${JobDocumentHelpers.round3(availableSpan)}mm (${sources.join(", ")})');
      }
      axisChecks.push(JobDocumentHelpers.obj([
        JsonField("axis", Text(axis.name)),
        JsonField("joint", axis.joint == null ? Null : Text(axis.joint)),
        JsonField("stage", axis.stage == null ? Null : Text(axis.stage)),
        JsonField("requiredSpanMm", Number(JobDocumentHelpers.round3(requiredSpan))),
        JsonField("availableSpanMm", availableSpan == null ? Null : Number(JobDocumentHelpers.round3(availableSpan))),
        JsonField("withinEnvelope", Bool(withinEnvelope))
      ]));
    }

    return {errors: errors, axisChecks: axisChecks};
  }

  static function parseJob(source:String):Result<ParsedPressBrakeJob, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "pressBrakeJob") {
      return Err("Expected one pressBrakeJob root block");
    }
    final root = doc.roots[0];
    if (root.labels.length != 1 || root.labels[0].trim() == "") {
      return Err("pressBrakeJob block requires one non-empty label");
    }
    final versionVal = try JobDocumentHelpers.requireFloat(root, "version", "pressBrakeJob");
    if (versionVal != 1.0) return Err('Unsupported pressBrakeJob version $versionVal (expected 1)');
    final units = JobDocumentHelpers.optionalString(root, "units") ?? "mm";
    if (units != "mm" && units != "in") {
      return Err('Unsupported pressBrakeJob units "$units" (expected "mm" or "in")');
    }
    final unitScale = units == "in" ? 25.4 : 1.0;

    var machine:Null<PressBrakeMachineBindings> = null;
    final axes:Array<PressBrakeAxisBinding> = [];
    final seenAxes = Map<String, Bool>();
    var sheet:Null<PressBrakeSheet> = null;
    final rawBends:Array<{
      id:String,
      label:String,
      angleDeg:Float,
      bendLengthMm:Null<Float>,
      vDieOpeningMm:Float,
      punchRadiusMm:Float,
      backgaugeXMm:Float,
      backgaugeRMm:Float,
      ramStrokeMm:Null<Float>,
      bendSpeedMmS:Float,
      dwellS:Float
    }> = [];
    final seenBends = Map<String, Bool>();

    for (child in root.children) {
      switch child.kind {
        case "machine":
          if (machine != null) return Err("Duplicate machine block in pressBrakeJob");
          final diePort = try JobDocumentHelpers.requireString(child, "die_port", "machine");
          final bgPort = try JobDocumentHelpers.requireString(child, "backgauge_port", "machine");
          final ramOcc = JobDocumentHelpers.optionalStringOrRef(child, "ram_occurrence");
          machine = PressBrakeMachineBindings(diePort, bgPort, ramOcc);
        case "axis":
          if (child.labels.length != 1) return Err("axis block requires one label (x, r, or ram)");
          final axisName = child.labels[0].trim().toLowerCase();
          if (!VALID_AXES.contains(axisName)) {
            return Err('Invalid axis "$axisName" (expected x, r, or ram)');
          }
          if (seenAxes.exists(axisName)) return Err('Duplicate axis "$axisName"');
          seenAxes.set(axisName, true);
          final jointRef = JobDocumentHelpers.optionalStringOrRef(child, "joint");
          final stageRef = JobDocumentHelpers.optionalStringOrRef(child, "stage");
          if (jointRef == null && stageRef == null) {
            return Err('Axis "$axisName" must specify at least one of joint or stage');
          }
          axes.push(PressBrakeAxisBinding(axisName, jointRef, stageRef));
        case "sheet":
          if (sheet != null) return Err("Duplicate sheet block in pressBrakeJob");
          final sLabel = child.labels.length > 0 ? child.labels[0].trim() : "Sheet Blank";
          final material = try JobDocumentHelpers.requireString(child, "material", "sheet");
          final thickness = try JobDocumentHelpers.requireLengthMm(child, "thickness", "sheet", unitScale);
          final width = try JobDocumentHelpers.requireLengthMm(child, "width", "sheet", unitScale);
          final length = try JobDocumentHelpers.requireLengthMm(child, "length", "sheet", unitScale);
          final tensileRaw = try JobDocumentHelpers.optionalQuantity(child, "tensile_mpa", "sheet", "pressure",
            0.001);
          final tensileMpa = tensileRaw ?? defaultTensileMpa(material);
          sheet = PressBrakeSheet(sLabel, material, thickness, width, length, tensileMpa);
        case "bend":
          final bid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim() else "";
          if (bid == "") return Err("bend block requires a label or #id");
          if (seenBends.exists(bid)) return Err('Duplicate bend "$bid"');
          seenBends.set(bid, true);
          final bLabel = child.labels.length > 0 ? child.labels[0].trim() : bid;
          final angleDeg = try JobDocumentHelpers.requireQuantity(child, "angle", 'bend "$bid"', "angle");
          final bendLength = try JobDocumentHelpers.optionalLengthMm(child, "bend_length", 'bend "$bid"', unitScale);
          final vDie = try JobDocumentHelpers.requireLengthMm(child, "v_die_opening", 'bend "$bid"', unitScale);
          final punchRadius = (try JobDocumentHelpers.optionalLengthMm(child, "punch_radius", 'bend "$bid"',
            unitScale)) ?? 0.8;
          final bgX = try JobDocumentHelpers.requireLengthMm(child, "backgauge_x", 'bend "$bid"', unitScale);
          final bgR = (try JobDocumentHelpers.optionalLengthMm(child, "backgauge_r", 'bend "$bid"', unitScale)) ?? 0.0;
          final stroke = try JobDocumentHelpers.optionalLengthMm(child, "ram_stroke", 'bend "$bid"', unitScale);
          final speed = (try JobDocumentHelpers.optionalQuantity(child, "speed", 'bend "$bid"', "linear_velocity",
            1000.0)) ?? 15.0;
          final dwell = (try JobDocumentHelpers.optionalQuantity(child, "dwell", 'bend "$bid"', "time")) ?? 0.2;
          rawBends.push({
            id: bid,
            label: bLabel,
            angleDeg: angleDeg,
            bendLengthMm: bendLength,
            vDieOpeningMm: vDie,
            punchRadiusMm: punchRadius,
            backgaugeXMm: bgX,
            backgaugeRMm: bgR,
            ramStrokeMm: stroke,
            bendSpeedMmS: speed,
            dwellS: dwell
          });
        default:
          return Err('Unknown block "${child.kind}" inside pressBrakeJob');
      }
    }

    if (sheet == null) return Err("pressBrakeJob requires a sheet block");
    if (rawBends.length == 0) return Err("pressBrakeJob requires at least one bend block");

    final bends:Array<PressBrakeBendStation> = [];
    var maxTonnageT = 0.0;
    var maxStrokeMm = 0.0;
    var maxBendLengthMm = sheet.widthMm;

    for (raw in rawBends) {
      final lengthMm = raw.bendLengthMm ?? sheet.widthMm;
      final strokeMm = raw.ramStrokeMm ?? (raw.vDieOpeningMm * 0.5 + sheet.thicknessMm + 25.0);
      final tonnageT = computeAirBendTonnageT(sheet.tensileMpa, lengthMm, sheet.thicknessMm, raw.vDieOpeningMm);
      if (tonnageT > maxTonnageT) maxTonnageT = tonnageT;
      if (strokeMm > maxStrokeMm) maxStrokeMm = strokeMm;
      if (lengthMm > maxBendLengthMm) maxBendLengthMm = lengthMm;
      bends.push(PressBrakeBendStation(raw.id, raw.label, raw.angleDeg, lengthMm, raw.vDieOpeningMm,
        raw.punchRadiusMm, raw.backgaugeXMm, raw.backgaugeRMm, strokeMm, raw.bendSpeedMmS, raw.dwellS, tonnageT));
    }

    return Ok({
      label: root.labels[0].trim(),
      units: units,
      machine: machine,
      axes: axes,
      sheet: sheet,
      bends: bends,
      maxTonnageT: maxTonnageT,
      maxStrokeMm: maxStrokeMm,
      maxBendLengthMm: maxBendLengthMm
    });
  }

  static function validateStandalone(job:ParsedPressBrakeJob):Array<String> {
    final errors:Array<String> = [];
    if (job.sheet.thicknessMm <= 0.0 || job.sheet.widthMm <= 0.0 || job.sheet.lengthMm <= 0.0) {
      errors.push("Sheet thickness, width, and length must be positive");
    }
    if (job.sheet.tensileMpa <= 0.0) errors.push("Sheet tensile_mpa must be positive");
    for (bend in job.bends) {
      if (bend.angleDeg <= 0.0 || bend.angleDeg >= 180.0) {
        errors.push('Bend "${bend.id}" angle (${JobDocumentHelpers.round3(bend.angleDeg)}deg) must be between 0 and 180 deg');
      }
      if (bend.bendLengthMm <= 0.0 || bend.bendLengthMm > job.sheet.widthMm + 1e-6) {
        errors.push('Bend "${bend.id}" bend_length (${JobDocumentHelpers.round3(bend.bendLengthMm)}mm) exceeds sheet width (${JobDocumentHelpers.round3(job.sheet.widthMm)}mm)');
      }
      if (bend.vDieOpeningMm <= 0.0) {
        errors.push('Bend "${bend.id}" v_die_opening must be positive');
      } else if (job.sheet.thicknessMm > 0.0 && bend.vDieOpeningMm < job.sheet.thicknessMm * 4.0 - 1e-6) {
        errors.push('Bend "${bend.id}" v_die_opening (${JobDocumentHelpers.round3(bend.vDieOpeningMm)}mm) is narrower than 4x sheet thickness (${JobDocumentHelpers.round3(job.sheet.thicknessMm * 4.0)}mm)');
      }
      if (bend.punchRadiusMm < 0.0) errors.push('Bend "${bend.id}" punch_radius must be non-negative');
      if (bend.ramStrokeMm <= 0.0) errors.push('Bend "${bend.id}" ram_stroke must be positive');
      if (bend.bendSpeedMmS <= 0.0) errors.push('Bend "${bend.id}" speed must be positive');
      if (bend.dwellS < 0.0) errors.push('Bend "${bend.id}" dwell must be non-negative');
    }
    return errors;
  }

  static function summarizeJob(path:Null<String>, job:ParsedPressBrakeJob,
      attachment:Null<JsonValue>):JsonValue {
    final machine = job.machine;
    final machineJson:JsonValue = if (machine == null) {
      Null;
    } else {
      final ram = machine.ramOccurrence;
      JobDocumentHelpers.obj([
        JsonField("die_port", Text(machine.diePort)),
        JsonField("backgauge_port", Text(machine.backgaugePort)),
        JsonField("ram_occurrence", ram == null ? Null : Text(ram))
      ]);
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text(PressBrakeJobExtension.DOCUMENT_KIND)),
      JsonField("path", path == null ? Null : Text(path)),
      JsonField("label", Text(job.label)),
      JsonField("units", Text(job.units)),
      JsonField("machine", machineJson),
      JsonField("axes", List([
        for (a in job.axes) JobDocumentHelpers.obj([
          JsonField("name", Text(a.name)),
          JsonField("joint", a.joint == null ? Null : Text(a.joint)),
          JsonField("stage", a.stage == null ? Null : Text(a.stage))
        ])
      ])),
      JsonField("sheet", JobDocumentHelpers.obj([
        JsonField("label", Text(job.sheet.label)),
        JsonField("material", Text(job.sheet.material)),
        JsonField("thickness", Number(JobDocumentHelpers.round3(job.sheet.thicknessMm))),
        JsonField("width", Number(JobDocumentHelpers.round3(job.sheet.widthMm))),
        JsonField("length", Number(JobDocumentHelpers.round3(job.sheet.lengthMm))),
        JsonField("tensile_mpa", Number(JobDocumentHelpers.round3(job.sheet.tensileMpa)))
      ])),
      JsonField("envelope", JobDocumentHelpers.obj([
        JsonField("max_tonnage_t", Number(JobDocumentHelpers.round3(job.maxTonnageT))),
        JsonField("max_stroke_mm", Number(JobDocumentHelpers.round3(job.maxStrokeMm))),
        JsonField("max_bend_length_mm", Number(JobDocumentHelpers.round3(job.maxBendLengthMm)))
      ])),
      JsonField("bends", List([
        for (b in job.bends) JobDocumentHelpers.obj([
          JsonField("id", Text(b.id)),
          JsonField("label", Text(b.label)),
          JsonField("angle_deg", Number(JobDocumentHelpers.round3(b.angleDeg))),
          JsonField("bend_length_mm", Number(JobDocumentHelpers.round3(b.bendLengthMm))),
          JsonField("v_die_opening_mm", Number(JobDocumentHelpers.round3(b.vDieOpeningMm))),
          JsonField("punch_radius_mm", Number(JobDocumentHelpers.round3(b.punchRadiusMm))),
          JsonField("backgauge_x_mm", Number(JobDocumentHelpers.round3(b.backgaugeXMm))),
          JsonField("backgauge_r_mm", Number(JobDocumentHelpers.round3(b.backgaugeRMm))),
          JsonField("ram_stroke_mm", Number(JobDocumentHelpers.round3(b.ramStrokeMm))),
          JsonField("required_tonnage_t", Number(JobDocumentHelpers.round3(b.requiredTonnageT)))
        ])
      ]))
    ];
    if (attachment != null) fields.push(JsonField("attachment", attachment));
    return JobDocumentHelpers.obj(fields);
  }

  public function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate>
    return CamPostProcessor.estimateCycleTime(payload);
}
