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

/** Machine port and occurrence bindings declared inside a `printJob` document. */
struct PrintJobMachineBindings {
  public final buildSurfacePort:String;
  public final gantryOccurrence:Null<String>;
  public final bedOccurrence:Null<String>;
}

/** Kinematic axis-to-joint/stage binding declared inside a `printJob` document. */
struct PrintJobAxisBinding {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Filament spool specification declared inside a `printJob` document. */
struct PrintJobFilament {
  public final label:String;
  public final material:String;
  public final diameter:Float;
  public final nozzleTemp:Float;
  public final bedTemp:Float;
}

/** Extruder and slicing parameters (lengths in mm, speeds in mm/s) declared inside a `printJob` document. */
struct PrintJobExtruder {
  public final label:String;
  public final nozzleDiameter:Float;
  public final layerHeight:Float;
  public final lineWidth:Float;
  public final printSpeed:Float;
  public final travelSpeed:Float;
}

/** Print bed build volume (in mm) and origin declared inside a `printJob` document. */
struct PrintJobBed {
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final origin:Array<Float>;
}

/** Parametric printed region (dimensions in mm) declared inside a `printJob` document. */
struct PrintJobRegion {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final x:Float;
  public final y:Float;
  public final height:Float;
  public final walls:Int;
  public final infill:Float;
  public final origin:Array<Float>;
}

/** Explicit linear print or travel move (coordinates in mm) declared inside a `printJob` document. */
struct PrintJobMove {
  public final id:String;
  public final from:Array<Float>;
  public final to:Array<Float>;
  public final extrude:Bool;
  public final layer:Int;
  public final feature:String;
}

/** Construction payload for `PrintJobAttachment`. */
typedef PrintJobAttachmentSpec = {
  path:Null<String>,
  label:String,
  units:String,
  assemblyName:Null<String>,
  machine:Null<PrintJobMachineBindings>,
  axes:Array<PrintJobAxisBinding>,
  filament:PrintJobFilament,
  extruder:PrintJobExtruder,
  bed:PrintJobBed,
  regions:Array<PrintJobRegion>,
  moves:Array<PrintJobMove>,
  envelopeX:Float,
  envelopeY:Float,
  envelopeZ:Float
}

/**
 * Pure-data runtime attachment capability produced when a `printJob` `.job.hxon` / `.print.hxon`
 * document is attached to a project session, ready for Play Mode and MuJoCo filament deposition.
 */
class PrintJobAttachment implements ExtensionCapability {
  public final path:Null<String>;
  public final label:String;
  public final units:String;
  public final assemblyName:Null<String>;
  public final machine:Null<PrintJobMachineBindings>;
  public final axes:Array<PrintJobAxisBinding>;
  public final filament:PrintJobFilament;
  public final extruder:PrintJobExtruder;
  public final bed:PrintJobBed;
  public final regions:Array<PrintJobRegion>;
  public final moves:Array<PrintJobMove>;
  public final envelopeX:Float;
  public final envelopeY:Float;
  public final envelopeZ:Float;

  public function new(spec:PrintJobAttachmentSpec) {
    path = spec.path;
    label = spec.label;
    units = spec.units;
    assemblyName = spec.assemblyName;
    machine = spec.machine;
    axes = spec.axes;
    filament = spec.filament;
    extruder = spec.extruder;
    bed = spec.bed;
    regions = spec.regions;
    moves = spec.moves;
    envelopeX = spec.envelopeX;
    envelopeY = spec.envelopeY;
    envelopeZ = spec.envelopeZ;
  }

  /** Look up a declared axis binding (`"x"`, `"y"`, or `"z"`). */
  public function axis(name:String):Null<PrintJobAxisBinding> {
    final lower = name.trim().toLowerCase();
    return axes.find(a -> a.name == lower);
  }
}

private typedef ParsedPrintJob = {
  final label:String;
  final units:String;
  final machine:Null<PrintJobMachineBindings>;
  final axes:Array<PrintJobAxisBinding>;
  final filament:PrintJobFilament;
  final extruder:PrintJobExtruder;
  final bed:PrintJobBed;
  final regions:Array<PrintJobRegion>;
  final moves:Array<PrintJobMove>;
  final envelopeX:Float;
  final envelopeY:Float;
  final envelopeZ:Float;
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
  final minZ:Float;
  final maxZ:Float;
}

/**
 * Built-in pure-data metadata and document kind factory for `"print-job"` (`*.job.hxon` /
 * `*.print.hxon` with `printJob` root) overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates
 * print bed, nozzle/layer invariants, port/occurrence/joint bindings, and build-volume envelope
 * limits against an evaluated ADR-006 `EvaluatedAssembly`.
 */
class PrintJobExtension {
  public static inline final EXTENSION_ID = "materia.print-job";
  public static inline final DOCUMENT_KIND = "print-job";

  public static function documentKind():DocumentKindContribution return PrintJobDocumentKind();
}

/** `DocumentKindContribution` for `"print-job"` (`*.job.hxon` / `*.print.hxon`, root block `printJob`). */
class PrintJobDocumentKind implements DocumentKindContribution {
  static final VALID_AXES:ReadonlyArray<String> = ["x", "y", "z"];
  static final VALID_REGION_KINDS:ReadonlyArray<String> = ["box", "cylinder"];
  static final VALID_FEATURES:ReadonlyArray<String> = [
    "perimeter",
    "external",
    "infill",
    "solid",
    "top",
    "skirt",
    "travel"
  ];

  public function new() {}

  public function kind():String return PrintJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool {
    final lower = path.toLowerCase();
    return lower.endsWith(".job.hxon") || lower.endsWith(".print.hxon");
  }

  public function matchesRoot(rootKind:String):Bool return rootKind == "printJob";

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
    final attachment:ExtensionCapability = PrintJobAttachment({
      path: path,
      label: parsed.label,
      units: parsed.units,
      assemblyName: assembly?.name,
      machine: parsed.machine,
      axes: parsed.axes.copy(),
      filament: parsed.filament,
      extruder: parsed.extruder,
      bed: parsed.bed,
      regions: parsed.regions.copy(),
      moves: parsed.moves.copy(),
      envelopeX: parsed.envelopeX,
      envelopeY: parsed.envelopeY,
      envelopeZ: parsed.envelopeZ
    });
    return Ok(attachment);
  }

  static function validateAgainstAssembly(parsed:ParsedPrintJob, assembly:EvaluatedAssembly):{
    errors:Array<String>,
    axisChecks:Array<JsonValue>
  } {
    final errors = validateStandalone(parsed);
    final axisChecks:Array<JsonValue> = [];

    if (parsed.machine != null) {
      final m = parsed.machine;
      if (!JobDocumentHelpers.portExists(assembly, m.buildSurfacePort)) {
        errors.push('Unknown build_surface_port "${m.buildSurfacePort}" in assembly "${assembly.name}"');
      }
      if (m.gantryOccurrence != null && assembly.occurrence(m.gantryOccurrence) == null) {
        errors.push('Unknown gantry_occurrence "#${m.gantryOccurrence}" in assembly "${assembly.name}"');
      }
      if (m.bedOccurrence != null) {
        final bedOcc = assembly.occurrence(m.bedOccurrence);
        if (bedOcc == null) {
          errors.push('Unknown bed_occurrence "#${m.bedOccurrence}" in assembly "${assembly.name}"');
        } else {
          final bedWidth = JobDocumentHelpers.numericInput(bedOcc.resolvedInputs.get("width"));
          final bedDepth = JobDocumentHelpers.numericInput(bedOcc.resolvedInputs.get("depth"));
          if (bedWidth != null && parsed.envelopeX > bedWidth + 1e-6) {
            errors.push('Print X envelope (${JobDocumentHelpers.round3(parsed.envelopeX)}mm) exceeds bed #${m.bedOccurrence} width (${JobDocumentHelpers.round3(bedWidth)}mm)');
          }
          if (bedDepth != null && parsed.envelopeY > bedDepth + 1e-6) {
            errors.push('Print Y envelope (${JobDocumentHelpers.round3(parsed.envelopeY)}mm) exceeds bed #${m.bedOccurrence} depth (${JobDocumentHelpers.round3(bedDepth)}mm)');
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
          sources.push('joint #$jointId span=${JobDocumentHelpers.round3(span)}mm');
        }
      }

      if (axis.stage != null) {
        final stageId = axis.stage;
        final occ = assembly.occurrence(stageId);
        if (occ == null) {
          errors.push('Axis "${axis.name}" references unknown stage occurrence "#$stageId" in assembly "${assembly.name}"');
        } else {
          final travelKey = switch axis.name {
            case "x": occ.resolvedInputs.exists("spanX") ? "spanX" : "travel";
            case "y": occ.resolvedInputs.exists("spanY") ? "spanY" : "travel";
            default: "travel";
          };
          final travel = JobDocumentHelpers.numericInput(occ.resolvedInputs.get(travelKey));
          if (travel != null) {
            stageTravel = travel;
            sources.push('stage #$stageId $travelKey=${JobDocumentHelpers.round3(travel)}mm');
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
        errors.push('Axis "${axis.name}" travel envelope exceeded: print requires ${JobDocumentHelpers.round3(required)}mm, assembly provides ${JobDocumentHelpers.round3(available)}mm (${sources.join(", ")})');
      }
      axisChecks.push(JobDocumentHelpers.obj([
        JsonField("axis", Text(axis.name)),
        JsonField("joint", axis.joint == null ? Null : Text(axis.joint)),
        JsonField("stage", axis.stage == null ? Null : Text(axis.stage)),
        JsonField("requiredMm", Number(JobDocumentHelpers.round3(required))),
        JsonField("availableMm", available == null ? Null : Number(JobDocumentHelpers.round3(available))),
        JsonField("withinEnvelope", Bool(withinEnvelope))
      ]));
    }

    return {errors: errors, axisChecks: axisChecks};
  }

  static function parseJob(source:String):Result<ParsedPrintJob, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "printJob") {
      return Err("Expected one printJob root block");
    }
    final root = doc.roots[0];
    if (root.labels.length != 1 || root.labels[0].trim() == "") {
      return Err("printJob block requires one non-empty label");
    }
    final versionVal = try JobDocumentHelpers.requireFloat(root, "version", "printJob");
    if (versionVal != 1.0) return Err('Unsupported printJob version $versionVal (expected 1)');
    final units = JobDocumentHelpers.optionalString(root, "units") ?? "mm";
    if (units != "mm" && units != "in") return Err('Unsupported printJob units "$units" (expected "mm" or "in")');
    final unitScale = units == "in" ? 25.4 : 1.0;

    var machine:Null<PrintJobMachineBindings> = null;
    final axes:Array<PrintJobAxisBinding> = [];
    final seenAxes = Map<String, Bool>();
    var filament:Null<PrintJobFilament> = null;
    var extruder:Null<PrintJobExtruder> = null;
    var bed:Null<PrintJobBed> = null;
    final regions:Array<PrintJobRegion> = [];
    final seenRegions = Map<String, Bool>();
    final moves:Array<PrintJobMove> = [];
    var moveCounter = 0;

    for (child in root.children) {
      switch child.kind {
        case "machine":
          if (machine != null) return Err("Duplicate machine block in printJob");
          final buildSurfacePort = try JobDocumentHelpers.requireString(child, "build_surface_port", "machine");
          final gantryOcc = JobDocumentHelpers.optionalStringOrRef(child, "gantry_occurrence");
          final bedOcc = JobDocumentHelpers.optionalStringOrRef(child, "bed_occurrence");
          machine = PrintJobMachineBindings(buildSurfacePort, gantryOcc, bedOcc);
        case "axis":
          if (child.labels.length != 1) return Err("axis block requires one label (x, y, or z)");
          final axisName = child.labels[0].trim().toLowerCase();
          if (!VALID_AXES.contains(axisName)) return Err('Invalid axis "$axisName" (expected x, y, or z)');
          if (seenAxes.exists(axisName)) return Err('Duplicate axis "$axisName"');
          seenAxes.set(axisName, true);
          final jointRef = JobDocumentHelpers.optionalStringOrRef(child, "joint");
          final stageRef = JobDocumentHelpers.optionalStringOrRef(child, "stage");
          if (jointRef == null && stageRef == null) {
            return Err('Axis "$axisName" must specify at least one of joint or stage');
          }
          axes.push(PrintJobAxisBinding(axisName, jointRef, stageRef));
        case "filament":
          if (filament != null) return Err("Duplicate filament block in printJob");
          final fLabel = child.labels.length > 0 ? child.labels[0].trim() : "Filament";
          final material = try JobDocumentHelpers.requireString(child, "material", "filament");
          final diameter = try JobDocumentHelpers.requireLengthMm(child, "diameter", "filament", unitScale);
          final nozzleTemp = try JobDocumentHelpers.requireFloat(child, "nozzle_temp", "filament");
          final bedTemp = (try JobDocumentHelpers.optionalFloat(child, "bed_temp", "filament")) ?? 0.0;
          filament = PrintJobFilament(fLabel, material, diameter, nozzleTemp, bedTemp);
        case "extruder":
          if (extruder != null) return Err("Duplicate extruder block in printJob");
          final eLabel = child.labels.length > 0 ? child.labels[0].trim() : "Extruder";
          final nozzleDia = try JobDocumentHelpers.requireLengthMm(child, "nozzle_diameter", "extruder", unitScale);
          final layerHeight = try JobDocumentHelpers.requireLengthMm(child, "layer_height", "extruder", unitScale);
          final lineWidth = (try JobDocumentHelpers.optionalLengthMm(child, "line_width", "extruder", unitScale))
            ?? (nozzleDia * 1.1);
          final printSpeed = try JobDocumentHelpers.requireFloat(child, "print_speed", "extruder");
          final travelSpeed = (try JobDocumentHelpers.optionalFloat(child, "travel_speed", "extruder"))
            ?? (printSpeed * 2.5);
          extruder = PrintJobExtruder(eLabel, nozzleDia, layerHeight, lineWidth, printSpeed, travelSpeed);
        case "bed":
          if (bed != null) return Err("Duplicate bed block in printJob");
          final bLabel = child.labels.length > 0 ? child.labels[0].trim() : "Build Plate";
          final bx = try JobDocumentHelpers.requireLengthMm(child, "x", "bed", unitScale);
          final by = try JobDocumentHelpers.requireLengthMm(child, "y", "bed", unitScale);
          final bz = try JobDocumentHelpers.requireLengthMm(child, "z", "bed", unitScale);
          final origin = try JobDocumentHelpers.optionalVec3Mm(child, "origin", "bed", unitScale);
          bed = PrintJobBed(bLabel, bx, by, bz, origin);
        case "region":
          final rid = child.id ?? (if (child.labels.length > 0) child.labels[0].trim() else "");
          if (rid == "") return Err("region block requires a label or #id");
          if (seenRegions.exists(rid)) return Err('Duplicate region "$rid"');
          seenRegions.set(rid, true);
          final rLabel = child.labels.length > 0 ? child.labels[0].trim() : rid;
          final rKind = (try JobDocumentHelpers.requireString(child, "kind", 'region "$rid"')).toLowerCase();
          if (!VALID_REGION_KINDS.contains(rKind)) {
            return Err('region "$rid" has unknown kind "$rKind" (expected ${VALID_REGION_KINDS.join(", ")})');
          }
          final rx = try JobDocumentHelpers.requireLengthMm(child, "x", 'region "$rid"', unitScale);
          final ry = try JobDocumentHelpers.requireLengthMm(child, "y", 'region "$rid"', unitScale);
          final rHeight = try JobDocumentHelpers.requireLengthMm(child, "height", 'region "$rid"', unitScale);
          final wallsRaw = (try JobDocumentHelpers.optionalFloat(child, "walls", 'region "$rid"')) ?? 2.0;
          final walls = wallsRaw.round().toInt();
          if (walls < 1 || Math.abs(wallsRaw - walls) > 1e-6) {
            return Err('region "$rid" walls must be a positive integer');
          }
          final infill = (try JobDocumentHelpers.optionalFloat(child, "infill", 'region "$rid"')) ?? 20.0;
          final origin = try JobDocumentHelpers.optionalVec3Mm(child, "origin", 'region "$rid"', unitScale);
          regions.push(PrintJobRegion(rid, rLabel, rKind, rx, ry, rHeight, walls, infill, origin));
        case "move":
          moveCounter++;
          final mid = child.id ?? 'move_$moveCounter';
          final from = try JobDocumentHelpers.requireVec3Mm(child, "from", 'move "$mid"', unitScale);
          final to = try JobDocumentHelpers.requireVec3Mm(child, "to", 'move "$mid"', unitScale);
          final extrude = try JobDocumentHelpers.optionalBool(child, "extrude", true);
          final layerRaw = (try JobDocumentHelpers.optionalFloat(child, "layer", 'move "$mid"')) ?? 1.0;
          final layer = layerRaw.round().toInt();
          if (layer < 1 || Math.abs(layerRaw - layer) > 1e-6) {
            return Err('move "$mid" layer must be a positive integer');
          }
          final feature = (JobDocumentHelpers.optionalString(child, "feature")
            ?? (if (extrude) "perimeter" else "travel")).toLowerCase();
          if (!VALID_FEATURES.contains(feature)) {
            return Err('move "$mid" has unknown feature "$feature" (expected ${VALID_FEATURES.join(", ")})');
          }
          moves.push(PrintJobMove(mid, from, to, extrude, layer, feature));
        default:
          return Err('Unknown block "${child.kind}" inside printJob');
      }
    }

    if (filament == null) return Err("printJob requires a filament block");
    if (extruder == null) return Err("printJob requires an extruder block");
    if (bed == null) return Err("printJob requires a bed block");
    if (regions.length == 0 && moves.length == 0) {
      return Err("printJob requires at least one region or move block");
    }

    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;

    function expand(x:Float, y:Float, z:Float):Void {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z < minZ) minZ = z;
      if (z > maxZ) maxZ = z;
    }

    for (region in regions) {
      final ox = region.origin[0];
      final oy = region.origin[1];
      final oz = region.origin[2];
      expand(ox - region.x * 0.5, oy - region.y * 0.5, oz);
      expand(ox + region.x * 0.5, oy + region.y * 0.5, oz + region.height);
    }
    for (mv in moves) {
      expand(mv.from[0], mv.from[1], mv.from[2]);
      expand(mv.to[0], mv.to[1], mv.to[2]);
    }

    final spanX = maxX - minX;
    final spanY = maxY - minY;
    final centeredX = 2.0 * Math.max(Math.abs(minX - bed.origin[0]), Math.abs(maxX - bed.origin[0]));
    final centeredY = 2.0 * Math.max(Math.abs(minY - bed.origin[1]), Math.abs(maxY - bed.origin[1]));
    final envX = Math.max(spanX, centeredX);
    final envY = Math.max(spanY, centeredY);
    final envZ = Math.max(0.0, maxZ - bed.origin[2]);

    return Ok({
      label: root.labels[0].trim(),
      units: units,
      machine: machine,
      axes: axes,
      filament: filament,
      extruder: extruder,
      bed: bed,
      regions: regions,
      moves: moves,
      envelopeX: envX,
      envelopeY: envY,
      envelopeZ: envZ,
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
      minZ: minZ,
      maxZ: maxZ
    });
  }

  static function validateStandalone(job:ParsedPrintJob):Array<String> {
    final errors:Array<String> = [];
    if (job.bed.x <= 0.0 || job.bed.y <= 0.0 || job.bed.z <= 0.0) {
      errors.push("Bed dimensions x, y, and z must be positive");
    }
    if (job.filament.diameter <= 0.0) errors.push("Filament diameter must be positive");
    if (job.filament.nozzleTemp <= 0.0) errors.push("Filament nozzle_temp must be positive");
    if (job.filament.bedTemp < 0.0) errors.push("Filament bed_temp must be non-negative");
    if (job.extruder.nozzleDiameter <= 0.0) errors.push("Extruder nozzle_diameter must be positive");
    if (job.extruder.layerHeight <= 0.0) errors.push("Extruder layer_height must be positive");
    if (job.extruder.nozzleDiameter > 0.0 && job.extruder.layerHeight > job.extruder.nozzleDiameter * 0.9 + 1e-6) {
      errors.push('Extruder layer_height (${JobDocumentHelpers.round3(job.extruder.layerHeight)}mm) exceeds 90% of nozzle_diameter (${JobDocumentHelpers.round3(job.extruder.nozzleDiameter)}mm)');
    }
    if (job.extruder.lineWidth <= 0.0) errors.push("Extruder line_width must be positive");
    if (job.extruder.printSpeed <= 0.0) errors.push("Extruder print_speed must be positive");
    if (job.extruder.travelSpeed <= 0.0) errors.push("Extruder travel_speed must be positive");

    for (region in job.regions) {
      if (region.x <= 0.0 || region.y <= 0.0 || region.height <= 0.0) {
        errors.push('Region "${region.id}" dimensions x, y, and height must be positive');
      }
      if (region.infill < 0.0 || region.infill > 100.0) {
        errors.push('Region "${region.id}" infill must be within 0..100%');
      }
    }

    final halfBedX = job.bed.x * 0.5;
    final halfBedY = job.bed.y * 0.5;
    if (job.minX < job.bed.origin[0] - halfBedX - 1e-6 || job.maxX > job.bed.origin[0] + halfBedX + 1e-6) {
      errors.push('Print X range [${JobDocumentHelpers.round3(job.minX)}, ${JobDocumentHelpers.round3(job.maxX)}]mm exceeds bed X build volume (+/-${JobDocumentHelpers.round3(halfBedX)}mm)');
    }
    if (job.minY < job.bed.origin[1] - halfBedY - 1e-6 || job.maxY > job.bed.origin[1] + halfBedY + 1e-6) {
      errors.push('Print Y range [${JobDocumentHelpers.round3(job.minY)}, ${JobDocumentHelpers.round3(job.maxY)}]mm exceeds bed Y build volume (+/-${JobDocumentHelpers.round3(halfBedY)}mm)');
    }
    if (job.minZ < job.bed.origin[2] - 1e-6 || job.maxZ > job.bed.origin[2] + job.bed.z + 1e-6) {
      errors.push('Print Z range [${JobDocumentHelpers.round3(job.minZ)}, ${JobDocumentHelpers.round3(job.maxZ)}]mm exceeds bed Z build volume [0, ${JobDocumentHelpers.round3(job.bed.z)}]mm');
    }
    return errors;
  }

  static function summarizeJob(path:Null<String>, job:ParsedPrintJob,
      attachment:Null<JsonValue>):JsonValue {
    final machine = job.machine;
    final machineJson:JsonValue = if (machine == null) {
      Null;
    } else {
      final gantry = machine.gantryOccurrence;
      final bedOcc = machine.bedOccurrence;
      JobDocumentHelpers.obj([
        JsonField("build_surface_port", Text(machine.buildSurfacePort)),
        JsonField("gantry_occurrence", gantry == null ? Null : Text(gantry)),
        JsonField("bed_occurrence", bedOcc == null ? Null : Text(bedOcc))
      ]);
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text(PrintJobExtension.DOCUMENT_KIND)),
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
      JsonField("filament", JobDocumentHelpers.obj([
        JsonField("label", Text(job.filament.label)),
        JsonField("material", Text(job.filament.material)),
        JsonField("diameter", Number(JobDocumentHelpers.round3(job.filament.diameter))),
        JsonField("nozzle_temp", Number(JobDocumentHelpers.round3(job.filament.nozzleTemp))),
        JsonField("bed_temp", Number(JobDocumentHelpers.round3(job.filament.bedTemp)))
      ])),
      JsonField("extruder", JobDocumentHelpers.obj([
        JsonField("label", Text(job.extruder.label)),
        JsonField("nozzle_diameter", Number(JobDocumentHelpers.round3(job.extruder.nozzleDiameter))),
        JsonField("layer_height", Number(JobDocumentHelpers.round3(job.extruder.layerHeight))),
        JsonField("line_width", Number(JobDocumentHelpers.round3(job.extruder.lineWidth))),
        JsonField("print_speed", Number(JobDocumentHelpers.round3(job.extruder.printSpeed))),
        JsonField("travel_speed", Number(JobDocumentHelpers.round3(job.extruder.travelSpeed)))
      ])),
      JsonField("bed", JobDocumentHelpers.obj([
        JsonField("label", Text(job.bed.label)),
        JsonField("x", Number(JobDocumentHelpers.round3(job.bed.x))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.bed.y))),
        JsonField("z", Number(JobDocumentHelpers.round3(job.bed.z))),
        JsonField("origin", List([for (v in job.bed.origin) Number(JobDocumentHelpers.round3(v))]))
      ])),
      JsonField("envelope", JobDocumentHelpers.obj([
        JsonField("x", Number(JobDocumentHelpers.round3(job.envelopeX))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.envelopeY))),
        JsonField("z", Number(JobDocumentHelpers.round3(job.envelopeZ)))
      ])),
      JsonField("regions", List([
        for (r in job.regions) JobDocumentHelpers.obj([
          JsonField("id", Text(r.id)),
          JsonField("label", Text(r.label)),
          JsonField("kind", Text(r.kind)),
          JsonField("x", Number(JobDocumentHelpers.round3(r.x))),
          JsonField("y", Number(JobDocumentHelpers.round3(r.y))),
          JsonField("height", Number(JobDocumentHelpers.round3(r.height))),
          JsonField("walls", Integer(r.walls)),
          JsonField("infill", Number(JobDocumentHelpers.round3(r.infill)))
        ])
      ])),
      JsonField("moves", Integer(job.moves.length))
    ];
    if (attachment != null) fields.push(JsonField("attachment", attachment));
    return JobDocumentHelpers.obj(fields);
  }

  public function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate>
    return CamPostProcessor.estimateCycleTime(payload);
}
