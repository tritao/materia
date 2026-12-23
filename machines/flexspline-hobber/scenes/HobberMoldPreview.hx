import hobber.*;
import HobberMoldSetup.HobberMoldCasting;

/** Same native planner, scene and fabrication exporter as the mill kits. */
class HobberMoldPreview {
  static function foundation(casting:HobberMoldCasting):machinekit.structural
    .MineralFoundation return switch casting {
      case HobberMoldCasting.Plinth:
        new hobber.MineralCastBed(HobberSkeleton.reference());
      case HobberMoldCasting.Column:
        new hobber.MineralCastColumn(HobberSkeleton.reference());
      default:
        throw "Unknown hobber mold casting: " + casting;
    };

  public static function plinthScene():std.bytes.Bytes return linkedScene(HobberMoldCasting.Plinth);
  public static function columnScene():std.bytes.Bytes return linkedScene(HobberMoldCasting.Column);
  static function linkedScene(casting:HobberMoldCasting):std.bytes.Bytes {
    var data = materia.project.SceneArtifact.decode(scene(casting));
    var project = data.project;
    if (project == null) throw "Missing scene project metadata";
    project.navigation = [{
      occurrence: machinekit.tooling.CastingMoldView.REFERENCE_ID,
      label: "Back to Machine",
      variant: "machine",
      target: casting == HobberMoldCasting.Plinth ? "machine/bed/casting" : "machine/column/casting"
    }];
    return materia.project.SceneArtifact.encode(data);
  }

  public static function scene(casting:HobberMoldCasting = HobberMoldCasting.Plinth):std.bytes.Bytes {
    var foundation = foundation(casting);
    var document = HobberMoldSetup.document(foundation, casting);
    var plan = machinekit.tooling.CastingMoldCad.plan(document, HobberMoldSetup.options(document.input));
    return machinekit.tooling.CastingMoldExport.artifact(plan);
  }

  public static function main():Void {
    var casting:HobberMoldCasting = std.process.Environment.arguments().indexOf("--column")
      >= 0 ? HobberMoldCasting.Column : HobberMoldCasting.Plinth;
    var foundation = foundation(casting);
    var document = HobberMoldSetup.document(foundation, casting), cwd = std.fs.Files.workingDirectory().toString();
    var root = std.fs.Files.metadata(cwd + "/manufacturing/machinekit").isOk()
      ? cwd + "/machines/flexspline-hobber" : cwd;
    CastingShopExport.write(document,
      HobberMoldSetup.options(document.input),
      foundation,
      casting.rawValue,
      "hobber-" + casting.rawValue + "-process-review",
      root,
      HobberMoldReview.run,
      p -> HobberMoldReview.liftingReview(p.document, p.handling));
  }
}
