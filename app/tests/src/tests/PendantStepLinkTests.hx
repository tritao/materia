package tests;

import app.scene.EditorSceneTree;
import materia.cad.ui.CadRenderContributor;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;

/** Every recorded pendant step is a row in the real tree, and selecting it lights exactly the faces it created. */
@:access(app.scene.EditorScene) class PendantStepLinkTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    final bytes = SceneArtifact.encode(materia.machine.hmi.pendant.PendantScene.build());
    final session = app.project.ProjectDocumentSession(false);
    session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(bytes),
      "/tmp/pendant-steps.mtrg");
    final scene = session.scene;
    final tree = EditorSceneTree(scene, session.projectAssemblyDefinition);
    final map = scene.sourceMap;
    if (map == null) throw "The pendant scene has no source map";
    final before = materia.project.CanonicalJson.write(scene.records());
    final history = scene.document.history.undoCount;
    {
      defer session.dispose();
      final perPart = Map<String, Int>();
      for (feature in map.features) {
        perPart.set(feature.occurrence,
          (perPart.exists(feature.occurrence) ? perPart.get(feature.occurrence) : 0) + 1);
      }
      for (occurrence => value in perPart) {
        var rows = 0;
        final key = "project:" + occurrence;
        for (index in 0...tree.childCount(key)) {
          if (tree.childKeyAt(key, index).startsWith("source:"))
            rows++;
        }
        check(rows == value,
          occurrence + ": " + rows + " step rows for " + value + " steps");
      }
      var lit = 0;
      for (feature in map.features) {
        tree.selectKey("source:" + feature.id);
        check(tree.selectionKey() == "source:" + feature.id, "Selecting " + feature.label + " keeps the step selected");
        scene.prepareFrame();
        final active = CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length;
        check(active == feature.faces.length,
          feature.label + ": " + active + " faces lit for " + feature.faces.length + " declared");
        final shown = Map<Int, Bool>();
        for (entry in CadRenderContributor.of(scene.renderContributors).sourceFaces.entries) {
          if (entry.face >= 0) shown.set(entry.face, true);
        }
        for (face in feature.faces) check(shown.exists(face), feature.label + ": face " + face + " is not highlighted");
        lit += active;
      }
      check(lit > 0, "Steps light faces");
      check(materia.project.CanonicalJson.write(scene.records()) == before
        && scene.document.history.undoCount == history,
        "Selecting steps leaves engineering and history unchanged");
      println("Pendant steps: " + map.features.length + " steps, " + lit + " faces lit");
    }
    println("Pendant step links: " + checks + " checks passed");
  }
}
