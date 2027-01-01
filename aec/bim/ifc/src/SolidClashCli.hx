package materia.bim.ifc;

import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.framing.MemberPose.Vec3;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingAuthoring;
import materia.framing.geometry.SolidClashReview;
import materia.framing.geometry.SolidClashReview.ServiceVolume;
import materia.framing.geometry.SolidClashReview.SolidClashOptions;
import materia.framing.geometry.SolidClashReview.SolidClashReport;
import materia.mep.MepAuthoring;
import std.document.DocumentVariant;
import std.text.StringBuilder;

/** Exact CadKit/OCCT solid clash review CLI for any authored `.hxon` building or variant. */
class SolidClashCli {
  /** Extract all coordinated service runs as cylindrical pipe volumes plus all service boxes. */
  public static function serviceVolumes(plan:Plan):Result<Array<ServiceVolume>, String> {
    final segments = try ServiceLayout.resolve(plan);
    final volumes:Array<ServiceVolume> = [
      for (s in segments) ServiceVolume.pipe(s.id, Vec3(s.a.x, s.a.y, s.a.z), Vec3(s.b.x, s.b.y, s.b.z),
        s.diameter * 1.0, {segment: s.index, system: s.system, label: s.label, level: s.a.level})
    ];
    for (box in SolidClashReview.serviceBoxVolumes(plan.building)) volumes.push(box);
    return Ok(volumes);
  }

  /** Run exact OCCT solid clash review on an already-loaded `Plan`. */
  public static function checkPlan(plan:Plan, ?options:SolidClashOptions):Result<SolidClashReport, String> {
    final volumes = try serviceVolumes(plan);
    final frame = ResolvedFraming(plan.building);
    return SolidClashReview.checkFrame(frame, volumes, options);
  }

  /** Open any `.hxon` building or variant via `DocumentVariant.open` + `Plan.load` and run exact OCCT clash review. */
  public static function checkPath(path:String, ?options:SolidClashOptions):Result<SolidClashReport, String> {
    final source = try DocumentVariant.open(path);
    final plan = switch Plan.load(source, FramingAuthoring.extension(), MepAuthoring.extensions()) {
      case Ok(loaded): loaded;
      case Err(error): return Err('$path: $error');
    };
    return checkPlan(plan, options);
  }

  /** Render human-readable summary plus clash details, or full CSV (`clashes` + `cleared_by_machining`). */
  public static function format(report:SolidClashReport, csv:Bool = false):String {
    if (csv) return report.csv();
    final out = StringBuilder();
    out.append(report.summary());
    for (clash in report.clashes) {
      out.append("\n  CLASH ");
      out.append(clash.detail());
    }
    return out.toString();
  }

  /** Parse and run `--solid-clashes <house.hxon> [--csv]` arguments (after the flag). Returns process exit code. */
  public static function run(args:Array<String>):Int {
    var csv = false;
    var path:Null<String> = null;
    for (arg in args) {
      if (arg == "--csv") {
        csv = true;
      } else if (arg.startsWith("-")) {
        println('Unknown option "$arg". Expected: --solid-clashes <house.hxon> [--csv]');
        return 2;
      } else if (path == null) {
        path = arg;
      } else {
        println("Unexpected extra argument. Expected: --solid-clashes <house.hxon> [--csv]");
        return 2;
      }
    }
    if (path == null || !path.endsWith(".hxon")) {
      println("Expected: --solid-clashes <house.hxon> [--csv]");
      return 2;
    }
    return switch checkPath(path) {
      case Ok(report):
        final text = format(report, csv);
        if (csv) print(text) else println(text);
        report.clashes.length > 0 ? 1 : 0;
      case Err(error):
        println('Solid clash review failed: $error');
        1;
    };
  }
}
