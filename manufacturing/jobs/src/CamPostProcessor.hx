package materia.jobs;

import materia.component.extensions.DocumentKindContribution.CycleTimeEstimate;
import materia.component.extensions.ExtensionCapability;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import std.collections.ReadonlyArray;

/** Structured shop-floor CAM / robot program output produced by `CamPostProcessor`. */
struct CamPostResult {
  public final kind:String;
  public final format:String;
  public final extension:String;
  public final lineCount:Int;
  public final estimatedCycleTimeSec:Float;
  public final programText:String;
  public final estimatedDistanceMm:Float;
  public final operationCount:Int;
}

/**
 * Pure-data shop-floor CAM and robot post-processors for all 5 declarative `.job.hxon`
 * attachment kinds (`MachiningJobAttachment`, `PrintJobAttachment`, `WireCutJobAttachment`,
 * `MissionJobAttachment`, `PressBrakeJobAttachment`) with zero OCCT or UI dependencies.
 */
class CamPostProcessor {
  static final SUPPORTED_CAM_FORMATS:ReadonlyArray<String> = [
    "auto",
    "gcode",
    "grbl",
    "linuxcnc",
    "klipper",
    "marlin",
    "xyuv",
    "urscript",
    "bend-csv"
  ];

  /** True when `format` is one of the recognized shop-floor CAM / robot post-processor dialects. */
  public static function isSupportedCamFormat(format:Null<String>):Bool {
    if (format == null) return false;
    final norm = format.trim().toLowerCase();
    return norm != "" && SUPPORTED_CAM_FORMATS.contains(norm);
  }

  /** Canonical open document kind ID for a supported declarative job capability, or null. */
  public static function documentKindOf(capability:ExtensionCapability):Null<String> {
    if (capability is MachiningJobAttachment) return MachiningJobExtension.DOCUMENT_KIND;
    if (capability is PrintJobAttachment) return PrintJobExtension.DOCUMENT_KIND;
    if (capability is WireCutJobAttachment) return WireCutJobExtension.DOCUMENT_KIND;
    if (capability is MissionJobAttachment) return MissionJobExtension.DOCUMENT_KIND;
    if (capability is PressBrakeJobAttachment) return PressBrakeJobExtension.DOCUMENT_KIND;
    return null;
  }

  /** Natural default shop-floor post-processor format for a supported job capability (`--format auto`). */
  public static function defaultFormat(capability:ExtensionCapability):Null<String> {
    if (capability is MachiningJobAttachment) return "grbl";
    if (capability is PrintJobAttachment) return "klipper";
    if (capability is WireCutJobAttachment) return "xyuv";
    if (capability is MissionJobAttachment) return "urscript";
    if (capability is PressBrakeJobAttachment) return "bend-csv";
    return null;
  }

  /** File extension (without leading dot) associated with a canonical post-processor format. */
  public static function extensionForFormat(format:String):String {
    return switch format.trim().toLowerCase() {
      case "grbl": "nc";
      case "linuxcnc": "ngc";
      case "klipper" | "marlin" | "gcode": "gcode";
      case "xyuv": "nc";
      case "urscript": "script";
      case "bend-csv": "csv";
      default: "txt";
    };
  }

  /** First `maxLines` lines of `programText` joined by `\n`, suitable for compact RPC/CLI previews. */
  public static function previewHead(programText:String, maxLines:Int = 12):String {
    if (maxLines <= 0 || programText == "") return "";
    final allLines = programText.split("\n");
    final take = allLines.length < maxLines ? allLines.length : maxLines;
    return allLines.slice(0, take).join("\n");
  }

  /**
   * Single source of truth for deterministic cycle-time and process-distance estimation across
   * CAM post-processing (`materia export-cam`, browser CAM export) and engineering verification
   * (`ProjectVerificationGate` / `materia verify`). Returns `null` for non-job capabilities.
   */
  public static function estimateCycleTime(payload:ExtensionCapability):Null<CycleTimeEstimate> {
    if (defaultFormat(payload) == null) return null;
    return switch post(payload, "auto") {
      case Ok(res): CycleTimeEstimate(res.estimatedCycleTimeSec, res.estimatedDistanceMm, res.operationCount);
      case Err(_): null;
    };
  }

  /**
   * Dispatch a validated declarative job attachment to its shop-floor post-processor.
   * When `format` is null, empty, or `"auto"`, selects the natural format for the job kind.
   */
  public static function post(capability:ExtensionCapability, ?format:String):Result<CamPostResult, String> {
    final requested = (format ?? "auto").trim().toLowerCase();
    final effective = requested == "" ? "auto" : requested;

    if (capability is MachiningJobAttachment) {
      final dialect = effective == "auto" ? "grbl" : effective;
      return postMachining(capability, dialect);
    }
    if (capability is PrintJobAttachment) {
      final dialect = effective == "auto" ? "klipper" : effective;
      return postPrint(capability, dialect);
    }
    if (capability is WireCutJobAttachment) {
      final dialect = effective == "auto" ? "xyuv" : effective;
      return postWireCut(capability, dialect);
    }
    if (capability is MissionJobAttachment) {
      final dialect = effective == "auto" ? "urscript" : effective;
      return postMission(capability, dialect);
    }
    if (capability is PressBrakeJobAttachment) {
      final dialect = effective == "auto" ? "bend-csv" : effective;
      return postPressBrake(capability, dialect);
    }
    return Err("Unsupported attachment capability for CAM post-processing");
  }

  /** 1. CNC Milling post-processor (`grbl`, `linuxcnc`, `gcode`). */
  public static function postMachining(job:MachiningJobAttachment,
      format:String = "grbl"):Result<CamPostResult, String> {
    return MillingPostProcessor.post(job, format);
  }

  /** 2. 3D Printing post-processor (`klipper`, `marlin`, `gcode`). */
  public static function postPrint(job:PrintJobAttachment,
      format:String = "klipper"):Result<CamPostResult, String> {
    return PrintPostProcessor.post(job, format);
  }

  /** 3. 4-Axis Hot-Wire Foam Cutting post-processor (`xyuv`, `gcode`). */
  public static function postWireCut(job:WireCutJobAttachment,
      format:String = "xyuv"):Result<CamPostResult, String> {
    return WireCutPostProcessor.post(job, format);
  }

  /** 4. Robotic Workcell Mission post-processor (`urscript`). */
  public static function postMission(job:MissionJobAttachment,
      format:String = "urscript"):Result<CamPostResult, String> {
    return MissionPostProcessor.post(job, format);
  }

  /** 5. Press-Brake Sheet Bending post-processor (`bend-csv`). */
  public static function postPressBrake(job:PressBrakeJobAttachment,
      format:String = "bend-csv"):Result<CamPostResult, String> {
    return PressBrakePostProcessor.post(job, format);
  }
}
