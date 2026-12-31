package tests;

import NativeKitScene;
import materia.cad.ui.CadRenderContributor;
import materia.cad.ui.SceneCadAdapter;

import app.scene.EditorSceneTree;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.SceneSourceMap;
import materia.scene.GeometryData;

/** A generated pendant part rolls back through its recorded steps, in the frame of its static geometry. */
@:access(app.scene.EditorScene) class PendantRollbackTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  /** The row of step `id` as `map` has it now: rolling back and forward replaces the rows. */
  static function step(map:SceneSourceMap, id:String):SceneSourceFeature
    return map.features.find(feature -> feature.id == id) ?? throw 'No step $id';
  /** Lowest and highest z of a geometry's positions (float32 triples). */
  static function zRange(geometry:GeometryData):{low:Float, high:Float} {
    final stream = geometry.stream(NksceneVertexSemantic.Position);
    if (stream == null) throw "Geometry has no positions";
    var stride = stream.stride == 0 ? 12 : stream.stride, low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
    for (index in 0...stream.count) {
      final z = stream.bytes.getFloat(index * stride + 8);
      low = Math.min(low, z);
      high = Math.max(high, z);
    }
    return {low: low, high: high};
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    final bytes = SceneArtifact.encode(materia.machine.hmi.pendant.PendantScene.build());
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(bytes);
    final centre = generated.localCentersByDefinition.get("case/plate");
    if (centre == null) throw "The plate has no local centre";
    final session = app.project.ProjectDocumentSession(false);
    session.openGeneratedProject(generated, "/tmp/pendant-rollback.mtrg");
    final scene = session.scene;
    final tree = EditorSceneTree(scene, session.projectAssemblyDefinition);
    final map = scene.sourceMap;
    if (map == null) throw "The pendant scene has no source map";
    {
      defer session.dispose();
      final plate = "project:case/plate";
      check(SceneCadAdapter.of(scene).histories.has(plate)
        && SceneCadAdapter.of(scene).histories.has("project:case/shell"),
        "Parts carry their recorded histories");
      var base:Null<SceneSourceFeature> = null;
      var later:Null<SceneSourceFeature> = null;
      for (feature in map.features) {
        if (feature.occurrence != "case/plate") continue;
        if (base == null && feature.label.endsWith("Face plate")) base = feature;
        if (later == null && feature.label.startsWith("Bosses · ")) later = feature;
      }
      if (base == null || later == null) throw "The plate has a base step and a later step";
      final baseId = base.id;
      final laterId = later.id;
      final laterLabel = later.label;
      final laterFaces = later.faces.length;
      final baseFaces = base.faces.length;
      check(laterFaces > 0 && !SceneCadAdapter.of(scene).isHistoryRolledBack(plate),
        "The whole plate is shown at first");
      check(SceneCadAdapter.of(scene).canRollBackToStep(baseId), "The base step can be rolled back to");
      final full = SceneCadAdapter.of(scene).histories.session(plate).geometry();
      final fullVertices = full.vertexCount();
      final fullZ = zRange(full);

      check(SceneCadAdapter.of(scene).rollBackToStep(baseId), "Rolling back to a step succeeds");
      check(SceneCadAdapter.of(scene).isHistoryRolledBack(plate), "The part reports being rolled back");
      final rolled = SceneCadAdapter.of(scene).histories.session(plate).geometry();
      check(rolled.vertexCount() < fullVertices, "The shown geometry is the smaller, earlier shape");
      final scale = generated.metresPerUnit;
      final rolledZ = zRange(rolled);
      check(Math.abs(rolledZ.low - (0.0 - centre[2]) * scale) < 1e-6 && Math.abs(rolledZ.high - (3.0 - centre[2])
        * scale) < 1e-6, "The earlier shape sits in the static geometry's frame: " + rolledZ.low + ".." + rolledZ.high);
      check(fullZ.low < rolledZ.low - 1e-6, "The full plate reaches below the base, where the bosses are");
      final rolledLater = step(map, laterId);
      final rolledBase = step(map, baseId);
      check(rolledLater.label.startsWith("Rolled back · ") && rolledLater.faces.length == 0,
        "Later steps are marked and own no faces");
      final shown = SceneCadAdapter.of(scene).histories.session(plate).copyPublishedShape();
      final shownFaces = shown.subshapeCount(CadKit.ShapeKind.Face);
      shown.close();
      check(rolledBase.faces.length == shownFaces,
        "The base step owns all " + shownFaces + " faces of the shown shape, not " + rolledBase.faces.length);
      tree.selectKey("source:" + baseId);
      scene.prepareFrame();
      check(CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length == shownFaces,
        "Selecting the base step lights the shown shape's faces");
      check(!SceneCadAdapter.of(scene).canRollBackToStep(baseId)
        && SceneCadAdapter.of(scene).isHistoryRolledBack(plate),
        "Rolling to the shown step again is not offered");

      check(SceneCadAdapter.of(scene).rollHistoryForward(plate), "Rolling forward succeeds");
      check(!SceneCadAdapter.of(scene).isHistoryRolledBack(plate), "The marker is cleared");
      final restoredLater = step(map, laterId);
      check(restoredLater.label == laterLabel && restoredLater.faces.length == laterFaces, "Later steps are restored");
      check(step(map, baseId).faces.length == baseFaces, "The base step's faces are restored");
      final forward = zRange(SceneCadAdapter.of(scene).histories.session(plate).geometry());
      check(Math.abs(forward.low - fullZ.low) < 1e-6 && Math.abs(forward.high - fullZ.high) < 1e-6,
        "The full plate is shown again");
    }
    println("Pendant rollback: " + checks + " checks passed");
  }
}
