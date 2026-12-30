package materia.jobs;

import materia.jobs.CamPostProcessor;
import materia.jobs.CamPostProcessor.CamPostResult;
import materia.jobs.CamPostSupport.RAPID_MM_PER_MIN;
import materia.jobs.CamPostSupport.dist2;
import materia.jobs.CamPostSupport.f0;
import materia.jobs.CamPostSupport.f1;
import materia.jobs.CamPostSupport.f3;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;

/** 4-axis hot-wire foam cutting post-processor (`xyuv`, `gcode`). */
class WireCutPostProcessor {
  public static function post(job:WireCutJobAttachment,
      format:String):Result<CamPostResult, String> {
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
    return Ok(CamPostResult(WireCutJobExtension.DOCUMENT_KIND, dialect, CamPostProcessor.extensionForFormat(dialect),
      lines.length, cycleSec.roundTo(2), text, distanceMm.roundTo(2), job.cuts.length));
  }
}
