import HobberMoldSetup.HobberMoldCasting;
import hobber.HobberSkeleton;

/** Same native planner, scene and fabrication exporter as the mill kits. */
class HobberMoldPreview {
  static function foundation(casting:HobberMoldCasting):materia.machine
    .structural.MineralFoundation return switch casting {
      case HobberMoldCasting.Plinth:
        hobber.MineralCastBed(HobberSkeleton.reference());
      case HobberMoldCasting.Column:
        hobber.MineralCastColumn(HobberSkeleton.reference());
      default:
        throw "Unknown hobber mold casting: " + casting;
    };

  public static function plinthScene():std.bytes.Bytes return linkedScene(HobberMoldCasting.Plinth);
  public static function columnScene():std.bytes.Bytes return linkedScene(HobberMoldCasting.Column);
  static function linkedScene(casting:HobberMoldCasting):std.bytes.Bytes {
    final data = materia.project.SceneArtifact.decode(scene(casting));
    final project = data.project;
    if (project == null) throw "Missing scene project metadata";
    final updatedProject:materia.project.SceneArtifact.SceneArtifactProject = {
      sources: project.sources,
      histories: project.histories,
      navigation: [{
        occurrence: materia.machine.tooling.CastingMoldView.REFERENCE_ID,
        label: "Back to Machine",
        variant: "machine",
        target: casting == HobberMoldCasting.Plinth ? "machine/bed/casting" : "machine/column/casting"
      }],
      variant: project.variant,
      dynamicParts: project.dynamicParts,
      motions: project.motions
    };
    return materia.project.SceneArtifact.encode({
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: data.recipeDiagnostics,
      machining: data.machining,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: updatedProject,
      printing: data.printing,
      wireCutting: data.wireCutting
    });
  }

  public static function scene(casting:HobberMoldCasting = HobberMoldCasting.Plinth):std.bytes.Bytes {
    final foundation = foundation(casting);
    final document = HobberMoldSetup.document(foundation, casting);
    final plan = materia.machine.tooling.CastingMoldCad.plan(document, HobberMoldSetup.options(document.input));
    return materia.machine.tooling.CastingMoldExport.artifact(plan);
  }

  public static function main():Void {
    final casting:HobberMoldCasting = std.process.Environment.arguments().contains("--column")
      ? HobberMoldCasting.Column : HobberMoldCasting.Plinth;
    final foundation = foundation(casting);
    final document = HobberMoldSetup.document(foundation, casting);
    final cwd = std.fs.Files.workingDirectory().toString();
    final root = std.fs.Files.metadata(cwd + "/manufacturing/machine").isOk()
      ? cwd + "/machines/flexspline-hobber" : cwd;
    CastingShopExport.writePackage({
      document: document,
      options: HobberMoldSetup.options(document.input),
      foundation: foundation,
      stem: casting.rawValue,
      processId: "hobber-" + casting.rawValue + "-process-review",
      root: root,
      extraChecks: HobberMoldReview.run,
      sourceReview: p -> HobberMoldReview.liftingReview(p.document, p.handling)
    });
  }
}
