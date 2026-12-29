import materia.machine.testing.MobileWeldStationsFixture;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.project.SceneArtifact;

class MobileWeldStationChecks {
  public static function main():Void {
    final cell = MobileWelderCellFixture();
    final scene = MobileWelderPreviewFixture.design(cell);
    final steps = MobileWeldStationsFixture(cell, scene).mission();
    final names = Map<String, Bool>();
    var stations = 0;
    for (step in steps) {
      if (step.kind == "goTo") stations++;
      if (step.kind == "weld") {
        final weld = step.weld ?? throw Exception("Missing weld");
        for (segment in weld.path) {
          if (names.exists(segment.seam)) throw 'Mobile mission duplicates seam ${segment.seam}';
          names.set(segment.seam, true);
        }
      }
    }
    final expected = cell.weldment().findIn(cell, cell.solvedPoses()).require();
    for (seam in expected) {
      if (!names.exists(seam.name())) throw 'Mobile mission omits ${seam.name()}';
    }
    if (stations == 0 || steps[0].kind != "goTo") throw "Mobile weld mission never parks";
    final sceneWithMissions:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [{steps: steps}],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    final decoded = SceneArtifact.decode(SceneArtifact.encode(sceneWithMissions));
    final missions = decoded.missions;
    if (missions == null) throw "Mobile mission missing after round trip";
    final mission:materia.project.SceneArtifact.SceneArtifactMission = missions[0];
    if (mission.steps.length != steps.length) throw "Mobile mission failed current-schema round trip";
    println('Mobile station CAD checks pass: $stations stations, ${expected.length} seams, ${steps.length} steps');
  }
}
