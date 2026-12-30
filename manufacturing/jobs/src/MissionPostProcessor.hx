package materia.jobs;

import materia.jobs.CamPostProcessor;
import materia.jobs.CamPostProcessor.CamPostResult;
import materia.jobs.CamPostSupport.dist3;
import materia.jobs.CamPostSupport.f1;
import materia.jobs.CamPostSupport.f2;
import materia.jobs.CamPostSupport.f3;
import materia.jobs.CamPostSupport.f4;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobStep;
import std.text.StringBuilder;

/** Robotic workcell mission post-processor (`urscript`). */
class MissionPostProcessor {
  public static function post(job:MissionJobAttachment,
      format:String):Result<CamPostResult, String> {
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
    return Ok(CamPostResult(MissionJobExtension.DOCUMENT_KIND, dialect, CamPostProcessor.extensionForFormat(dialect),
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
}
