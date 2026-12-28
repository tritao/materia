package componentkit.extensions;

import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import componentkit.extensions.MachiningJobExtension.MachiningJobExplicitOperation;
import componentkit.extensions.MachiningJobExtension.MachiningJobExplicitTool;
import componentkit.extensions.MissionJobExtension.MissionJobAttachment;
import componentkit.extensions.MissionJobExtension.MissionJobStep;
import componentkit.extensions.PressBrakeJobExtension.PressBrakeJobAttachment;
import componentkit.extensions.PrintJobExtension.PrintJobAttachment;
import componentkit.extensions.PrintJobExtension.PrintJobRegion;
import componentkit.extensions.WireCutJobExtension.WireCutJobAttachment;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;

/** Deterministic cycle-time and process-distance estimate shared by CAM post-processing and verification gates. */
struct CycleTimeEstimate {
  public final seconds:Float;
  public final distanceMm:Float;
  public final operations:Int;
}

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

private typedef MillingEmitState = {
  var lines:Array<String>;
  var cycleSec:Float;
  var distanceMm:Float;
  var curX:Float;
  var curY:Float;
  var curZ:Float;
  final safeZ:Float;
}

private typedef PrintEmitState = {
  var lines:Array<String>;
  var cycleSec:Float;
  var distanceMm:Float;
  var curX:Float;
  var curY:Float;
  final ePerMm:Float;
  final printFeed:Float;
  final travelFeed:Float;
}

private typedef PrintLayerBounds = {
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
}

/**
 * Pure-data shop-floor CAM and robot post-processors for all 5 declarative `.job.hxon`
 * attachment kinds (`MachiningJobAttachment`, `PrintJobAttachment`, `WireCutJobAttachment`,
 * `MissionJobAttachment`, `PressBrakeJobAttachment`) with zero OCCT or UI dependencies.
 */
class CamPostProcessor {
  static inline final RAPID_MM_PER_MIN = 3000.0;
  static inline final DEFAULT_SAFE_Z_MM = 15.0;
  static inline final RETRACT_CLEARANCE_MM = 2.0;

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
    final dialect = format.trim().toLowerCase();
    if (dialect != "grbl" && dialect != "linuxcnc" && dialect != "gcode") {
      return Err('Format "$format" is not supported for machining-job (expected auto, grbl, linuxcnc, or gcode)');
    }
    if (job.operations.length == 0) return Err("Machining job has no operations to post-process");
    final explicit = try job.explicit();

    final toolNumberById = Map<String, Int>();
    for (i in 0...explicit.tools.length) {
      toolNumberById.set(explicit.tools[i].id, i + 1);
    }

    final state:MillingEmitState = {
      lines: [],
      cycleSec: 0.0,
      distanceMm: 0.0,
      curX: 0.0,
      curY: 0.0,
      curZ: DEFAULT_SAFE_Z_MM,
      safeZ: DEFAULT_SAFE_Z_MM
    };

    final lines = state.lines;
    lines.push("%");
    lines.push('(Materia CAM Post-Processor - ${dialect.toUpperCase()})');
    lines.push('(Job: ${sanitizeComment(job.label)})');
    lines.push('(Stock: ${sanitizeComment(job.stock.material)} ${f3(job.stock.x)} x ${f3(job.stock.y)} x ${f3(job.stock.z)} mm)');
    if (dialect == "linuxcnc") {
      lines.push("G21 G90 G17 G94 G40 G49 G80 G54");
    } else {
      lines.push("G21 G90 G17 G94");
    }
    lines.push('G0 Z${f3(state.safeZ)}');

    var activeToolId:Null<String> = null;
    for (op in explicit.operations) {
      final tool = explicit.toolById(op.toolId);
      if (tool == null) return Err('Operation "${op.id}" references missing tool "#${op.toolId}"');
      final toolNum = toolNumberById.get(tool.id) ?? 1;

      if (activeToolId != tool.id) {
        if (activeToolId != null) {
          lines.push("M5");
          lines.push('G0 Z${f3(state.safeZ)}');
        }
        lines.push('(Tool T$toolNum: ${sanitizeComment(tool.label)} D=${f3(tool.diameter)}mm ${tool.flutes}F S=${f0(tool.rpm)})');
        lines.push('T$toolNum M6');
        lines.push('M3 S${f0(tool.rpm)}');
        lines.push("G4 P1.0");
        state.cycleSec += 3.0;
        activeToolId = tool.id;
      }

      emitMillingOperation(state, job, op, tool);
    }

    lines.push("M5");
    lines.push('G0 Z${f3(state.safeZ)}');
    lines.push("G53 G0 X0.000 Y0.000");
    lines.push("M30");
    lines.push("%");

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(MachiningJobExtension.DOCUMENT_KIND, dialect, extensionForFormat(dialect),
      lines.length, state.cycleSec.roundTo(2), text, state.distanceMm.roundTo(2), job.operations.length));
  }

  static function emitMillingOperation(state:MillingEmitState, job:MachiningJobAttachment,
      op:MachiningJobExplicitOperation, tool:MachiningJobExplicitTool):Void {
    final lines = state.lines;
    lines.push('(Operation: ${sanitizeComment(op.label)} [${op.kind}] depth=${f3(op.depth)}mm F=${f1(op.feedrate)})');

    final ox = job.stock.origin[0];
    final oy = job.stock.origin[1];
    final opW = op.boundsX ?? job.stock.x;
    final opH = op.boundsY ?? job.stock.y;
    final toolR = tool.diameter * 0.5;
    final rawStepdown = op.stepdown ?? Math.min(op.depth, Math.max(0.5, tool.diameter * 0.5));
    final stepdown = rawStepdown > 0.0 ? rawStepdown : op.depth;
    final plungeFeed = Math.max(50.0, op.feedrate * 0.4);
    final stepover = Math.max(0.5, tool.diameter * 0.65);

    switch op.kind {
      case "facing":
        emitFacingOp(state, {
          ox: ox,
          oy: oy,
          opW: opW,
          opH: opH,
          toolR: toolR,
          depth: op.depth,
          stepdown: stepdown,
          stepover: stepover,
          feedrate: op.feedrate,
          plungeFeed: plungeFeed
        });
      case "pocket":
        emitPocketOp(state, {
          ox: ox,
          oy: oy,
          opW: opW,
          opH: opH,
          toolR: toolR,
          depth: op.depth,
          stepdown: stepdown,
          stepover: stepover,
          feedrate: op.feedrate,
          plungeFeed: plungeFeed
        });
      case "drill":
        emitDrillOp(state, ox, oy, opW, opH, op, tool);
      case "profile":
        emitProfileOp(state, {
          ox: ox,
          oy: oy,
          opW: opW,
          opH: opH,
          toolR: toolR,
          depth: op.depth,
          stepdown: stepdown,
          stepover: stepover,
          feedrate: op.feedrate,
          plungeFeed: plungeFeed
        });
      default:
        emitProfileOp(state, {
          ox: ox,
          oy: oy,
          opW: opW,
          opH: opH,
          toolR: toolR,
          depth: op.depth,
          stepdown: stepdown,
          stepover: stepover,
          feedrate: op.feedrate,
          plungeFeed: plungeFeed
        });
    }
  }

  static function zPasses(depth:Float, stepdown:Float):Array<Float> {
    final passes:Array<Float> = [];
    final safeStep = stepdown > 1e-4 ? stepdown : depth;
    var cur = safeStep;
    while (cur < depth - 1e-6) {
      passes.push(cur);
      cur += safeStep;
    }
    passes.push(depth);
    return passes;
  }

  static function millRapid(state:MillingEmitState, x:Float, y:Float, z:Float):Void {
    final dist = dist3(state.curX, state.curY, state.curZ, x, y, z);
    state.distanceMm += dist;
    state.cycleSec += (dist / RAPID_MM_PER_MIN) * 60.0;
    state.curX = x;
    state.curY = y;
    state.curZ = z;
  }

  static function millFeed(state:MillingEmitState, x:Float, y:Float, z:Float, feed:Float):Void {
    final dist = dist3(state.curX, state.curY, state.curZ, x, y, z);
    state.distanceMm += dist;
    state.cycleSec += (dist / Math.max(1.0, feed)) * 60.0;
    state.curX = x;
    state.curY = y;
    state.curZ = z;
  }

  static function emitFacingOp(state:MillingEmitState, cfg:{final ox:Float;
  final oy:Float;
  final opW:Float;
  final opH:Float;
  final toolR:Float;
  final depth:Float;
  final stepdown:Float;
  final stepover:Float;
  final feedrate:Float;
  final plungeFeed:Float;
  }):Void {
    final lines = state.lines;
    final xMin = cfg.ox - cfg.opW * 0.5 - cfg.toolR;
    final xMax = cfg.ox + cfg.opW * 0.5 + cfg.toolR;
    final yStart = cfg.oy - cfg.opH * 0.5 + cfg.toolR;
    final yEnd = cfg.oy + cfg.opH * 0.5 - cfg.toolR;
    final yPositions:Array<Float> = [];
    if (yStart >= yEnd) {
      yPositions.push(cfg.oy);
    } else {
      var y = yStart;
      while (y < yEnd - 1e-6) {
        yPositions.push(y);
        y += cfg.stepover;
      }
      yPositions.push(yEnd);
    }

    for (zDepth in zPasses(cfg.depth, cfg.stepdown)) {
      final z = -zDepth;
      lines.push('G0 Z${f3(state.safeZ)}');
      millRapid(state, state.curX, state.curY, state.safeZ);
      lines.push('G0 X${f3(xMin)} Y${f3(yPositions[0])}');
      millRapid(state, xMin, yPositions[0], state.safeZ);
      lines.push('G1 Z${f3(z)} F${f1(cfg.plungeFeed)}');
      millFeed(state, xMin, yPositions[0], z, cfg.plungeFeed);

      var forward = true;
      for (idx in 0...yPositions.length) {
        final y = yPositions[idx];
        if (idx > 0) {
          lines.push('G1 Y${f3(y)} F${f1(cfg.feedrate)}');
          millFeed(state, state.curX, y, z, cfg.feedrate);
        }
        final targetX = forward ? xMax : xMin;
        lines.push('G1 X${f3(targetX)} F${f1(cfg.feedrate)}');
        millFeed(state, targetX, y, z, cfg.feedrate);
        forward = !forward;
      }
    }
    lines.push('G0 Z${f3(state.safeZ)}');
    millRapid(state, state.curX, state.curY, state.safeZ);
  }

  static function emitPocketOp(state:MillingEmitState, cfg:{final ox:Float;
  final oy:Float;
  final opW:Float;
  final opH:Float;
  final toolR:Float;
  final depth:Float;
  final stepdown:Float;
  final stepover:Float;
  final feedrate:Float;
  final plungeFeed:Float;
  }):Void {
    final lines = state.lines;
    final maxHalfX = Math.max(0.0, cfg.opW * 0.5 - cfg.toolR);
    final maxHalfY = Math.max(0.0, cfg.opH * 0.5 - cfg.toolR);

    for (zDepth in zPasses(cfg.depth, cfg.stepdown)) {
      final z = -zDepth;
      lines.push('G0 Z${f3(state.safeZ)}');
      millRapid(state, state.curX, state.curY, state.safeZ);
      lines.push('G0 X${f3(cfg.ox)} Y${f3(cfg.oy)}');
      millRapid(state, cfg.ox, cfg.oy, state.safeZ);
      lines.push('G1 Z${f3(z)} F${f1(cfg.plungeFeed)}');
      millFeed(state, cfg.ox, cfg.oy, z, cfg.plungeFeed);

      if (maxHalfX <= 1e-4 && maxHalfY <= 1e-4) continue;

      final maxSpan = Math.max(maxHalfX, maxHalfY);
      final rawRings = Math.ceil(maxSpan / cfg.stepover);
      final ringCount = rawRings > 1 ? rawRings : 1;
      for (ring in 1...ringCount + 1) {
        final frac = ring / ringCount;
        final hx = maxHalfX * frac;
        final hy = maxHalfY * frac;
        final x0 = cfg.ox - hx;
        final x1 = cfg.ox + hx;
        final y0 = cfg.oy - hy;
        final y1 = cfg.oy + hy;
        lines.push('G1 X${f3(x0)} Y${f3(y0)} F${f1(cfg.feedrate)}');
        millFeed(state, x0, y0, z, cfg.feedrate);
        lines.push('G1 X${f3(x1)} Y${f3(y0)}');
        millFeed(state, x1, y0, z, cfg.feedrate);
        lines.push('G1 X${f3(x1)} Y${f3(y1)}');
        millFeed(state, x1, y1, z, cfg.feedrate);
        lines.push('G1 X${f3(x0)} Y${f3(y1)}');
        millFeed(state, x0, y1, z, cfg.feedrate);
        lines.push('G1 X${f3(x0)} Y${f3(y0)}');
        millFeed(state, x0, y0, z, cfg.feedrate);
      }
    }
    lines.push('G0 Z${f3(state.safeZ)}');
    millRapid(state, state.curX, state.curY, state.safeZ);
  }

  static function emitDrillOp(state:MillingEmitState, ox:Float, oy:Float, opW:Float, opH:Float,
      op:MachiningJobExplicitOperation, tool:MachiningJobExplicitTool):Void {
    final lines = state.lines;
    final holes:Array<{x:Float, y:Float}> = [];
    if (op.boundsX != null && op.boundsY != null && opW > tool.diameter && opH > tool.diameter) {
      final hx = opW * 0.5;
      final hy = opH * 0.5;
      holes.push({x: ox - hx, y: oy - hy});
      holes.push({x: ox + hx, y: oy - hy});
      holes.push({x: ox + hx, y: oy + hy});
      holes.push({x: ox - hx, y: oy + hy});
    } else {
      holes.push({x: ox, y: oy});
    }

    final usePeck = op.depth > tool.diameter * 1.5;
    final peckQ = op.stepdown ?? Math.max(1.0, tool.diameter * 0.75);
    lines.push('G0 Z${f3(state.safeZ)}');
    millRapid(state, state.curX, state.curY, state.safeZ);

    for (idx in 0...holes.length) {
      final h = holes[idx];
      if (idx == 0) {
        if (usePeck) {
          lines.push('G83 X${f3(h.x)} Y${f3(h.y)} Z${f3(-op.depth)} R${f3(RETRACT_CLEARANCE_MM)} Q${f3(peckQ)} F${f1(op.feedrate)}');
        } else {
          lines.push('G81 X${f3(h.x)} Y${f3(h.y)} Z${f3(-op.depth)} R${f3(RETRACT_CLEARANCE_MM)} F${f1(op.feedrate)}');
        }
      } else {
        lines.push('X${f3(h.x)} Y${f3(h.y)}');
      }
      millRapid(state, h.x, h.y, state.safeZ);
      final peckCount = usePeck ? Math.max(1, Math.ceil(op.depth / peckQ)) : 1;
      state.distanceMm += op.depth * 2.0;
      state.cycleSec += (op.depth / Math.max(1.0, op.feedrate)) * 60.0 + peckCount * 0.4;
    }
    lines.push("G80");
    lines.push('G0 Z${f3(state.safeZ)}');
    millRapid(state, state.curX, state.curY, state.safeZ);
  }

  static function emitProfileOp(state:MillingEmitState, cfg:{final ox:Float;
  final oy:Float;
  final opW:Float;
  final opH:Float;
  final toolR:Float;
  final depth:Float;
  final stepdown:Float;
  final stepover:Float;
  final feedrate:Float;
  final plungeFeed:Float;
  }):Void {
    final lines = state.lines;
    final x0 = cfg.ox - cfg.opW * 0.5 - cfg.toolR;
    final x1 = cfg.ox + cfg.opW * 0.5 + cfg.toolR;
    final y0 = cfg.oy - cfg.opH * 0.5 - cfg.toolR;
    final y1 = cfg.oy + cfg.opH * 0.5 + cfg.toolR;

    for (zDepth in zPasses(cfg.depth, cfg.stepdown)) {
      final z = -zDepth;
      lines.push('G0 Z${f3(state.safeZ)}');
      millRapid(state, state.curX, state.curY, state.safeZ);
      lines.push('G0 X${f3(x0)} Y${f3(y0)}');
      millRapid(state, x0, y0, state.safeZ);
      lines.push('G1 Z${f3(z)} F${f1(cfg.plungeFeed)}');
      millFeed(state, x0, y0, z, cfg.plungeFeed);
      lines.push('G1 X${f3(x1)} Y${f3(y0)} F${f1(cfg.feedrate)}');
      millFeed(state, x1, y0, z, cfg.feedrate);
      lines.push('G1 X${f3(x1)} Y${f3(y1)}');
      millFeed(state, x1, y1, z, cfg.feedrate);
      lines.push('G1 X${f3(x0)} Y${f3(y1)}');
      millFeed(state, x0, y1, z, cfg.feedrate);
      lines.push('G1 X${f3(x0)} Y${f3(y0)}');
      millFeed(state, x0, y0, z, cfg.feedrate);
    }
    lines.push('G0 Z${f3(state.safeZ)}');
    millRapid(state, state.curX, state.curY, state.safeZ);
  }

  /** 2. 3D Printing post-processor (`klipper`, `marlin`, `gcode`). */
  public static function postPrint(job:PrintJobAttachment,
      format:String = "klipper"):Result<CamPostResult, String> {
    final dialect = format.trim().toLowerCase();
    if (dialect != "klipper" && dialect != "marlin" && dialect != "gcode") {
      return Err('Format "$format" is not supported for print-job (expected auto, klipper, marlin, or gcode)');
    }
    if (job.regions.length == 0 && job.moves.length == 0) {
      return Err("Print job has no regions or moves to post-process");
    }

    final filRadius = job.filament.diameter * 0.5;
    final filArea = Math.PI * filRadius * filRadius;
    final ePerMm = filArea > 1e-9 ? (job.extruder.lineWidth * job.extruder.layerHeight) / filArea : 0.0;
    final state:PrintEmitState = {
      lines: [],
      cycleSec: 45.0, // bed + hotend heat-up & homing baseline
      distanceMm: 0.0,
      curX: 0.0,
      curY: 0.0,
      ePerMm: ePerMm,
      printFeed: job.extruder.printSpeed * 60.0,
      travelFeed: job.extruder.travelSpeed * 60.0
    };
    final lines = state.lines;

    lines.push('; Materia CAM Post-Processor - ${dialect.toUpperCase()}');
    lines.push('; Job: ${job.label}');
    lines.push('; Filament: ${job.filament.material} D=${f2(job.filament.diameter)}mm Nozzle=${f0(job.filament.nozzleTemp)}C Bed=${f0(job.filament.bedTemp)}C');
    lines.push('; Extruder: nozzle=${f2(job.extruder.nozzleDiameter)}mm layer=${f2(job.extruder.layerHeight)}mm line=${f2(job.extruder.lineWidth)}mm');
    if (dialect == "klipper") {
      lines.push('; START_PRINT BED_TEMP=${f0(job.filament.bedTemp)} EXTRUDER_TEMP=${f0(job.filament.nozzleTemp)}');
    }
    lines.push('M140 S${f0(job.filament.bedTemp)}');
    lines.push('M104 S${f0(job.filament.nozzleTemp)}');
    lines.push("G28");
    lines.push('M190 S${f0(job.filament.bedTemp)}');
    lines.push('M109 S${f0(job.filament.nozzleTemp)}');
    lines.push("G21");
    lines.push("G90");
    lines.push("M83");
    lines.push("G92 E0");

    // Explicit moves if authored directly
    if (job.moves.length > 0) {
      var curLayer = -1;
      for (mv in job.moves) {
        if (mv.layer != curLayer) {
          curLayer = mv.layer;
          lines.push('; LAYER:$curLayer');
          lines.push('G0 Z${f3(mv.to[2])} F${f0(state.travelFeed)}');
        }
        emitPrintTravel(state, mv.from[0], mv.from[1]);
        if (mv.extrude) {
          emitPrintExtrude(state, mv.to[0], mv.to[1]);
        } else {
          emitPrintTravel(state, mv.to[0], mv.to[1]);
        }
      }
    }

    // Parametric regions sliced layer-by-layer
    if (job.regions.length > 0) {
      var maxTop = 0.0;
      for (region in job.regions) {
        final top = region.origin[2] + region.height;
        if (top > maxTop) maxTop = top;
      }
      final layerH = job.extruder.layerHeight;
      final rawLayers = Math.ceil(maxTop / layerH);
      final totalLayers = rawLayers > 1 ? rawLayers : 1;
      for (layerIdx in 1...totalLayers + 1) {
        final z = layerIdx * layerH;
        lines.push('; LAYER:$layerIdx Z=${f3(z)}');
        lines.push('G0 Z${f3(z)} F${f0(state.travelFeed)}');
        for (region in job.regions) {
          final zStart = region.origin[2];
          final zEnd = zStart + region.height;
          if (z < zStart - 1e-6 || z > zEnd + layerH * 0.5) continue;
          final isSolidLayer = layerIdx == 1 || layerIdx == totalLayers;
          emitPrintRegionLayer(state, region, job.extruder.lineWidth, layerIdx, isSolidLayer);
        }
      }
    }

    if (dialect == "klipper") {
      lines.push("; END_PRINT");
    }
    lines.push("G91");
    lines.push("G1 E-2.0000 F1800");
    lines.push("G0 Z5.000 F600");
    lines.push("G90");
    lines.push("M104 S0");
    lines.push("M140 S0");
    lines.push("G28 X Y");
    lines.push("M84");

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(PrintJobExtension.DOCUMENT_KIND, dialect, extensionForFormat(dialect),
      lines.length, state.cycleSec.roundTo(2), text, state.distanceMm.roundTo(2),
      job.regions.length + job.moves.length));
  }

  static function emitPrintTravel(state:PrintEmitState, x:Float, y:Float):Void {
    final d = dist2(state.curX, state.curY, x, y);
    if (d <= 1e-6) return;
    state.lines.push('G0 X${f3(x)} Y${f3(y)} F${f0(state.travelFeed)}');
    state.distanceMm += d;
    state.cycleSec += (d / Math.max(1.0, state.travelFeed)) * 60.0;
    state.curX = x;
    state.curY = y;
  }

  static function emitPrintExtrude(state:PrintEmitState, x:Float, y:Float):Void {
    final d = dist2(state.curX, state.curY, x, y);
    if (d <= 1e-6) return;
    final eVal = d * state.ePerMm;
    state.lines.push('G1 X${f3(x)} Y${f3(y)} E${f4(eVal)} F${f0(state.printFeed)}');
    state.distanceMm += d;
    state.cycleSec += (d / Math.max(1.0, state.printFeed)) * 60.0;
    state.curX = x;
    state.curY = y;
  }

  static function emitPrintRegionLayer(state:PrintEmitState, region:PrintJobRegion, lineWidth:Float,
      layerIdx:Int, isSolidLayer:Bool):Void {
    final cx = region.origin[0];
    final cy = region.origin[1];
    final halfX = region.x * 0.5;
    final halfY = region.y * 0.5;

    // Emit walls (outer to inner)
    for (w in 0...region.walls) {
      final inset = (w + 0.5) * lineWidth;
      final rx = halfX - inset;
      final ry = halfY - inset;
      if (rx <= 0.1 || ry <= 0.1) break;
      if (region.kind == "cylinder") {
        emitPrintEllipseLoop(state, cx, cy, rx, ry, 24);
      } else {
        emitPrintRectLoop(state, cx - rx, cx + rx, cy - ry, cy + ry);
      }
    }

    // Emit rectilinear infill inside inner wall
    final effectiveInfill = isSolidLayer ? 100.0 : region.infill;
    if (effectiveInfill <= 0.0) return;

    final innerInset = (region.walls + 0.5) * lineWidth;
    final inHalfX = halfX - innerInset;
    final inHalfY = halfY - innerInset;
    if (inHalfX <= 0.2 || inHalfY <= 0.2) return;

    final density = Math.min(1.0, Math.max(0.05, effectiveInfill / 100.0));
    final spacing = lineWidth / density;
    final bounds:PrintLayerBounds = {
      minX: cx - inHalfX,
      maxX: cx + inHalfX,
      minY: cy - inHalfY,
      maxY: cy + inHalfY
    };
    final horizontal = (layerIdx % 2) == 1;
    if (region.kind == "cylinder") {
      emitCylinderInfill(state, cx, cy, inHalfX, inHalfY, spacing, horizontal);
    } else {
      emitBoxInfill(state, bounds, spacing, horizontal);
    }
  }

  static function emitPrintRectLoop(state:PrintEmitState, x0:Float, x1:Float, y0:Float, y1:Float):Void {
    emitPrintTravel(state, x0, y0);
    emitPrintExtrude(state, x1, y0);
    emitPrintExtrude(state, x1, y1);
    emitPrintExtrude(state, x0, y1);
    emitPrintExtrude(state, x0, y0);
  }

  static function emitPrintEllipseLoop(state:PrintEmitState, cx:Float, cy:Float, rx:Float, ry:Float,
      segments:Int):Void {
    final startX = cx + rx;
    final startY = cy;
    emitPrintTravel(state, startX, startY);
    for (s in 1...segments + 1) {
      final angle = (2.0 * Math.PI * s) / segments;
      emitPrintExtrude(state, cx + rx * Math.cos(angle), cy + ry * Math.sin(angle));
    }
  }

  static function emitBoxInfill(state:PrintEmitState, b:PrintLayerBounds, spacing:Float,
      horizontal:Bool):Void {
    var flip = false;
    if (horizontal) {
      var y = b.minY;
      while (y <= b.maxY + 1e-6) {
        final xStart = flip ? b.maxX : b.minX;
        final xEnd = flip ? b.minX : b.maxX;
        emitPrintTravel(state, xStart, y);
        emitPrintExtrude(state, xEnd, y);
        flip = !flip;
        y += spacing;
      }
    } else {
      var x = b.minX;
      while (x <= b.maxX + 1e-6) {
        final yStart = flip ? b.maxY : b.minY;
        final yEnd = flip ? b.minY : b.maxY;
        emitPrintTravel(state, x, yStart);
        emitPrintExtrude(state, x, yEnd);
        flip = !flip;
        x += spacing;
      }
    }
  }

  static function emitCylinderInfill(state:PrintEmitState, cx:Float, cy:Float, rx:Float, ry:Float,
      spacing:Float, horizontal:Bool):Void {
    var flip = false;
    if (horizontal) {
      var dy = -ry + spacing * 0.5;
      while (dy < ry) {
        final ratio = dy / ry;
        final chord = rx * Math.sqrt(Math.max(0.0, 1.0 - ratio * ratio));
        if (chord > 0.2) {
          final y = cy + dy;
          final xStart = flip ? cx + chord : cx - chord;
          final xEnd = flip ? cx - chord : cx + chord;
          emitPrintTravel(state, xStart, y);
          emitPrintExtrude(state, xEnd, y);
          flip = !flip;
        }
        dy += spacing;
      }
    } else {
      var dx = -rx + spacing * 0.5;
      while (dx < rx) {
        final ratio = dx / rx;
        final chord = ry * Math.sqrt(Math.max(0.0, 1.0 - ratio * ratio));
        if (chord > 0.2) {
          final x = cx + dx;
          final yStart = flip ? cy + chord : cy - chord;
          final yEnd = flip ? cy - chord : cy + chord;
          emitPrintTravel(state, x, yStart);
          emitPrintExtrude(state, x, yEnd);
          flip = !flip;
        }
        dx += spacing;
      }
    }
  }

  /** 3. 4-Axis Hot-Wire Foam Cutting post-processor (`xyuv`, `gcode`). */
  public static function postWireCut(job:WireCutJobAttachment,
      format:String = "xyuv"):Result<CamPostResult, String> {
    final dialect = format.trim().toLowerCase();
    if (dialect != "xyuv" && dialect != "gcode") {
      return Err('Format "$format" is not supported for wirecut-job (expected auto, xyuv, or gcode)');
    }
    if (job.cuts.length == 0) return Err("Wire-cut job has no cut paths to post-process");

    final lines:Array<String> = [];
    var cycleSec = 2.0; // thermal stabilization dwell
    var distanceMm = 0.0;
    var curX = 0.0;
    var curY = 0.0;
    var curU = 0.0;
    var curV = 0.0;

    lines.push('; Materia CAM Post-Processor - 4-Axis Hot-Wire (${dialect.toUpperCase()})');
    lines.push('; Job: ${job.label}');
    lines.push('; Stock: ${job.stock.material} ${f3(job.stock.x)} x ${f3(job.stock.y)} x ${f3(job.stock.span)} mm');
    lines.push('; Wire: ${job.wire.label} D=${f3(job.wire.diameter)}mm temp=${f1(job.wire.temperature)}C kerf=${f3(job.wire.kerf)}mm F=${f1(job.wire.feedrate)}');
    lines.push("G21 G90 G94");
    lines.push('M3 S${f0(job.wire.temperature)}');
    lines.push("G4 P2.0");

    for (cut in job.cuts) {
      lines.push('; Cut: ${cut.label} (${cut.waypoints.length} waypoints)');
      for (idx in 0...cut.waypoints.length) {
        final wp = cut.waypoints[idx];
        final lx = wp.left[0];
        final ly = wp.left[1];
        final ru = wp.right[0];
        final rv = wp.right[1];
        final leftDist = dist2(curX, curY, lx, ly);
        final rightDist = dist2(curU, curV, ru, rv);
        final syncDist = Math.max(leftDist, rightDist);
        distanceMm += syncDist;
        if (idx == 0) {
          lines.push('G0 X${f3(lx)} Y${f3(ly)} U${f3(ru)} V${f3(rv)}');
          cycleSec += (syncDist / RAPID_MM_PER_MIN) * 60.0;
        } else {
          lines.push('G1 X${f3(lx)} Y${f3(ly)} U${f3(ru)} V${f3(rv)} F${f1(job.wire.feedrate)}');
          cycleSec += (syncDist / Math.max(1.0, job.wire.feedrate)) * 60.0;
        }
        curX = lx;
        curY = ly;
        curU = ru;
        curV = rv;
      }
    }

    final homeDist = Math.max(dist2(curX, curY, 0.0, 0.0), dist2(curU, curV, 0.0, 0.0));
    distanceMm += homeDist;
    cycleSec += (homeDist / RAPID_MM_PER_MIN) * 60.0;
    lines.push("M5");
    lines.push("G0 X0.000 Y0.000 U0.000 V0.000");
    lines.push("M30");

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(WireCutJobExtension.DOCUMENT_KIND, dialect, extensionForFormat(dialect),
      lines.length, cycleSec.roundTo(2), text, distanceMm.roundTo(2), job.cuts.length));
  }

  /** 4. Robotic Workcell Mission post-processor (`urscript`). */
  public static function postMission(job:MissionJobAttachment,
      format:String = "urscript"):Result<CamPostResult, String> {
    final dialect = format.trim().toLowerCase();
    if (dialect != "urscript") {
      return Err('Format "$format" is not supported for robot-mission (expected auto or urscript)');
    }
    if (job.steps.length == 0) return Err("Robot mission has no steps to post-process");

    final fnName = sanitizeIdentifier(job.label);
    final lines:Array<String> = [];
    var cycleSec = 0.0;
    var distanceMm = 0.0;
    var curX = 0.0;
    var curY = 0.0;
    var curZ = 200.0;

    lines.push("# Materia CAM Post-Processor - URScript");
    lines.push('# Mission: ${job.label}');
    lines.push('# Tool: ${job.tool.label} (mode=${job.tool.mode}, speed=${f1(job.tool.defaultSpeedMmS)}mm/s)');
    lines.push('def $fnName():');
    lines.push("  set_tcp(p[0.0000, 0.0000, 0.1500, 0.0000, 0.0000, 0.0000])");
    final payloadKg = job.tool.payloadKg;
    if (payloadKg != null) {
      lines.push('  set_payload(${f3(payloadKg)})');
    }
    emitUrToolSetup(lines, job);

    final repeats = job.cycle.repeatCount > 0 ? job.cycle.repeatCount : 1;
    for (rep in 0...repeats) {
      if (repeats > 1) {
        lines.push('  # Cycle pass ${rep + 1} of $repeats');
      }
      for (step in job.steps) {
        final stepResult = emitUrMissionStep(lines, job, step, curX, curY, curZ);
        curX = stepResult.nextX;
        curY = stepResult.nextY;
        curZ = stepResult.nextZ;
        cycleSec += stepResult.elapsedSec;
        distanceMm += stepResult.distanceMm;
      }
    }

    final lastStep = job.steps[job.steps.length - 1];
    if (lastStep.kind != "home") {
      lines.push("  # Auto return to safe home");
      lines.push("  set_digital_out(0, False)");
      lines.push("  movej(p[0.0000, 0.0000, 0.2000, 3.1416, 0.0000, 0.0000], a=1.40, v=0.250)");
      final homeDist = dist3(curX, curY, curZ, 0.0, 0.0, 200.0);
      distanceMm += homeDist;
      cycleSec += homeDist / 250.0;
    }

    lines.push("end");
    lines.push('$fnName()');

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(MissionJobExtension.DOCUMENT_KIND, dialect, extensionForFormat(dialect),
      lines.length, cycleSec.roundTo(2), text, distanceMm.roundTo(2), job.steps.length * repeats));
  }

  static function emitUrToolSetup(lines:Array<String>, job:MissionJobAttachment):Void {
    final t = job.tool;
    switch t.mode {
      case "welder":
        final curr = t.weldCurrentA != null ? '${f1(t.weldCurrentA)}A' : "auto";
        final volt = t.weldVoltageV != null ? '${f1(t.weldVoltageV)}V' : "auto";
        final wire = t.wireFeedMMin != null ? '${f2(t.wireFeedMMin)}m/min' : "auto";
        lines.push('  # Tool mode: welder (current=$curr, voltage=$volt, wire_feed=$wire)');
        lines.push("  set_digital_out(0, False)");
      case "nutrunner":
        final trq = t.maxTorqueNm != null ? '${f2(t.maxTorqueNm)}Nm' : "auto";
        lines.push('  # Tool mode: nutrunner (max_torque=$trq)');
        lines.push("  set_digital_out(0, False)");
      case "gripper":
        final vac = t.vacuumKpa != null ? '${f1(t.vacuumKpa)}kPa' : "auto";
        lines.push('  # Tool mode: gripper (vacuum=$vac)');
        lines.push("  set_digital_out(0, False)");
      case "tending":
        lines.push("  # Tool mode: tending (machine chuck/gripper interface)");
        lines.push("  set_digital_out(0, False)");
        lines.push("  set_digital_out(1, False)");
      case "mobile":
        lines.push("  # Tool mode: mobile (AMR navigation waypoint sequence)");
        lines.push("  set_digital_out(0, False)");
      default:
        lines.push('  # Tool mode: ${t.mode}');
        lines.push("  set_digital_out(0, False)");
    }
  }

  static function emitUrMissionStep(lines:Array<String>, job:MissionJobAttachment, step:MissionJobStep,
      curX:Float, curY:Float, curZ:Float):{
        nextX:Float,
        nextY:Float,
        nextZ:Float,
        elapsedSec:Float,
        distanceMm:Float
      } {
    lines.push('  # Step ${step.id}: ${step.label} [${step.kind}]');
    if (step.jointTargets.length > 0) {
      final parts = [for (jt in step.jointTargets) '${jt.axis}=${f2(jt.value)}'];
      lines.push('  # Joint targets: ${parts.join(", ")}');
    }

    var nextX = curX;
    var nextY = curY;
    var nextZ = curZ;
    var elapsedSec = 0.0;
    var distanceMm = 0.0;

    final speedMs = Math.min(2.0, Math.max(0.005, step.speedMmS / 1000.0));
    final dwell = step.durationS ?? job.cycle.dwellDefaultS;

    final pose = step.pose;
    var poseExpr:Null<String> = null;
    if (pose != null) {
      nextX = pose[0];
      nextY = pose[1];
      nextZ = pose[2];
      final distMm = dist3(curX, curY, curZ, nextX, nextY, nextZ);
      distanceMm += distMm;
      elapsedSec += distMm / Math.max(1.0, step.speedMmS);
      poseExpr = 'p[${f4(nextX / 1000.0)}, ${f4(nextY / 1000.0)}, ${f4(nextZ / 1000.0)}, 3.1416, 0.0000, 0.0000]';
    }

    switch step.kind {
      case "home":
        lines.push("  set_digital_out(0, False)");
        if (poseExpr != null) {
          lines.push('  movej($poseExpr, a=1.40, v=${f3(speedMs)})');
        }
      case "move":
        if (poseExpr != null) {
          lines.push('  movej($poseExpr, a=1.40, v=${f3(speedMs)})');
        }
      case "weld":
        lines.push("  set_digital_out(0, True)");
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
        if (dwell > 0.0) {
          lines.push('  sleep(${f3(dwell)})');
          elapsedSec += dwell;
        }
        lines.push("  set_digital_out(0, False)");
      case "fasten":
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
        if (step.torqueNm != null) {
          lines.push('  # Target torque: ${f2(step.torqueNm)} Nm');
        }
        lines.push("  set_digital_out(0, True)");
        if (dwell > 0.0) {
          lines.push('  sleep(${f3(dwell)})');
          elapsedSec += dwell;
        }
        lines.push("  set_digital_out(0, False)");
      case "pick":
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
        lines.push("  set_digital_out(0, True)");
        if (dwell > 0.0) {
          lines.push('  sleep(${f3(dwell)})');
          elapsedSec += dwell;
        }
      case "place":
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
        lines.push("  set_digital_out(0, False)");
        if (dwell > 0.0) {
          lines.push('  sleep(${f3(dwell)})');
          elapsedSec += dwell;
        }
      case "tend":
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
        lines.push("  set_digital_out(1, True)");
        if (dwell > 0.0) {
          lines.push('  sleep(${f3(dwell)})');
          elapsedSec += dwell;
        }
        lines.push("  set_digital_out(1, False)");
      case "navigate":
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=0.80, v=${f3(speedMs)})');
        }
        if (step.durationS != null && step.durationS > 0.0) {
          lines.push('  sleep(${f3(step.durationS)})');
          elapsedSec += step.durationS;
        }
      case "dwell":
        if (poseExpr != null && dist3(curX, curY, curZ, nextX, nextY, nextZ) > 1e-3) {
          lines.push('  movel($poseExpr, a=1.00, v=${f3(speedMs)})');
        }
        lines.push('  sleep(${f3(dwell)})');
        elapsedSec += dwell;
      default:
        if (poseExpr != null) {
          lines.push('  movel($poseExpr, a=1.20, v=${f3(speedMs)})');
        }
    }

    return {nextX: nextX, nextY: nextY, nextZ: nextZ, elapsedSec: elapsedSec, distanceMm: distanceMm};
  }

  /** 5. Press-Brake Sheet Bending post-processor (`bend-csv`). */
  public static function postPressBrake(job:PressBrakeJobAttachment,
      format:String = "bend-csv"):Result<CamPostResult, String> {
    final dialect = format.trim().toLowerCase();
    if (dialect != "bend-csv") {
      return Err('Format "$format" is not supported for press-brake-job (expected auto or bend-csv)');
    }
    if (job.bends.length == 0) return Err("Press-brake job has no bend stations to post-process");

    final lines:Array<String> = [];
    lines.push("# Materia CAM Post-Processor - Press-Brake Bend Setup Table (bend-csv)");
    lines.push('# Job: ${job.label}');
    lines.push('# Sheet: ${job.sheet.label} | material=${job.sheet.material} | thickness=${f2(job.sheet.thicknessMm)}mm | width=${f1(job.sheet.widthMm)}mm | length=${f1(job.sheet.lengthMm)}mm | UTS=${f1(job.sheet.tensileMpa)}MPa');
    lines.push('# Envelope: max_tonnage=${f2(job.maxTonnageT)}t | max_stroke=${f2(job.maxStrokeMm)}mm | max_bend_length=${f1(job.maxBendLengthMm)}mm');
    lines.push("station,label,angle_deg,bend_length_mm,v_die_mm,backgauge_x_mm,backgauge_r_mm,ram_stroke_mm,tonnage_t,material,thickness_mm");

    var cycleSec = 0.0;
    var distanceMm = 0.0;
    var prevX = 0.0;
    var prevR = 0.0;
    for (idx in 0...job.bends.length) {
      final b = job.bends[idx];
      final station = idx + 1;
      lines.push([
        '$station',
        csvEscape(b.label),
        f2(b.angleDeg),
        f2(b.bendLengthMm),
        f2(b.vDieOpeningMm),
        f2(b.backgaugeXMm),
        f2(b.backgaugeRMm),
        f2(b.ramStrokeMm),
        f3(b.requiredTonnageT),
        csvEscape(job.sheet.material),
        f2(job.sheet.thicknessMm)
      ].join(","));
      final indexDist = Math.max(Math.abs(b.backgaugeXMm - prevX), Math.abs(b.backgaugeRMm - prevR));
      prevX = b.backgaugeXMm;
      prevR = b.backgaugeRMm;
      distanceMm += indexDist + b.ramStrokeMm * 2.0;
      final strokeTime = (b.ramStrokeMm / Math.max(1.0, b.bendSpeedMmS)) * 2.0;
      cycleSec += strokeTime + b.dwellS + 2.0; // stroke + return + dwell + backgauge/handling
    }

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(PressBrakeJobExtension.DOCUMENT_KIND, dialect, extensionForFormat(dialect),
      lines.length, cycleSec.roundTo(2), text, distanceMm.roundTo(2), job.bends.length));
  }

  static function dist2(x0:Float, y0:Float, x1:Float, y1:Float):Float {
    final dx = x1 - x0;
    final dy = y1 - y0;
    return Math.sqrt(dx * dx + dy * dy);
  }

  static function dist3(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):Float {
    final dx = x1 - x0;
    final dy = y1 - y0;
    final dz = z1 - z0;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  static function sanitizeComment(text:String):String {
    return text.replace("(", "[").replace(")", "]").replace("\r", " ").replace("\n", " ").trim();
  }

  static function sanitizeIdentifier(label:String):String {
    final buf = StringBuilder();
    var lastUnderscore = true;
    var firstCode = 0;
    for (cp in label.trim().codePoints()) {
      final isUpper = cp >= 65 && cp <= 90;
      final isLower = cp >= 97 && cp <= 122;
      final isDigit = cp >= 48 && cp <= 57;
      if (isUpper) {
        final low = cp + 32;
        if (firstCode == 0) firstCode = low;
        buf.appendChar(low);
        lastUnderscore = false;
      } else if (isLower || isDigit) {
        if (firstCode == 0) firstCode = cp;
        buf.appendChar(cp);
        lastUnderscore = false;
      } else if (!lastUnderscore) {
        buf.appendChar(95);
        lastUnderscore = true;
      }
    }
    var out = buf.toString();
    while (out.endsWith("_")) out = out.removeSuffix("_");
    if (out == "") return "materia_mission";
    if (firstCode >= 48 && firstCode <= 57) return "mission_" + out;
    return out;
  }

  static function csvEscape(value:String):String {
    final clean = value.replace("\r", " ").replace("\n", " ");
    if (clean.contains(",") || clean.contains('"')) {
      return '"' + clean.replace('"', '""') + '"';
    }
    return clean;
  }

  static function f0(v:Float):String return '${Math.floor(v + 0.5)}';

  static function f1(v:Float):String return fixed(v, 1);

  static function f2(v:Float):String return fixed(v, 2);

  static function f3(v:Float):String return fixed(v, 3);

  static function f4(v:Float):String return fixed(v, 4);

  static function fixed(v:Float, decimals:Int):String {
    final neg = v < -1e-12;
    final absVal = Math.abs(v);
    var scale = 1.0;
    for (_ in 0...decimals) scale *= 10.0;
    final scaled = Math.floor(absVal * scale + 0.5);
    final intScale = Math.floor(scale + 0.5);
    final whole = Math.floor(scaled / intScale);
    final frac = Math.floor(scaled - whole * intScale);
    var fracStr = '$frac';
    while (fracStr.byteLength() < decimals) fracStr = "0" + fracStr;
    return (neg ? "-" : "") + '$whole.$fracStr';
  }
}
