import machinekit.tooling.CastingMoldCad;
import machinekit.tooling.CastingMoldExport;
import materia.project.SceneArtifact;
import materia.project.SceneSourceMap.SceneSourceMaps;
import materia.tooling.casting.CastingMoldPlanner;

/** Real source/scene round trips; no kit export or full review in preview generation. */
class MoldSceneTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--compact")) {
      var capacity = new machinekit.milling.MillCapacityLayout();
      var frame = BenchMillFrame.create(capacity.frame, capacity.zLayout());
      CastingMoldPlanner.setGeometry(new machinekit.tooling.NativeCastingMoldKernel());
      var plan = CastingMoldPlanner.plan(MillMoldSetup.document(frame), MillMoldSetup.options(frame));
      check(plan.document.input.id == "bench-mill-base", "Compact VMC uses the same source adapter");
      check(plan.panels.members.length > 0, "Compact VMC plans with the shared setup");
      check(plan.document.input.envelope[0].height == frame.layout.railPlane, "Compact VMC keeps its source height");
    } else {
      var frame = MillProject.smallFrame();
      for (casting in [MillMoldSetup.MillMoldCasting.Base, MillMoldSetup.MillMoldCasting.Column]) {
        var document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, casting);
        var plan = CastingMoldCad.plan(document, MillMoldSetup.options(frame, casting));
        var data = SceneArtifact.decode(CastingMoldExport.artifact(plan));
        var project:materia.project.SceneArtifact.SceneArtifactProject = data.project
          ?? throw new Exception("Missing project");
        check(project != null, "Mold carries source metadata");
        var map:materia.project.SceneSourceMap = project.sources ?? throw new Exception("Missing sources");
        check(map != null, "Mold carries a source map");
        var definition:materia.assembly.AssemblyDefinition = data.assemblyDefinition
          ?? throw new Exception("Missing assembly definition");
        check(map.members.length == definition.occurrences.length, "Exactly one provenance record per occurrence");
        for (occurrence in definition.occurrences) {
          check(occurrence.includePath != null && occurrence.includePath != "",
            "Every member has exactly one role group");
          var member = map.members.filter(member -> member.occurrence == occurrence.id);
          check(member.length == 1, "Role ownership does not duplicate physical occurrences");
          check(member[0].shared || member[0].sources.length > 0, "Every member names sources or shared hardware");
          for (id in member[0].sources) {
            check(SceneSourceMaps.tooling(map, id).contains(occurrence.id),
              "Source to tooling round trip: " + id);
          }
        }
        for (feature in document.input.features) {
          var source = map.features.filter(source -> source.id == feature.id);
          check(source.length == 1, "Every source feature survives the scene: " + feature.id);
          check(SceneSourceMaps.tooling(map, feature.id).length > 0,
            "Every source feature resolves its forming tooling: " + feature.id);
          check(source[0].faces.length > 0, "Actual cavity faces are highlightable: " + feature.id);
        }
        for (former in plan.formers) {
          for (id in former.featureIds) {
            check(SceneSourceMaps.tooling(map,
              id).contains(former.volume.id),
              "Former names its source intent");
          }
        }
        for (unit in plan.coreUnits) {
          check(SceneSourceMaps.tooling(map, unit.featureId).length > 0,
            "Every EPS source feature has forming tooling");
        }
        var again = SceneArtifact.decode(SceneArtifact.encode(data));
        var againProject:materia.project.SceneArtifact.SceneArtifactProject = again.project
          ?? throw new Exception("Missing project");
        check(materia.project.CanonicalJson.write(againProject.sources) == materia.project.CanonicalJson.write(map),
          "Source map survives a second round trip");
      }
    }
    println("MoldSceneTests: " + assertions + " assertions passed");
  }
}
