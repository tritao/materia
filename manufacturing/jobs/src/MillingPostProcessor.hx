package materia.jobs;

import materia.jobs.CamPostProcessor;
import materia.jobs.CamPostProcessor.CamPostResult;
import materia.jobs.CamPostSupport.RAPID_MM_PER_MIN;
import materia.jobs.CamPostSupport.dist3;
import materia.jobs.CamPostSupport.f0;
import materia.jobs.CamPostSupport.f1;
import materia.jobs.CamPostSupport.f3;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MachiningJobExtension.MachiningJobExplicitOperation;
import materia.jobs.MachiningJobExtension.MachiningJobExplicitTool;

private class MillingEmitState {
  public final lines:Array<String> = [];
  public var cycleSec:Float = 0.0;
  public var distanceMm:Float = 0.0;
  public var curX:Float = 0.0;
  public var curY:Float = 0.0;
  public var curZ:Float;

  public function new(public final safeZ:Float) curZ = safeZ;
}

/** CNC milling G-code fallback post-processor (`grbl`, `linuxcnc`, `gcode`). */
class MillingPostProcessor {
  static inline final DEFAULT_SAFE_Z_MM = 15.0;
  static inline final RETRACT_CLEARANCE_MM = 2.0;

  public static function post(job:MachiningJobAttachment,
      format:String):Result<CamPostResult, String> {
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

    final state = MillingEmitState(DEFAULT_SAFE_Z_MM);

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
    return Ok(CamPostResult(MachiningJobExtension.DOCUMENT_KIND, dialect, CamPostProcessor.extensionForFormat(dialect),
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

  static function sanitizeComment(text:String):String {
    return text.replace("(", "[").replace(")", "]").replace("\r", " ").replace("\n", " ").trim();
  }
}
