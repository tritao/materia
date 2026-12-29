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

/** Machine port and occurrence bindings declared inside a `wireCutJob` document. */
struct WireCutJobMachineBindings {
  public final wirePort:String;
  public final workOriginPort:String;
  public final bowOccurrence:Null<String>;
  public final tableOccurrence:Null<String>;
}

/** Kinematic tower axis-to-joint/stage binding (`x`, `y`, `u`, `v`) declared inside a `wireCutJob` document. */
struct WireCutJobAxisBinding {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Foam block blank dimensions (in mm) and material declared inside a `wireCutJob` document. */
struct WireCutJobStock {
  public final label:String;
  public final material:String;
  public final x:Float;
  public final y:Float;
  public final span:Float;
  public final origin:Array<Float>;
}

/** Hot-wire process parameters (diameter/kerf in mm, temperature in °C, feedrate in mm/min). */
struct WireCutJobWire {
  public final label:String;
  public final diameter:Float;
  public final temperature:Float;
  public final kerf:Float;
  public final feedrate:Float;
}

/** Synchronized 4-axis waypoint: left tower `[x, y]` and right tower `[u, v]` in mm. */
struct WireCutJobWaypoint {
  public final id:String;
  public final left:Array<Float>;
  public final right:Array<Float>;
}

/** Named synchronized 4-axis cut path declared inside a `wireCutJob` document. */
struct WireCutJobCut {
  public final id:String;
  public final label:String;
  public final waypoints:Array<WireCutJobWaypoint>;
}

/** Construction payload for `WireCutJobAttachment`. */
typedef WireCutJobAttachmentSpec = {
  path:Null<String>,
  label:String,
  units:String,
  assemblyName:Null<String>,
  machine:Null<WireCutJobMachineBindings>,
  axes:Array<WireCutJobAxisBinding>,
  stock:WireCutJobStock,
  wire:WireCutJobWire,
  cuts:Array<WireCutJobCut>,
  envelopeX:Float,
  envelopeY:Float,
  envelopeU:Float,
  envelopeV:Float
}

/**
 * Pure-data runtime attachment capability produced when a `wireCutJob` `.job.hxon` / `.wirecut.hxon`
 * document is attached to a project session, ready for Play Mode and MuJoCo hot-wire cutting.
 */
class WireCutJobAttachment implements ExtensionCapability {
  public final path:Null<String>;
  public final label:String;
  public final units:String;
  public final assemblyName:Null<String>;
  public final machine:Null<WireCutJobMachineBindings>;
  public final axes:Array<WireCutJobAxisBinding>;
  public final stock:WireCutJobStock;
  public final wire:WireCutJobWire;
  public final cuts:Array<WireCutJobCut>;
  public final envelopeX:Float;
  public final envelopeY:Float;
  public final envelopeU:Float;
  public final envelopeV:Float;

  public function new(spec:WireCutJobAttachmentSpec) {
    path = spec.path;
    label = spec.label;
    units = spec.units;
    assemblyName = spec.assemblyName;
    machine = spec.machine;
    axes = spec.axes;
    stock = spec.stock;
    wire = spec.wire;
    cuts = spec.cuts;
    envelopeX = spec.envelopeX;
    envelopeY = spec.envelopeY;
    envelopeU = spec.envelopeU;
    envelopeV = spec.envelopeV;
  }

  /** Look up a declared tower axis binding (`"x"`, `"y"`, `"u"`, or `"v"`). */
  public function axis(name:String):Null<WireCutJobAxisBinding> {
    final lower = name.trim().toLowerCase();
    return axes.find(a -> a.name == lower);
  }
}

private typedef ParsedWireCutJob = {
  final label:String;
  final units:String;
  final machine:Null<WireCutJobMachineBindings>;
  final axes:Array<WireCutJobAxisBinding>;
  final stock:WireCutJobStock;
  final wire:WireCutJobWire;
  final cuts:Array<WireCutJobCut>;
  final envelopeX:Float;
  final envelopeY:Float;
  final envelopeU:Float;
  final envelopeV:Float;
  final minLeftX:Float;
  final maxLeftX:Float;
  final minLeftY:Float;
  final maxLeftY:Float;
  final minRightU:Float;
  final maxRightU:Float;
  final minRightV:Float;
  final maxRightV:Float;
}

/**
 * Built-in pure-data metadata and document kind factory for `"wirecut-job"` (`*.job.hxon` /
 * `*.wirecut.hxon` with `wireCutJob` root) overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates
 * 4-axis XY/UV synchronized cut paths, hot-wire kerf/temperature parameters, bow span, and tower
 * travel envelopes against an evaluated ADR-006 `EvaluatedAssembly`.
 */
class WireCutJobExtension {
  public static inline final EXTENSION_ID = "materia.wirecut-job";
  public static inline final DOCUMENT_KIND = "wirecut-job";

  public static function documentKind():DocumentKindContribution return WireCutJobDocumentKind();
}

/** `DocumentKindContribution` for `"wirecut-job"` (`*.job.hxon` / `*.wirecut.hxon`, root block `wireCutJob`). */
class WireCutJobDocumentKind implements DocumentKindContribution {
  static final VALID_AXES:ReadonlyArray<String> = ["x", "y", "u", "v"];

  public function new() {}

  public function kind():String return WireCutJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool {
    final lower = path.toLowerCase();
    return lower.endsWith(".job.hxon") || lower.endsWith(".wirecut.hxon");
  }

  public function matchesRoot(rootKind:String):Bool return rootKind == "wireCutJob";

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
    final attachment:ExtensionCapability = WireCutJobAttachment({
      path: path,
      label: parsed.label,
      units: parsed.units,
      assemblyName: assembly?.name,
      machine: parsed.machine,
      axes: parsed.axes.copy(),
      stock: parsed.stock,
      wire: parsed.wire,
      cuts: parsed.cuts.copy(),
      envelopeX: parsed.envelopeX,
      envelopeY: parsed.envelopeY,
      envelopeU: parsed.envelopeU,
      envelopeV: parsed.envelopeV
    });
    return Ok(attachment);
  }

  static function validateAgainstAssembly(parsed:ParsedWireCutJob, assembly:EvaluatedAssembly):{
    errors:Array<String>,
    axisChecks:Array<JsonValue>
  } {
    final errors = validateStandalone(parsed);
    final axisChecks:Array<JsonValue> = [];

    if (parsed.machine != null) {
      final m = parsed.machine;
      if (!JobDocumentHelpers.portExists(assembly, m.wirePort)) {
        errors.push('Unknown wire_port "${m.wirePort}" in assembly "${assembly.name}"');
      }
      if (!JobDocumentHelpers.portExists(assembly, m.workOriginPort)) {
        errors.push('Unknown work_origin_port "${m.workOriginPort}" in assembly "${assembly.name}"');
      }
      if (m.bowOccurrence != null) {
        final bow = assembly.occurrence(m.bowOccurrence);
        if (bow == null) {
          errors.push('Unknown bow_occurrence "#${m.bowOccurrence}" in assembly "${assembly.name}"');
        } else {
          final wireSpan = JobDocumentHelpers.numericInput(bow.resolvedInputs.get("wireSpanMm"));
          if (wireSpan != null && parsed.stock.span > wireSpan + 1e-6) {
            errors.push('Wire span exceeded: stock span (${JobDocumentHelpers.round3(parsed.stock.span)}mm) exceeds bow #${m.bowOccurrence} wireSpanMm (${JobDocumentHelpers.round3(wireSpan)}mm)');
          }
          final bowWireDia = JobDocumentHelpers.numericInput(bow.resolvedInputs.get("wireDiameterMm"));
          if (bowWireDia != null && parsed.wire.kerf < bowWireDia - 1e-6) {
            errors.push('Wire kerf (${JobDocumentHelpers.round3(parsed.wire.kerf)}mm) is narrower than bow #${m.bowOccurrence} wire diameter (${JobDocumentHelpers.round3(bowWireDia)}mm)');
          }
        }
      }
      if (m.tableOccurrence != null) {
        final table = assembly.occurrence(m.tableOccurrence);
        if (table == null) {
          errors.push('Unknown table_occurrence "#${m.tableOccurrence}" in assembly "${assembly.name}"');
        } else {
          final tableW = JobDocumentHelpers.numericInput(table.resolvedInputs.get("widthMm"));
          final tableD = JobDocumentHelpers.numericInput(table.resolvedInputs.get("depthMm"));
          final maxHoriz = Math.max(parsed.envelopeX, parsed.envelopeU);
          if (tableW != null && maxHoriz > tableW + 1e-6) {
            errors.push('Foam stock horizontal span (${JobDocumentHelpers.round3(maxHoriz)}mm) exceeds table #${m.tableOccurrence} widthMm (${JobDocumentHelpers.round3(tableW)}mm)');
          }
          if (tableD != null && parsed.stock.span > tableD + 1e-6) {
            errors.push('Foam stock span (${JobDocumentHelpers.round3(parsed.stock.span)}mm) exceeds table #${m.tableOccurrence} depthMm (${JobDocumentHelpers.round3(tableD)}mm)');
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
          final travel = JobDocumentHelpers.numericInput(occ.resolvedInputs.get("travel"));
          if (travel != null) {
            stageTravel = travel;
            sources.push('stage #$stageId travel=${JobDocumentHelpers.round3(travel)}mm');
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
        case "u": parsed.envelopeU;
        case "v": parsed.envelopeV;
        default: 0.0;
      };
      final withinEnvelope = available == null || required <= available + 1e-6;
      if (!withinEnvelope && available != null) {
        errors.push('Axis "${axis.name}" travel envelope exceeded: cut requires ${JobDocumentHelpers.round3(required)}mm, assembly provides ${JobDocumentHelpers.round3(available)}mm (${sources.join(", ")})');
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

  static function parseJob(source:String):Result<ParsedWireCutJob, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "wireCutJob") {
      return Err("Expected one wireCutJob root block");
    }
    final root = doc.roots[0];
    if (root.labels.length != 1 || root.labels[0].trim() == "") {
      return Err("wireCutJob block requires one non-empty label");
    }
    final versionVal = try JobDocumentHelpers.requireFloat(root, "version", "wireCutJob");
    if (versionVal != 1.0) return Err('Unsupported wireCutJob version $versionVal (expected 1)');
    final units = JobDocumentHelpers.optionalString(root, "units") ?? "mm";
    if (units != "mm" && units != "in") return Err('Unsupported wireCutJob units "$units" (expected "mm" or "in")');
    final unitScale = units == "in" ? 25.4 : 1.0;

    var machine:Null<WireCutJobMachineBindings> = null;
    final axes:Array<WireCutJobAxisBinding> = [];
    final seenAxes = Map<String, Bool>();
    var stock:Null<WireCutJobStock> = null;
    var wire:Null<WireCutJobWire> = null;
    final cuts:Array<WireCutJobCut> = [];
    final seenCuts = Map<String, Bool>();

    for (child in root.children) {
      switch child.kind {
        case "machine":
          if (machine != null) return Err("Duplicate machine block in wireCutJob");
          final wirePort = try JobDocumentHelpers.requireString(child, "wire_port", "machine");
          final workOriginPort = try JobDocumentHelpers.requireString(child, "work_origin_port", "machine");
          final bowOcc = JobDocumentHelpers.optionalStringOrRef(child, "bow_occurrence");
          final tableOcc = JobDocumentHelpers.optionalStringOrRef(child, "table_occurrence");
          machine = WireCutJobMachineBindings(wirePort, workOriginPort, bowOcc, tableOcc);
        case "axis":
          if (child.labels.length != 1) return Err("axis block requires one label (x, y, u, or v)");
          final axisName = child.labels[0].trim().toLowerCase();
          if (!VALID_AXES.contains(axisName)) return Err('Invalid axis "$axisName" (expected x, y, u, or v)');
          if (seenAxes.exists(axisName)) return Err('Duplicate axis "$axisName"');
          seenAxes.set(axisName, true);
          final jointRef = JobDocumentHelpers.optionalStringOrRef(child, "joint");
          final stageRef = JobDocumentHelpers.optionalStringOrRef(child, "stage");
          if (jointRef == null && stageRef == null) {
            return Err('Axis "$axisName" must specify at least one of joint or stage');
          }
          axes.push(WireCutJobAxisBinding(axisName, jointRef, stageRef));
        case "stock":
          if (stock != null) return Err("Duplicate stock block in wireCutJob");
          final sLabel = child.labels.length > 0 ? child.labels[0].trim() : "Foam Stock";
          final material = try JobDocumentHelpers.requireString(child, "material", "stock");
          final sx = try JobDocumentHelpers.requireLengthMm(child, "x", "stock", unitScale);
          final sy = try JobDocumentHelpers.requireLengthMm(child, "y", "stock", unitScale);
          final span = try JobDocumentHelpers.requireLengthMm(child, "span", "stock", unitScale);
          final origin = try JobDocumentHelpers.optionalVec3Mm(child, "origin", "stock", unitScale);
          stock = WireCutJobStock(sLabel, material, sx, sy, span, origin);
        case "wire":
          if (wire != null) return Err("Duplicate wire block in wireCutJob");
          final wLabel = child.labels.length > 0 ? child.labels[0].trim() : "Hot Wire";
          final diameter = try JobDocumentHelpers.requireLengthMm(child, "diameter", "wire", unitScale);
          final temperature = try JobDocumentHelpers.requireFloat(child, "temperature", "wire");
          final kerf = try JobDocumentHelpers.requireLengthMm(child, "kerf", "wire", unitScale);
          final feedrate = try JobDocumentHelpers.requireFloat(child, "feedrate", "wire");
          wire = WireCutJobWire(wLabel, diameter, temperature, kerf, feedrate);
        case "cut":
          final cid = child.id ?? (if (child.labels.length > 0) child.labels[0].trim() else "");
          if (cid == "") return Err("cut block requires a label or #id");
          if (seenCuts.exists(cid)) return Err('Duplicate cut "$cid"');
          seenCuts.set(cid, true);
          final cLabel = child.labels.length > 0 ? child.labels[0].trim() : cid;
          final waypoints:Array<WireCutJobWaypoint> = [];
          var wpIdx = 0;
          for (wpBlock in child.children) {
            if (wpBlock.kind != "waypoint") {
              return Err('Unknown block "${wpBlock.kind}" inside cut "$cid" (expected waypoint)');
            }
            wpIdx++;
            final wpid = wpBlock.id ?? 'wp_$wpIdx';
            final left = try JobDocumentHelpers.requireVec2Mm(wpBlock, "left", 'cut "$cid" waypoint "$wpid"',
              unitScale);
            final right = try JobDocumentHelpers.requireVec2Mm(wpBlock, "right", 'cut "$cid" waypoint "$wpid"',
              unitScale);
            waypoints.push(WireCutJobWaypoint(wpid, left, right));
          }
          if (waypoints.length < 2) return Err('cut "$cid" requires at least 2 waypoint blocks');
          cuts.push(WireCutJobCut(cid, cLabel, waypoints));
        default:
          return Err('Unknown block "${child.kind}" inside wireCutJob');
      }
    }

    if (stock == null) return Err("wireCutJob requires a stock block");
    if (wire == null) return Err("wireCutJob requires a wire block");
    if (cuts.length == 0) return Err("wireCutJob requires at least one cut block");

    var minLX = Math.POSITIVE_INFINITY;
    var maxLX = Math.NEGATIVE_INFINITY;
    var minLY = Math.POSITIVE_INFINITY;
    var maxLY = Math.NEGATIVE_INFINITY;
    var minRU = Math.POSITIVE_INFINITY;
    var maxRU = Math.NEGATIVE_INFINITY;
    var minRV = Math.POSITIVE_INFINITY;
    var maxRV = Math.NEGATIVE_INFINITY;

    for (cut in cuts) {
      for (wp in cut.waypoints) {
        final lx = wp.left[0];
        final ly = wp.left[1];
        final ru = wp.right[0];
        final rv = wp.right[1];
        if (lx < minLX) minLX = lx;
        if (lx > maxLX) maxLX = lx;
        if (ly < minLY) minLY = ly;
        if (ly > maxLY) maxLY = ly;
        if (ru < minRU) minRU = ru;
        if (ru > maxRU) maxRU = ru;
        if (rv < minRV) minRV = rv;
        if (rv > maxRV) maxRV = rv;
      }
    }

    final envX = Math.max(stock.x, maxLX - Math.min(0.0, minLX));
    final envY = Math.max(stock.y, maxLY - Math.min(0.0, minLY));
    final envU = Math.max(stock.x, maxRU - Math.min(0.0, minRU));
    final envV = Math.max(stock.y, maxRV - Math.min(0.0, minRV));

    return Ok({
      label: root.labels[0].trim(),
      units: units,
      machine: machine,
      axes: axes,
      stock: stock,
      wire: wire,
      cuts: cuts,
      envelopeX: envX,
      envelopeY: envY,
      envelopeU: envU,
      envelopeV: envV,
      minLeftX: minLX,
      maxLeftX: maxLX,
      minLeftY: minLY,
      maxLeftY: maxLY,
      minRightU: minRU,
      maxRightU: maxRU,
      minRightV: minRV,
      maxRightV: maxRV
    });
  }

  static function validateStandalone(job:ParsedWireCutJob):Array<String> {
    final errors:Array<String> = [];
    if (job.stock.x <= 0.0 || job.stock.y <= 0.0 || job.stock.span <= 0.0) {
      errors.push("Foam stock dimensions x, y, and span must be positive");
    }
    if (job.wire.diameter <= 0.0) errors.push("Wire diameter must be positive");
    if (job.wire.kerf <= 0.0) errors.push("Wire kerf must be positive");
    if (job.wire.diameter > 0.0 && job.wire.kerf < job.wire.diameter - 1e-6) {
      errors.push('Wire kerf (${JobDocumentHelpers.round3(job.wire.kerf)}mm) must be at least wire diameter (${JobDocumentHelpers.round3(job.wire.diameter)}mm)');
    }
    if (job.wire.temperature <= 50.0) {
      errors.push('Wire temperature (${JobDocumentHelpers.round3(job.wire.temperature)}C) must exceed 50C for hot-wire cutting');
    }
    if (job.wire.feedrate <= 0.0) errors.push("Wire feedrate must be positive");

    if (job.minLeftX < -1e-6 || job.maxLeftX > job.stock.x + 1e-6) {
      errors.push('Left tower X range [${JobDocumentHelpers.round3(job.minLeftX)}, ${JobDocumentHelpers.round3(job.maxLeftX)}]mm exceeds foam stock X (${JobDocumentHelpers.round3(job.stock.x)}mm)');
    }
    if (job.minLeftY < -1e-6 || job.maxLeftY > job.stock.y + 1e-6) {
      errors.push('Left tower Y range [${JobDocumentHelpers.round3(job.minLeftY)}, ${JobDocumentHelpers.round3(job.maxLeftY)}]mm exceeds foam stock Y (${JobDocumentHelpers.round3(job.stock.y)}mm)');
    }
    if (job.minRightU < -1e-6 || job.maxRightU > job.stock.x + 1e-6) {
      errors.push('Right tower U range [${JobDocumentHelpers.round3(job.minRightU)}, ${JobDocumentHelpers.round3(job.maxRightU)}]mm exceeds foam stock X (${JobDocumentHelpers.round3(job.stock.x)}mm)');
    }
    if (job.minRightV < -1e-6 || job.maxRightV > job.stock.y + 1e-6) {
      errors.push('Right tower V range [${JobDocumentHelpers.round3(job.minRightV)}, ${JobDocumentHelpers.round3(job.maxRightV)}]mm exceeds foam stock Y (${JobDocumentHelpers.round3(job.stock.y)}mm)');
    }
    return errors;
  }

  static function summarizeJob(path:Null<String>, job:ParsedWireCutJob,
      attachment:Null<JsonValue>):JsonValue {
    final machine = job.machine;
    final machineJson:JsonValue = if (machine == null) {
      Null;
    } else {
      final bow = machine.bowOccurrence;
      final table = machine.tableOccurrence;
      JobDocumentHelpers.obj([
        JsonField("wire_port", Text(machine.wirePort)),
        JsonField("work_origin_port", Text(machine.workOriginPort)),
        JsonField("bow_occurrence", bow == null ? Null : Text(bow)),
        JsonField("table_occurrence", table == null ? Null : Text(table))
      ]);
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text(WireCutJobExtension.DOCUMENT_KIND)),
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
      JsonField("stock", JobDocumentHelpers.obj([
        JsonField("label", Text(job.stock.label)),
        JsonField("material", Text(job.stock.material)),
        JsonField("x", Number(JobDocumentHelpers.round3(job.stock.x))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.stock.y))),
        JsonField("span", Number(JobDocumentHelpers.round3(job.stock.span))),
        JsonField("origin", List([for (v in job.stock.origin) Number(JobDocumentHelpers.round3(v))]))
      ])),
      JsonField("wire", JobDocumentHelpers.obj([
        JsonField("label", Text(job.wire.label)),
        JsonField("diameter", Number(JobDocumentHelpers.round3(job.wire.diameter))),
        JsonField("temperature", Number(JobDocumentHelpers.round3(job.wire.temperature))),
        JsonField("kerf", Number(JobDocumentHelpers.round3(job.wire.kerf))),
        JsonField("feedrate", Number(JobDocumentHelpers.round3(job.wire.feedrate)))
      ])),
      JsonField("envelope", JobDocumentHelpers.obj([
        JsonField("x", Number(JobDocumentHelpers.round3(job.envelopeX))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.envelopeY))),
        JsonField("u", Number(JobDocumentHelpers.round3(job.envelopeU))),
        JsonField("v", Number(JobDocumentHelpers.round3(job.envelopeV))),
        JsonField("span", Number(JobDocumentHelpers.round3(job.stock.span)))
      ])),
      JsonField("cuts", List([
        for (c in job.cuts) JobDocumentHelpers.obj([
          JsonField("id", Text(c.id)),
          JsonField("label", Text(c.label)),
          JsonField("waypoints", Integer(c.waypoints.length))
        ])
      ]))
    ];
    if (attachment != null) fields.push(JsonField("attachment", attachment));
    return JobDocumentHelpers.obj(fields);
  }

  public function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate>
    return CamPostProcessor.estimateCycleTime(payload);
}
