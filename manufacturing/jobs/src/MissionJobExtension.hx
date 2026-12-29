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

/** Machine port and occurrence bindings declared inside a `robotMission` document. */
struct MissionJobMachineBindings {
  public final toolPort:String;
  public final workOriginPort:String;
  public final robotOccurrence:Null<String>;
  public final toolOccurrence:Null<String>;
  public final worktableOccurrence:Null<String>;
}

/** Kinematic joint/stage binding declared inside a `robotMission` document. */
struct MissionJobJointBinding {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
  public final kind:String;
}

/** Workspace dimensions (in mm) and optional radial reach limit declared inside a `robotMission` document. */
struct MissionJobWorkspace {
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final maxReachMm:Null<Float>;
  public final origin:Array<Float>;
}

/** End-effector / tool process profile declared inside a `robotMission` document. */
struct MissionJobTool {
  public final label:String;
  public final mode:String;
  public final defaultSpeedMmS:Float;
  public final maxTorqueNm:Null<Float>;
  public final vacuumKpa:Null<Float>;
  public final payloadKg:Null<Float>;
  public final weldCurrentA:Null<Float>;
  public final weldVoltageV:Null<Float>;
  public final wireFeedMMin:Null<Float>;
}

/** Mission cycle execution parameters declared inside a `robotMission` document. */
struct MissionJobCycle {
  public final repeatCount:Int;
  public final approachClearanceMm:Float;
  public final dwellDefaultS:Float;
}

/** Named joint target coordinate (mm for prismatic, deg for revolute) inside a mission step. */
struct MissionJobJointTarget {
  public final axis:String;
  public final value:Float;
}

/** Single declarative robotic mission step declared inside a `robotMission` document. */
struct MissionJobStep {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final pose:Null<Array<Float>>;
  public final jointTargets:Array<MissionJobJointTarget>;
  public final speedMmS:Float;
  public final durationS:Null<Float>;
  public final torqueNm:Null<Float>;
  public final toolActive:Bool;
}

/** Construction payload for `MissionJobAttachment`. */
typedef MissionJobAttachmentSpec = {
  path:Null<String>,
  label:String,
  units:String,
  assemblyName:Null<String>,
  machine:Null<MissionJobMachineBindings>,
  joints:Array<MissionJobJointBinding>,
  workspace:MissionJobWorkspace,
  tool:MissionJobTool,
  cycle:MissionJobCycle,
  steps:Array<MissionJobStep>,
  envelopeX:Float,
  envelopeY:Float,
  envelopeZ:Float,
  maxRadiusMm:Float
}

/**
 * Pure-data runtime attachment capability produced when a `robotMission` `.job.hxon` / `.mission.hxon`
 * document is attached to a project session, ready for Play Mode and MuJoCo execution without UI
 * or physics coupling.
 */
class MissionJobAttachment implements ExtensionCapability {
  public final path:Null<String>;
  public final label:String;
  public final units:String;
  public final assemblyName:Null<String>;
  public final machine:Null<MissionJobMachineBindings>;
  public final joints:Array<MissionJobJointBinding>;
  public final workspace:MissionJobWorkspace;
  public final tool:MissionJobTool;
  public final cycle:MissionJobCycle;
  public final steps:Array<MissionJobStep>;
  public final envelopeX:Float;
  public final envelopeY:Float;
  public final envelopeZ:Float;
  public final maxRadiusMm:Float;

  public function new(spec:MissionJobAttachmentSpec) {
    path = spec.path;
    label = spec.label;
    units = spec.units;
    assemblyName = spec.assemblyName;
    machine = spec.machine;
    joints = spec.joints;
    workspace = spec.workspace;
    tool = spec.tool;
    cycle = spec.cycle;
    steps = spec.steps;
    envelopeX = spec.envelopeX;
    envelopeY = spec.envelopeY;
    envelopeZ = spec.envelopeZ;
    maxRadiusMm = spec.maxRadiusMm;
  }

  /** Look up a declared joint binding by logical axis/joint name. */
  public function joint(name:String):Null<MissionJobJointBinding> {
    final lower = name.trim().toLowerCase();
    return joints.find(j -> j.name == lower);
  }
}

private typedef ParsedMissionJob = {
  final label:String;
  final units:String;
  final machine:Null<MissionJobMachineBindings>;
  final joints:Array<MissionJobJointBinding>;
  final workspace:MissionJobWorkspace;
  final tool:MissionJobTool;
  final cycle:MissionJobCycle;
  final steps:Array<MissionJobStep>;
  final envelopeX:Float;
  final envelopeY:Float;
  final envelopeZ:Float;
  final maxRadiusMm:Float;
  final hasPose:Bool;
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
  final minZ:Float;
  final maxZ:Float;
}

/**
 * Built-in pure-data metadata and document kind factory for `"robot-mission"` (`*.job.hxon` /
 * `*.mission.hxon` with `robotMission` root) overlay documents.
 *
 * Parses cleanly via `std.document.Document.parse` with zero OCCT requirement and validates robotic
 * mission steps, end-effector process modes, reach/workspace envelopes, and kinematic joint limits
 * against an evaluated ADR-006 `EvaluatedAssembly`.
 */
class MissionJobExtension {
  public static inline final EXTENSION_ID = "materia.robot-mission";
  public static inline final DOCUMENT_KIND = "robot-mission";

  public static function documentKind():DocumentKindContribution return MissionJobDocumentKind();
}

/** `DocumentKindContribution` for `"robot-mission"` (`*.job.hxon` / `*.mission.hxon`, root block `robotMission`). */
class MissionJobDocumentKind implements DocumentKindContribution {
  static final VALID_TOOL_MODES:ReadonlyArray<String> = ["welder", "nutrunner", "gripper", "mobile", "tending"];
  static final VALID_STEP_KINDS:ReadonlyArray<String> = [
    "move",
    "pick",
    "place",
    "weld",
    "fasten",
    "navigate",
    "tend",
    "dwell",
    "home"
  ];
  static final VALID_JOINT_KINDS:ReadonlyArray<String> = ["prismatic", "revolute"];

  public function new() {}

  public function kind():String return MissionJobExtension.DOCUMENT_KIND;

  public function matchesPath(path:String):Bool {
    final lower = path.toLowerCase();
    return lower.endsWith(".job.hxon") || lower.endsWith(".mission.hxon");
  }

  public function matchesRoot(rootKind:String):Bool return rootKind == "robotMission";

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
      JsonField("joints", List(checked.jointChecks))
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
    final attachment:ExtensionCapability = MissionJobAttachment({
      path: path,
      label: parsed.label,
      units: parsed.units,
      assemblyName: assembly?.name,
      machine: parsed.machine,
      joints: parsed.joints.copy(),
      workspace: parsed.workspace,
      tool: parsed.tool,
      cycle: parsed.cycle,
      steps: parsed.steps.copy(),
      envelopeX: parsed.envelopeX,
      envelopeY: parsed.envelopeY,
      envelopeZ: parsed.envelopeZ,
      maxRadiusMm: parsed.maxRadiusMm
    });
    return Ok(attachment);
  }

  static function validateAgainstAssembly(parsed:ParsedMissionJob, assembly:EvaluatedAssembly):{
    errors:Array<String>,
    jointChecks:Array<JsonValue>
  } {
    final errors = validateStandalone(parsed);
    final jointChecks:Array<JsonValue> = [];

    if (parsed.machine != null) {
      final m = parsed.machine;
      if (!JobDocumentHelpers.portExists(assembly, m.toolPort)) {
        errors.push('Unknown tool_port "${m.toolPort}" in assembly "${assembly.name}"');
      }
      if (!JobDocumentHelpers.portExists(assembly, m.workOriginPort)) {
        errors.push('Unknown work_origin_port "${m.workOriginPort}" in assembly "${assembly.name}"');
      }
      if (m.robotOccurrence != null) {
        final robotOcc = assembly.occurrence(m.robotOccurrence);
        if (robotOcc == null) {
          errors.push('Unknown robot_occurrence "#${m.robotOccurrence}" in assembly "${assembly.name}"');
        } else {
          final reachMm = JobDocumentHelpers.numericInput(robotOcc.resolvedInputs.get("reachMm"))
            ?? JobDocumentHelpers.numericInput(robotOcc.resolvedInputs.get("reach_mm"));
          if (reachMm != null && parsed.maxRadiusMm > reachMm + 1e-6) {
            errors.push('Mission reach envelope exceeded: step radius (${JobDocumentHelpers.round3(parsed.maxRadiusMm)}mm) exceeds robot #${m.robotOccurrence} reach (${JobDocumentHelpers.round3(reachMm)}mm)');
          }
          final maxPayload = JobDocumentHelpers.numericInput(robotOcc.resolvedInputs.get("payloadKg"));
          if (maxPayload != null && parsed.tool.payloadKg != null && parsed.tool.payloadKg > maxPayload + 1e-6) {
            errors.push('Mission payload (${JobDocumentHelpers.round3(parsed.tool.payloadKg)}kg) exceeds robot #${m.robotOccurrence} payloadKg (${JobDocumentHelpers.round3(maxPayload)}kg)');
          }
        }
      }
      if (m.toolOccurrence != null) {
        final toolOcc = assembly.occurrence(m.toolOccurrence);
        if (toolOcc == null) {
          errors.push('Unknown tool_occurrence "#${m.toolOccurrence}" in assembly "${assembly.name}"');
        } else {
          final maxTorque = JobDocumentHelpers.numericInput(toolOcc.resolvedInputs.get("maxTorqueNm"));
          if (maxTorque != null) {
            if (parsed.tool.maxTorqueNm != null && parsed.tool.maxTorqueNm > maxTorque + 1e-6) {
              errors.push('Tool max_torque (${JobDocumentHelpers.round3(parsed.tool.maxTorqueNm)}Nm) exceeds #${m.toolOccurrence} maxTorqueNm (${JobDocumentHelpers.round3(maxTorque)}Nm)');
            }
            for (step in parsed.steps) {
              if (step.torqueNm != null && step.torqueNm > maxTorque + 1e-6) {
                errors.push('Step "${step.id}" torque (${JobDocumentHelpers.round3(step.torqueNm)}Nm) exceeds #${m.toolOccurrence} maxTorqueNm (${JobDocumentHelpers.round3(maxTorque)}Nm)');
              }
            }
          }
          final maxVac = JobDocumentHelpers.numericInput(toolOcc.resolvedInputs.get("vacuumKpa"));
          if (maxVac != null && parsed.tool.vacuumKpa != null && parsed.tool.vacuumKpa > maxVac + 1e-6) {
            errors.push('Tool vacuum (${JobDocumentHelpers.round3(parsed.tool.vacuumKpa)}kPa) exceeds #${m.toolOccurrence} vacuumKpa (${JobDocumentHelpers.round3(maxVac)}kPa)');
          }
        }
      }
      if (m.worktableOccurrence != null) {
        final tableOcc = assembly.occurrence(m.worktableOccurrence);
        if (tableOcc == null) {
          errors.push('Unknown worktable_occurrence "#${m.worktableOccurrence}" in assembly "${assembly.name}"');
        } else {
          final tableW = JobDocumentHelpers.numericInput(tableOcc.resolvedInputs.get("widthMm"))
            ?? JobDocumentHelpers.numericInput(tableOcc.resolvedInputs.get("width"));
          final tableD = JobDocumentHelpers.numericInput(tableOcc.resolvedInputs.get("depthMm"))
            ?? JobDocumentHelpers.numericInput(tableOcc.resolvedInputs.get("depth"));
          if (tableW != null && parsed.envelopeX > tableW + 1e-6) {
            errors.push('Mission X envelope (${JobDocumentHelpers.round3(parsed.envelopeX)}mm) exceeds worktable #${m.worktableOccurrence} width (${JobDocumentHelpers.round3(tableW)}mm)');
          }
          if (tableD != null && parsed.envelopeY > tableD + 1e-6) {
            errors.push('Mission Y envelope (${JobDocumentHelpers.round3(parsed.envelopeY)}mm) exceeds worktable #${m.worktableOccurrence} depth (${JobDocumentHelpers.round3(tableD)}mm)');
          }
        }
      }
    }

    for (binding in parsed.joints) {
      var jointMin:Null<Float> = null;
      var jointMax:Null<Float> = null;
      var stageTravel:Null<Float> = null;
      final sources:Array<String> = [];

      if (binding.joint != null) {
        final jointId = binding.joint;
        final mate = assembly.mates.find(m -> m.id == jointId || m.label == jointId);
        if (mate == null) {
          errors.push('Joint "${binding.name}" references unknown joint "#$jointId" in assembly "${assembly.name}"');
        } else if (!mate.isKinematic()) {
          errors.push('Joint "${binding.name}" references non-kinematic mate "#$jointId" (kind="${mate.kind}")');
        } else if (mate.hasLimits() && mate.min != null && mate.max != null) {
          jointMin = mate.min;
          jointMax = mate.max;
          sources.push('joint #$jointId [${JobDocumentHelpers.round3(mate.min)}, ${JobDocumentHelpers.round3(mate.max)}]');
        }
      }

      if (binding.stage != null) {
        final stageId = binding.stage;
        final occ = assembly.occurrence(stageId);
        if (occ == null) {
          errors.push('Joint "${binding.name}" references unknown stage occurrence "#$stageId" in assembly "${assembly.name}"');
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
      var hasExplicitTarget = false;
      var withinLimits = true;

      for (step in parsed.steps) {
        for (target in step.jointTargets) {
          if (target.axis != binding.name) continue;
          hasExplicitTarget = true;
          if (target.value < minVal) minVal = target.value;
          if (target.value > maxVal) maxVal = target.value;
          if (jointMin != null && jointMax != null
            && (target.value < jointMin - 1e-6 || target.value > jointMax + 1e-6)) {
            withinLimits = false;
            errors.push('Joint "${binding.name}" limit exceeded: step "${step.id}" target ${JobDocumentHelpers.round3(target.value)} outside [${JobDocumentHelpers.round3(jointMin)}, ${JobDocumentHelpers.round3(jointMax)}]');
          }
        }
      }

      // Cartesian prismatic axes ("x", "y", "z") also validate step poses when no explicit target overrides.
      if (!hasExplicitTarget && binding.kind == "prismatic" && parsed.hasPose) {
        final poseRange = switch binding.name {
          case "x": {lo: parsed.minX, hi: parsed.maxX};
          case "y": {lo: parsed.minY, hi: parsed.maxY};
          case "z": {lo: parsed.minZ, hi: parsed.maxZ};
          default: null;
        };
        if (poseRange != null) {
          minVal = poseRange.lo;
          maxVal = poseRange.hi;
          if (jointMin != null && jointMax != null
            && (poseRange.lo < jointMin - 1e-6 || poseRange.hi > jointMax + 1e-6)) {
            withinLimits = false;
            errors.push('Axis "${binding.name}" joint limit exceeded: pose range [${JobDocumentHelpers.round3(poseRange.lo)}, ${JobDocumentHelpers.round3(poseRange.hi)}]mm outside [${JobDocumentHelpers.round3(jointMin)}, ${JobDocumentHelpers.round3(jointMax)}]mm');
          }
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
        withinLimits = false;
        errors.push('Joint "${binding.name}" travel envelope exceeded: mission requires ${JobDocumentHelpers.round3(requiredSpan)}, assembly provides ${JobDocumentHelpers.round3(availableSpan)} (${sources.join(", ")})');
      }

      jointChecks.push(JobDocumentHelpers.obj([
        JsonField("name", Text(binding.name)),
        JsonField("kind", Text(binding.kind)),
        JsonField("joint", binding.joint == null ? Null : Text(binding.joint)),
        JsonField("stage", binding.stage == null ? Null : Text(binding.stage)),
        JsonField("requiredSpan", Number(JobDocumentHelpers.round3(requiredSpan))),
        JsonField("availableSpan", availableSpan == null ? Null : Number(JobDocumentHelpers.round3(availableSpan))),
        JsonField("withinLimits", Bool(withinLimits))
      ]));
    }

    return {errors: errors, jointChecks: jointChecks};
  }

  static function parseJob(source:String):Result<ParsedMissionJob, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "robotMission") {
      return Err("Expected one robotMission root block");
    }
    final root = doc.roots[0];
    if (root.labels.length != 1 || root.labels[0].trim() == "") {
      return Err("robotMission block requires one non-empty label");
    }
    final versionVal = try JobDocumentHelpers.requireFloat(root, "version", "robotMission");
    if (versionVal != 1.0) return Err('Unsupported robotMission version $versionVal (expected 1)');
    final units = JobDocumentHelpers.optionalString(root, "units") ?? "mm";
    if (units != "mm" && units != "in") {
      return Err('Unsupported robotMission units "$units" (expected "mm" or "in")');
    }
    final unitScale = units == "in" ? 25.4 : 1.0;

    var machine:Null<MissionJobMachineBindings> = null;
    final joints:Array<MissionJobJointBinding> = [];
    final jointsByName = Map<String, MissionJobJointBinding>();
    var workspace:Null<MissionJobWorkspace> = null;
    var tool:Null<MissionJobTool> = null;
    var cycle = MissionJobCycle(1, 20.0, 0.25);
    var hasCycle = false;
    final steps:Array<MissionJobStep> = [];
    final seenSteps = Map<String, Bool>();

    for (child in root.children) {
      switch child.kind {
        case "machine":
          if (machine != null) return Err("Duplicate machine block in robotMission");
          final toolPort = try JobDocumentHelpers.requireString(child, "tool_port", "machine");
          final workOrigin = try JobDocumentHelpers.requireString(child, "work_origin_port", "machine");
          final robotOcc = JobDocumentHelpers.optionalStringOrRef(child, "robot_occurrence");
          final toolOcc = JobDocumentHelpers.optionalStringOrRef(child, "tool_occurrence");
          final tableOcc = JobDocumentHelpers.optionalStringOrRef(child, "worktable_occurrence");
          machine = MissionJobMachineBindings(toolPort, workOrigin, robotOcc, toolOcc, tableOcc);
        case "joint", "axis":
          if (child.labels.length != 1 || child.labels[0].trim() == "") {
            return Err('${child.kind} block requires one logical name label');
          }
          final name = child.labels[0].trim().toLowerCase();
          if (jointsByName.exists(name)) return Err('Duplicate joint binding "$name"');
          final jointRef = JobDocumentHelpers.optionalStringOrRef(child, "joint");
          final stageRef = JobDocumentHelpers.optionalStringOrRef(child, "stage");
          if (jointRef == null && stageRef == null) {
            return Err('Joint binding "$name" must specify at least one of joint or stage');
          }
          final kind = (JobDocumentHelpers.optionalString(child, "kind") ?? "prismatic").toLowerCase();
          if (!VALID_JOINT_KINDS.contains(kind)) {
            return Err('Joint binding "$name" has unknown kind "$kind" (expected ${VALID_JOINT_KINDS.join(", ")})');
          }
          final binding = MissionJobJointBinding(name, jointRef, stageRef, kind);
          jointsByName.set(name, binding);
          joints.push(binding);
        case "workspace":
          if (workspace != null) return Err("Duplicate workspace block in robotMission");
          final wLabel = child.labels.length > 0 ? child.labels[0].trim() : "Workspace";
          final wx = try JobDocumentHelpers.requireLengthMm(child, "x", "workspace", unitScale);
          final wy = try JobDocumentHelpers.requireLengthMm(child, "y", "workspace", unitScale);
          final wz = try JobDocumentHelpers.requireLengthMm(child, "z", "workspace", unitScale);
          final maxReach = try JobDocumentHelpers.optionalLengthMm(child, "max_reach", "workspace", unitScale);
          final origin = try JobDocumentHelpers.optionalVec3Mm(child, "origin", "workspace", unitScale);
          workspace = MissionJobWorkspace(wLabel, wx, wy, wz, maxReach, origin);
        case "tool":
          if (tool != null) return Err("Duplicate tool block in robotMission");
          final tLabel = child.labels.length > 0 ? child.labels[0].trim() : "End Effector";
          final mode = (try JobDocumentHelpers.requireString(child, "mode", "tool")).toLowerCase();
          if (!VALID_TOOL_MODES.contains(mode)) {
            return Err('tool has unknown mode "$mode" (expected ${VALID_TOOL_MODES.join(", ")})');
          }
          final speed = try JobDocumentHelpers.requireQuantity(child, "speed", "tool", "linear_velocity", 1000.0);
          final maxTorque = try JobDocumentHelpers.optionalQuantity(child, "max_torque", "tool", "torque");
          final vacKpa = try JobDocumentHelpers.optionalQuantity(child, "vacuum", "tool", "pressure");
          final payloadKg = try JobDocumentHelpers.optionalQuantity(child, "payload", "tool", "mass");
          final weldCurrent = try JobDocumentHelpers.optionalQuantity(child, "current", "tool", "current");
          final weldVoltage = try JobDocumentHelpers.optionalQuantity(child, "voltage", "tool", "voltage");
          final wireFeed = try JobDocumentHelpers.optionalFloat(child, "wire_feed", "tool");
          tool = MissionJobTool(tLabel, mode, speed, maxTorque, vacKpa, payloadKg, weldCurrent, weldVoltage, wireFeed);
        case "cycle":
          if (hasCycle) return Err("Duplicate cycle block in robotMission");
          hasCycle = true;
          final repeatRaw = (try JobDocumentHelpers.optionalFloat(child, "repeat", "cycle")) ?? 1.0;
          final repeat = repeatRaw.round().toInt();
          if (repeat < 1 || Math.abs(repeatRaw - repeat) > 1e-6) {
            return Err("cycle.repeat must be a positive integer");
          }
          final clearance = (try JobDocumentHelpers.optionalLengthMm(child, "approach_clearance", "cycle",
            unitScale)) ?? 20.0;
          final dwellDefault = (try JobDocumentHelpers.optionalQuantity(child, "dwell_default", "cycle", "time"))
            ?? 0.25;
          cycle = MissionJobCycle(repeat, clearance, dwellDefault);
        case "step":
          final sid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim() else "";
          if (sid == "") return Err("step block requires a label or #id");
          if (seenSteps.exists(sid)) return Err('Duplicate step "$sid"');
          seenSteps.set(sid, true);
          final sLabel = child.labels.length > 0 ? child.labels[0].trim() : sid;
          final sKind = (try JobDocumentHelpers.requireString(child, "kind", 'step "$sid"')).toLowerCase();
          if (!VALID_STEP_KINDS.contains(sKind)) {
            return Err('step "$sid" has unknown kind "$sKind" (expected ${VALID_STEP_KINDS.join(", ")})');
          }
          final pose = try JobDocumentHelpers.optionalVec3MmOrNull(child, "pose", 'step "$sid"', unitScale);
          final speedOverride = try JobDocumentHelpers.optionalQuantity(child, "speed", 'step "$sid"',
            "linear_velocity", 1000.0);
          final durationS = try JobDocumentHelpers.optionalQuantity(child, "duration", 'step "$sid"', "time");
          final torqueNm = try JobDocumentHelpers.optionalQuantity(child, "torque", 'step "$sid"', "torque");
          final defaultActive = sKind == "weld" || sKind == "fasten" || sKind == "pick" || sKind == "tend";
          final toolActive = try JobDocumentHelpers.optionalBool(child, "tool_active", defaultActive);

          final stepTargets:Array<MissionJobJointTarget> = [];
          final seenTargets = Map<String, Bool>();
          for (sub in child.children) {
            if (sub.kind != "target" && sub.kind != "jointTarget") {
              return Err('Unknown block "${sub.kind}" inside step "$sid" (expected target)');
            }
            if (sub.labels.length != 1 || sub.labels[0].trim() == "") {
              return Err('target block inside step "$sid" requires one joint name label');
            }
            final axisName = sub.labels[0].trim().toLowerCase();
            if (seenTargets.exists(axisName)) return Err('Duplicate target "$axisName" in step "$sid"');
            seenTargets.set(axisName, true);
            final binding = jointsByName.get(axisName);
            if (binding == null) {
              return Err('Step "$sid" targets undeclared joint "$axisName"');
            }
            final targetVal = binding.kind == "revolute"
              ? try JobDocumentHelpers.requireQuantity(sub, "value", 'step "$sid" target "$axisName"', "angle")
              : try JobDocumentHelpers.requireLengthMm(sub, "value", 'step "$sid" target "$axisName"', unitScale);
            stepTargets.push(MissionJobJointTarget(axisName, targetVal));
          }

          final resolvedSpeed = speedOverride ?? (tool?.defaultSpeedMmS ?? 100.0);
          steps.push(MissionJobStep(sid, sLabel, sKind, pose, stepTargets, resolvedSpeed, durationS, torqueNm,
            toolActive));
        default:
          return Err('Unknown block "${child.kind}" inside robotMission');
      }
    }

    if (workspace == null) return Err("robotMission requires a workspace block");
    if (tool == null) return Err("robotMission requires a tool block");
    if (steps.length == 0) return Err("robotMission requires at least one step block");

    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var maxRadius = 0.0;
    var hasPose = false;

    for (step in steps) {
      final pose = step.pose;
      if (pose == null) continue;
      hasPose = true;
      final px = pose[0];
      final py = pose[1];
      final pz = pose[2];
      if (px < minX) minX = px;
      if (px > maxX) maxX = px;
      if (py < minY) minY = py;
      if (py > maxY) maxY = py;
      if (pz < minZ) minZ = pz;
      if (pz > maxZ) maxZ = pz;
      final dx = px - workspace.origin[0];
      final dy = py - workspace.origin[1];
      final dz = pz - workspace.origin[2];
      final radius = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (radius > maxRadius) maxRadius = radius;
    }

    final envX = hasPose ? (maxX - minX) : 0.0;
    final envY = hasPose ? (maxY - minY) : 0.0;
    final envZ = hasPose ? Math.max(0.0, maxZ - Math.min(workspace.origin[2], minZ)) : 0.0;

    return Ok({
      label: root.labels[0].trim(),
      units: units,
      machine: machine,
      joints: joints,
      workspace: workspace,
      tool: tool,
      cycle: cycle,
      steps: steps,
      envelopeX: envX,
      envelopeY: envY,
      envelopeZ: envZ,
      maxRadiusMm: maxRadius,
      hasPose: hasPose,
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
      minZ: minZ,
      maxZ: maxZ
    });
  }

  static function validateStandalone(job:ParsedMissionJob):Array<String> {
    final errors:Array<String> = [];
    if (job.workspace.x <= 0.0 || job.workspace.y <= 0.0 || job.workspace.z <= 0.0) {
      errors.push("Workspace dimensions x, y, and z must be positive");
    }
    if (job.workspace.maxReachMm != null && job.workspace.maxReachMm <= 0.0) {
      errors.push("Workspace max_reach must be positive");
    }
    if (job.tool.defaultSpeedMmS <= 0.0) errors.push("Tool speed must be positive");
    if (job.tool.maxTorqueNm != null && job.tool.maxTorqueNm <= 0.0) {
      errors.push("Tool max_torque must be positive");
    }
    if (job.tool.vacuumKpa != null && job.tool.vacuumKpa <= 0.0) {
      errors.push("Tool vacuum must be positive");
    }
    if (job.tool.payloadKg != null && job.tool.payloadKg < 0.0) {
      errors.push("Tool payload must be non-negative");
    }
    if (job.cycle.approachClearanceMm < 0.0) errors.push("Cycle approach_clearance must be non-negative");
    if (job.cycle.dwellDefaultS < 0.0) errors.push("Cycle dwell_default must be non-negative");

    final halfX = job.workspace.x * 0.5;
    final halfY = job.workspace.y * 0.5;
    final halfZ = job.workspace.z * 0.5;
    final ox = job.workspace.origin[0];
    final oy = job.workspace.origin[1];
    final oz = job.workspace.origin[2];

    final toolMaxTorque = job.tool.maxTorqueNm;
    final wsMaxReach = job.workspace.maxReachMm;
    for (step in job.steps) {
      if (step.speedMmS <= 0.0) errors.push('Step "${step.id}" speed must be positive');
      if (step.durationS != null && step.durationS < 0.0) {
        errors.push('Step "${step.id}" duration must be non-negative');
      }
      final stepTorque = step.torqueNm;
      if (stepTorque != null) {
        if (stepTorque <= 0.0) errors.push('Step "${step.id}" torque must be positive');
        if (toolMaxTorque != null && stepTorque > toolMaxTorque + 1e-6) {
          errors.push('Step "${step.id}" torque (${JobDocumentHelpers.round3(stepTorque)}Nm) exceeds tool max_torque (${JobDocumentHelpers.round3(toolMaxTorque)}Nm)');
        }
      }
      final pose = step.pose;
      if (pose != null) {
        final px = pose[0];
        final py = pose[1];
        final pz = pose[2];
        if (px < ox - halfX - 1e-6 || px > ox + halfX + 1e-6) {
          errors.push('Step "${step.id}" X (${JobDocumentHelpers.round3(px)}mm) exceeds workspace X bounds [${JobDocumentHelpers.round3(ox - halfX)}, ${JobDocumentHelpers.round3(ox + halfX)}]mm');
        }
        if (py < oy - halfY - 1e-6 || py > oy + halfY + 1e-6) {
          errors.push('Step "${step.id}" Y (${JobDocumentHelpers.round3(py)}mm) exceeds workspace Y bounds [${JobDocumentHelpers.round3(oy - halfY)}, ${JobDocumentHelpers.round3(oy + halfY)}]mm');
        }
        if (pz < oz - halfZ - 1e-6 || pz > oz + job.workspace.z + 1e-6) {
          errors.push('Step "${step.id}" Z (${JobDocumentHelpers.round3(pz)}mm) exceeds workspace Z bounds [${JobDocumentHelpers.round3(oz - halfZ)}, ${JobDocumentHelpers.round3(oz + job.workspace.z)}]mm');
        }
        if (wsMaxReach != null) {
          final dx = px - ox;
          final dy = py - oy;
          final dz = pz - oz;
          final r = Math.sqrt(dx * dx + dy * dy + dz * dz);
          if (r > wsMaxReach + 1e-6) {
            errors.push('Step "${step.id}" reach (${JobDocumentHelpers.round3(r)}mm) exceeds workspace max_reach (${JobDocumentHelpers.round3(wsMaxReach)}mm)');
          }
        }
      }
    }
    return errors;
  }

  static function summarizeJob(path:Null<String>, job:ParsedMissionJob,
      attachment:Null<JsonValue>):JsonValue {
    final machine = job.machine;
    final machineJson:JsonValue = if (machine == null) {
      Null;
    } else {
      final robotOcc = machine.robotOccurrence;
      final toolOcc = machine.toolOccurrence;
      final tableOcc = machine.worktableOccurrence;
      JobDocumentHelpers.obj([
        JsonField("tool_port", Text(machine.toolPort)),
        JsonField("work_origin_port", Text(machine.workOriginPort)),
        JsonField("robot_occurrence", robotOcc == null ? Null : Text(robotOcc)),
        JsonField("tool_occurrence", toolOcc == null ? Null : Text(toolOcc)),
        JsonField("worktable_occurrence", tableOcc == null ? Null : Text(tableOcc))
      ]);
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text(MissionJobExtension.DOCUMENT_KIND)),
      JsonField("path", path == null ? Null : Text(path)),
      JsonField("label", Text(job.label)),
      JsonField("units", Text(job.units)),
      JsonField("machine", machineJson),
      JsonField("joints", List([
        for (j in job.joints) JobDocumentHelpers.obj([
          JsonField("name", Text(j.name)),
          JsonField("kind", Text(j.kind)),
          JsonField("joint", j.joint == null ? Null : Text(j.joint)),
          JsonField("stage", j.stage == null ? Null : Text(j.stage))
        ])
      ])),
      JsonField("workspace", JobDocumentHelpers.obj([
        JsonField("label", Text(job.workspace.label)),
        JsonField("x", Number(JobDocumentHelpers.round3(job.workspace.x))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.workspace.y))),
        JsonField("z", Number(JobDocumentHelpers.round3(job.workspace.z))),
        JsonField("max_reach", job.workspace.maxReachMm == null ? Null
          : Number(JobDocumentHelpers.round3(job.workspace.maxReachMm))),
        JsonField("origin", List([for (v in job.workspace.origin) Number(JobDocumentHelpers.round3(v))]))
      ])),
      JsonField("tool", JobDocumentHelpers.obj([
        JsonField("label", Text(job.tool.label)),
        JsonField("mode", Text(job.tool.mode)),
        JsonField("speed", Number(JobDocumentHelpers.round3(job.tool.defaultSpeedMmS))),
        JsonField("max_torque", job.tool.maxTorqueNm == null ? Null
          : Number(JobDocumentHelpers.round3(job.tool.maxTorqueNm))),
        JsonField("vacuum", job.tool.vacuumKpa == null ? Null
          : Number(JobDocumentHelpers.round3(job.tool.vacuumKpa))),
        JsonField("payload", job.tool.payloadKg == null ? Null
          : Number(JobDocumentHelpers.round3(job.tool.payloadKg)))
      ])),
      JsonField("cycle", JobDocumentHelpers.obj([
        JsonField("repeat", Integer(job.cycle.repeatCount)),
        JsonField("approach_clearance", Number(JobDocumentHelpers.round3(job.cycle.approachClearanceMm))),
        JsonField("dwell_default", Number(JobDocumentHelpers.round3(job.cycle.dwellDefaultS)))
      ])),
      JsonField("envelope", JobDocumentHelpers.obj([
        JsonField("x", Number(JobDocumentHelpers.round3(job.envelopeX))),
        JsonField("y", Number(JobDocumentHelpers.round3(job.envelopeY))),
        JsonField("z", Number(JobDocumentHelpers.round3(job.envelopeZ))),
        JsonField("max_radius", Number(JobDocumentHelpers.round3(job.maxRadiusMm)))
      ])),
      JsonField("steps", List([
        for (s in job.steps) JobDocumentHelpers.obj([
          JsonField("id", Text(s.id)),
          JsonField("label", Text(s.label)),
          JsonField("kind", Text(s.kind)),
          JsonField("speed", Number(JobDocumentHelpers.round3(s.speedMmS))),
          JsonField("tool_active", Bool(s.toolActive)),
          JsonField("targets", Integer(s.jointTargets.length))
        ])
      ]))
    ];
    if (attachment != null) fields.push(JsonField("attachment", attachment));
    return JobDocumentHelpers.obj(fields);
  }

  public function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate>
    return CamPostProcessor.estimateCycleTime(payload);
}
