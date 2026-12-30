package materia.jobs;

import materia.jobs.CamPostProcessor;
import materia.jobs.CamPostProcessor.CamPostResult;
import materia.jobs.CamPostSupport.f1;
import materia.jobs.CamPostSupport.f2;
import materia.jobs.CamPostSupport.f3;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;

/** Press-brake sheet bending post-processor (`bend-csv`). */
class PressBrakePostProcessor {
  public static function post(job:PressBrakeJobAttachment,
      format:String):Result<CamPostResult, String> {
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
    return Ok(CamPostResult(PressBrakeJobExtension.DOCUMENT_KIND, dialect, CamPostProcessor.extensionForFormat(dialect),
      lines.length, cycleSec.roundTo(2), text, distanceMm.roundTo(2), job.bends.length));
  }

  static function csvEscape(value:String):String {
    final clean = value.replace("\r", " ").replace("\n", " ");
    if (clean.contains(",") || clean.contains('"')) {
      return '"' + clean.replace('"', '""') + '"';
    }
    return clean;
  }
}
