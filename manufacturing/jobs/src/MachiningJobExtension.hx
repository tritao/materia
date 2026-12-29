package materia.jobs;

import materia.component.extensions.DocumentKindContribution.CycleTimeEstimate;
import materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult;
import materia.component.extensions.DocumentKindContribution;
import materia.component.extensions.ExtensionCapability;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly;
import std.collections.ReadonlyArray;
import std.json.JsonField;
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
  /** Bar diameter of round stock (mm); null for a block. A round blank's axis is Z, through `origin`. */
  public final diameter:Null<Float> = null;
  /** Bar length of round stock (mm); null for a block. */
  public final length:Null<Float> = null;
}

/**
 * Cutting tool declared inside a `machiningJob` document (dimensions in mm). A tool with a `catalog` reference may
 * leave values unset; CAM resolves them from its cutting tool catalog, and authored values override the catalog's.
 */
struct MachiningJobTool {
  public final id:String;
  public final label:String;
  public final catalog:Null<String>;
  public final diameter:Null<Float>;
  public final flutes:Null<Int>;
  public final rpm:Null<Float>;
  public final fluteLength:Null<Float>;
  public final toolType:Null<String>;
}

/**
 * Cutting operation (depths/bounds in mm). `face` is a persistent face name and `feature` a feature ID of the job's
 * `part`; with either one, `depth` and `feedrate` may be left for CAM to derive.
 */
struct MachiningJobOperation {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final toolId:String;
  public final feedrate:Null<Float>;
  public final depth:Null<Float>;
  public final stepdown:Null<Float>;
  public final boundsX:Null<Float>;
  public final boundsY:Null<Float>;
  public final face:Null<String>;
  public final feature:Null<String>;
  public final side:Null<String>;
  /** Fraction of the tool diameter between pocket or facing passes. */
  public final stepover:Null<Float>;
  /** The `setup` block's ID; the first setup when null. */
  public final setup:Null<String> = null;
  /** Stock left for finishing (mm); turning and 3D milling. */
  public final allowance:Null<Float> = null;
  /** Thread pitch (mm); `thread_turn` only. */
  public final pitch:Null<Float> = null;
  /** Z bounds of a turning or 3D milling operation in job coordinates (mm), `zStart` the higher; CAM derives them. */
  public final zStart:Null<Float> = null;
  public final zEnd:Null<Float> = null;
  /** Axial width of a groove cut from `zStart` (mm). */
  public final grooveWidth:Null<Float> = null;
  /** Direction of the raster passes in XY (degrees from +X); `surface_parallel` only, 0 when unset. */
  public final angle:Null<Float> = null;
  /** Cusp height (mm) a ball-nose `surface_parallel` spaces its passes for when `stepover` is unset. */
  public final scallop:Null<Float> = null;
}

/** A clamp's keep-out box in job coordinates (mm). */
struct MachiningJobFixture {
  public final name:String;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
}

/** Work zero, clearance height and fixtures of one workholding, declared by a `setup` block. */
struct MachiningJobSetup {
  /** Work zero in job coordinates; null puts it at the centre of the stock's top face. */
  public final origin:Null<Array<Float>>;
  /** Rapid clearance above the stock top and every fixture. */
  public final safeZ:Float;
  public final fixtures:Array<MachiningJobFixture>;
  public final id:String = "setup_1";
  public final label:String = "Setup 1";
  /** `G54` to `G59`. */
  public final workOffset:String = "G54";
  /**
   * Which side of the part faces +Z: `top`, `bottom` (turned 180 degrees about X), `front` (-Y), `back` (+Y),
   * `left` (-X), `right` (+X), or `lathe_z` for turning about the part's Z axis.
   */
  public final orientation:String = "top";
  /** The rotary axis (`A`, `B` or `C`) a 3+2 setup is indexed about; the part turns with it, right-handed. */
  public final indexAxis:Null<String> = null;
  public final indexAngleDeg:Null<Float> = null;
}

/** A tool whose cutting values are all authored in the document. */
struct MachiningJobExplicitTool {
  public final id:String;
  public final label:String;
  public final diameter:Float;
  public final flutes:Int;
  public final rpm:Float;
}

/** An operation whose feedrate and depth are authored in the document. */
struct MachiningJobExplicitOperation {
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

/** The tools and operations of a job that needs no CAM resolution. */
struct MachiningJobExplicit {
  public final tools:Array<MachiningJobExplicitTool>;
  public final operations:Array<MachiningJobExplicitOperation>;

  public function toolById(id:String):Null<MachiningJobExplicitTool> return tools.find(t -> t.id == id);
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
  envelopeZ:Float,
  ?part:Null<String>,
  ?setup:Null<MachiningJobSetup>,
  ?setups:Array<MachiningJobSetup>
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
  /** The `.part.hxon` the job cuts, relative to the job file, with an optional `#bodyName`. */
  public final part:Null<String>;
  /** The first of `setups`, or null when the job declares none. */
  public final setup:Null<MachiningJobSetup>;
  public final setups:Array<MachiningJobSetup>;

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
    part = spec.part;
    final single = spec.setup;
    final only = single == null ? [] : [single];
    setups = spec.setups ?? only;
    setup = setups.length > 0 ? setups[0] : null;
  }

  /**
   * The job's tools and operations as authored, for consumers that cannot resolve catalog tools or B-Rep
   * selectors. Fails when the job leaves any value to CAM.
   */
  public function explicit():Result<MachiningJobExplicit, String> {
    final resolved:Array<MachiningJobExplicitTool> = [];
    for (t in tools) {
      final diameter = t.diameter;
      final flutes = t.flutes;
      final rpm = t.rpm;
      if (diameter == null || flutes == null || rpm == null) {
        return Err('Job "$label": tool #${t.id} leaves cutting values to CAM; compile the job with materia.cam.CamJobCompiler');
      }
      resolved.push(MachiningJobExplicitTool(t.id, t.label, diameter, flutes, rpm));
    }
    final cuts:Array<MachiningJobExplicitOperation> = [];
    for (op in operations) {
      final feedrate = op.feedrate;
      final depth = op.depth;
      if (feedrate == null || depth == null || MachiningJobDocumentKind.isTurningKind(op.kind)) {
        return Err('Job "$label": operation "${op.id}" leaves values to CAM; compile the job with materia.cam.CamJobCompiler');
      }
      cuts.push(MachiningJobExplicitOperation(op.id, op.label, op.kind, op.toolId, feedrate, depth, op.stepdown,
        op.boundsX, op.boundsY));
    }
    return Ok(MachiningJobExplicit(resolved, cuts));
  }

  /** Look up a declared cutting tool by `#id`. */
  public function toolById(id:String):Null<MachiningJobTool> return tools.find(t -> t.id == id);

  /** Look up a declared axis binding (`"x"`, `"y"`, or `"z"`). */
  public function axis(name:String):Null<MachiningJobAxisBinding> {
    final lower = name.trim().toLowerCase();
    return axes.find(a -> a.name == lower);
  }
}

/**
 * Built-in pure-data metadata and document kind factory for `"machining-job"` (`*.job.hxon`)
 * overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates
 * target port/occurrence/joint bindings and cutting-envelope travel limits against an evaluated
 * ADR-006 `EvaluatedAssembly`.
 */
class MachiningJobExtension {
  public static inline final EXTENSION_ID = "materia.machining-job";
  public static inline final DOCUMENT_KIND = "machining-job";

  public static function documentKind():DocumentKindContribution return MachiningJobDocumentKind();
}

/** `DocumentKindContribution` for `"machining-job"` (`*.job.hxon`, root block `machiningJob`). */
class MachiningJobDocumentKind implements DocumentKindContribution {
  static final TURNING_KINDS:ReadonlyArray<String> = [
    "face_turn", "od_rough", "od_finish", "groove", "bore_turn", "thread_turn"
  ];

  public function new() {}

  static final SURFACING_KINDS:ReadonlyArray<String> = ["waterline_rough", "waterline_finish", "surface_parallel"];

  /** Whether an operation kind machines the part's 3D surface, which needs a part and derives its own depths. */
  public static function isSurfacingKind(kind:String):Bool return SURFACING_KINDS.contains(kind);

  /** Whether an operation kind cuts on a lathe. */
  public static function isTurningKind(kind:String):Bool return TURNING_KINDS.contains(kind);

  public function kind():String return MachiningJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool return path.toLowerCase().endsWith(".job.hxon");

  public function matchesRoot(rootKind:String):Bool return rootKind == "machiningJob";

  public function check(path:Null<String>, source:String):Result<DocumentKindCheckResult, String> {
    final parsed = switch MachiningJobParser.parseJob(source) {
      case Ok(job): job;
      case Err(problem):
        return Ok(DocumentKindCheckResult(kind(), false, null, [problem]));
    };
    final errors = MachiningJobParser.validateStandalone(parsed);
    return Ok(DocumentKindCheckResult(kind(), errors.length == 0, MachiningJobParser.summarizeJob(path, parsed, null),
      errors));
  }

  public function inspect(path:Null<String>, source:String):Result<JsonValue, String> {
    final parsed = try MachiningJobParser.parseJob(source);
    return Ok(MachiningJobParser.summarizeJob(path, parsed, null));
  }

  public function validateAttachment(path:Null<String>, source:String,
      assembly:EvaluatedAssembly):Result<DocumentKindCheckResult, String> {
    final parsed = switch MachiningJobParser.parseJob(source) {
      case Ok(job): job;
      case Err(problem):
        return Ok(DocumentKindCheckResult(kind(), false, null, [problem]));
    };
    final checked = MachiningJobParser.validateAgainstAssembly(parsed, assembly);
    final attachmentJson = MachiningJobParser.obj([
      JsonField("assembly", Text(assembly.name)),
      JsonField("axes", List(checked.axisChecks))
    ]);
    return Ok(DocumentKindCheckResult(kind(), checked.errors.length == 0,
      MachiningJobParser.summarizeJob(path, parsed, attachmentJson), checked.errors));
  }

  public function buildAttachmentPayload(path:Null<String>, source:String,
      assembly:Null<EvaluatedAssembly>):Result<Null<ExtensionCapability>, String> {
    final parsed = try MachiningJobParser.parseJob(source);
    final errors = assembly != null
      ? MachiningJobParser.validateAgainstAssembly(parsed, assembly).errors
      : MachiningJobParser.validateStandalone(parsed);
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
      envelopeZ: parsed.envelopeZ,
      part: parsed.part,
      setups: parsed.setups.copy()
    });
    return Ok(attachment);
  }

  public function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate>
    return CamPostProcessor.estimateCycleTime(payload);
}
