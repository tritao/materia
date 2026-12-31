package tests;

import materia.sim.ui.EditorSceneSimulationHost;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneGeometrySpec;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.workbench.EditorPluginBundle;
import app.scene.EditorScene;
import materia.cad.ui.CadRenderContributor;
import materia.human.ui.HumanWorkerRenderContributor;
import materia.machine.extrusion.ui.ExtrusionRenderContributor;
import materia.machine.stock.ui.StockSimulationRenderContributor;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.project.scene.SceneObjectData;

/** Verifies `SceneRenderContributor` registration, render sync invocation, and removal/clear/dispose cleanup. */
class SceneRenderContributorTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  public static function run():Void {
    final log:Array<String> = [];
    final scene = EditorScene();

    // Default domain contributors are registered automatically at scene construction.
    check(scene.renderContributors.find(CadRenderContributor.ID) != null, "CadRenderContributor missing");
    check(scene.renderContributors.find(HumanWorkerRenderContributor.ID) != null,
      "HumanWorkerRenderContributor missing");
    check(scene.renderContributors.find(StockSimulationRenderContributor.ID) != null,
      "StockSimulationRenderContributor missing");
    check(scene.renderContributors.find(ExtrusionRenderContributor.ID) != null,
      "ExtrusionRenderContributor missing");

    // Per-scene registration rejects empty and duplicate ids.
    final first = RecordingContributor("test.first", log);
    final second = RecordingContributor("test.second", log);
    check(refused(() -> scene.registerRenderContributor(RecordingContributor("", log))),
      "Empty contributor id should be rejected");
    scene.registerRenderContributor(first);
    check(refused(() -> scene.registerRenderContributor(RecordingContributor("test.first", log))),
      "Duplicate contributor id should be rejected");
    scene.registerRenderContributor(second);
    check(scene.renderContributors.find("test.first") == first
      && scene.renderContributors.find("test.second") == second,
      "Registered contributors should be retrievable by id");

    // Explicit syncRenderContributors invokes syncRender in registration order.
    scene.syncRenderContributors();
    check(first.syncCalls == 1 && second.syncCalls == 1 && log.join(",") == "sync:test.first,sync:test.second",
      'syncRenderContributors order mismatch: ${log.join(",")}');

    // Visibility toggle dispatches to contributors.
    EditorSceneSimulationHost.of(scene).setWorkerVisualsVisible(false);
    check(first.lastVisible == false && second.lastVisible == false,
      "setWorkerVisualsVisible did not propagate to contributors");

    // Removing one object invokes childNodesFor, onObjectRemoved, syncRender, and beforePublish.
    final remaining = [for (record in scene.records()) if (record.id != "tower") record];
    scene.reconcileRecords(remaining);
    check(first.childQueries.contains("tower") && first.removedIds.join(",") == "tower",
      'Expected removal hooks for "tower": removed=${first.removedIds.join(",")}');
    check(first.beforePublishCalls >= 1 && first.syncCalls == 2,
      'Expected beforePublish and syncRender on removal: beforePublish=${first.beforePublishCalls}, sync=${first.syncCalls}');

    // Clearing all objects invokes onSceneCleared and syncRender.
    scene.reconcileRecords([]);
    check(first.clearedCount == 1 && second.clearedCount == 1 && first.syncCalls == 3,
      'Expected onSceneCleared on empty reconciliation: cleared=${first.clearedCount}, sync=${first.syncCalls}');

    // Unregistering stops further notifications.
    check(scene.unregisterRenderContributor("test.second") && !scene.unregisterRenderContributor("test.second"),
      "unregisterRenderContributor should return true once and false thereafter");
    scene.syncRenderContributors();
    check(first.syncCalls == 4 && second.syncCalls == 3,
      "Unregistered contributor should no longer receive syncRender");

    // Re-registering second lets us check reverse-order disposal on scene.dispose().
    log.truncate(0);
    scene.registerRenderContributor(second);
    scene.dispose();
    check(first.disposedCount == 1 && second.disposedCount == 1
      && log.join(",") == "dispose:test.second,dispose:test.first"
      && scene.renderContributors.all().length == 0,
      'dispose order or cleanup failed: ${log.join(",")}');

    // Injected EditorPluginBundle runs onInitialDataLoaded and prepareGeometry without leaking into defaults.
    final customLog:Array<String> = [];
    final customContributor = RecordingContributor("test.bundle-loader", customLog);
    final customBundle = EditorPluginBundle.empty().withRenderContributor(() -> customContributor);
    final loaded = EditorScene([
      SceneObjectData {
        id = "custom",
        label = "Custom",
        type = "rectangle",
        x = 0.0,
        y = 0.0,
        z = 0.0,
        width = 0.5,
        height = 0.5,
        depth = 0.5,
        red = 0.5,
        green = 0.5,
        blue = 0.5,
        visible = true,
        collisionEnabled = true,
        dynamicBody = false,
        mass = 1.0
      }
    ], plugins: customBundle);
    defer loaded.dispose();
    check(customContributor.preparedIds.join(",") == "custom"
      && customContributor.initialLoadedCount == 1
      && customContributor.syncCalls == 1
      && customContributor.beforePublishCalls == 1,
      'Bundle contributor missed load lifecycle hooks: ${customLog.join(",")}');
    final isolated = EditorScene();
    defer isolated.dispose();
    check(isolated.renderContributors.find("test.bundle-loader") == null,
      "Bundle contributor must not leak into default EditorScene");
  }
}

private class RecordingContributor implements SceneRenderContributor {
  public var syncCalls:Int = 0;
  public var beforePublishCalls:Int = 0;
  public var initialLoadedCount:Int = 0;
  public var clearedCount:Int = 0;
  public var disposedCount:Int = 0;
  public var lastVisible:Bool = true;
  public final preparedIds:Array<String> = [];
  public final childQueries:Array<String> = [];
  public final removedIds:Array<String> = [];

  public function new(final contributorId:String, final log:Array<String>) {}

  public function id():String return contributorId;

  public function onInitialDataLoaded(_host:SceneRenderHost, data:Array<SceneObjectData>):Void {
    initialLoadedCount += data.length;
    log.push("init:" + contributorId);
  }

  public function prepareGeometry(_host:SceneRenderHost, spec:SceneGeometrySpec):Null<GeometryData> {
    preparedIds.push(spec.id);
    return null;
  }

  public function syncRender(_host:SceneRenderHost):Void {
    syncCalls++;
    log.push("sync:" + contributorId);
  }

  public function beforePublish(_host:SceneRenderHost):Bool {
    beforePublishCalls++;
    return false;
  }

  public function childNodesFor(_host:SceneRenderHost, id:String):Array<NodeId> {
    childQueries.push(id);
    return [];
  }

  public function setRuntimeVisualsVisible(_host:SceneRenderHost, visible:Bool):Void {
    lastVisible = visible;
  }

  public function onObjectRemoved(_host:SceneRenderHost, id:String):Void {
    removedIds.push(id);
    log.push("remove:" + contributorId + ":" + id);
  }

  public function onSceneCleared(_host:SceneRenderHost):Void {
    clearedCount++;
    log.push("clear:" + contributorId);
  }

  public function dispose(_host:SceneRenderHost):Void {
    disposedCount++;
    log.push("dispose:" + contributorId);
  }
}
