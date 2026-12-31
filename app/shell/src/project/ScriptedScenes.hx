package app.project;

import app.core.editor.ObjectKindRegistry;
import app.core.project.ScriptedDocument;
import app.core.project.ScriptedDocument.ScriptedSceneData;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.core.workbench.EditorPluginBundle;
import app.scene.EditorScene;

typedef ScriptMaterialization = {
  var scene:EditorScene;
  var sensors:DocumentBoundState;
  var backend:Int;
  var timestep:Float;
}

/** Builds the `EditorScene` of a script-owned document from what its script materializes. */
class ScriptedScenes {
  public static function materialize(owned:ScriptedDocument, ?plugins:EditorPluginBundle,
      ?objectKinds:ObjectKindRegistry):ScriptMaterialization
    return build(owned, owned.materializeScene(), plugins, objectKinds);

  /** Re-runs the script, keeping its new baseline only if the scene builds. */
  public static function reload(owned:ScriptedDocument, ?plugins:EditorPluginBundle,
      ?objectKinds:ObjectKindRegistry):ScriptMaterialization {
    var built:Null<ScriptMaterialization> = null;
    owned.reloadScene(data -> built = build(owned, data, plugins, objectKinds));
    return built ?? throw Exception("The script did not materialize a scene");
  }

  static function build(owned:ScriptedDocument, data:ScriptedSceneData, plugins:Null<EditorPluginBundle>,
      objectKinds:Null<ObjectKindRegistry>):ScriptMaterialization {
    try {
      final scene = EditorScene(data.objects, owned.document, plugins:, objectKinds:);
      return {scene: scene, sensors: data.sensors, backend: data.backend, timestep: data.timestep};
    } catch (error:Exception) {
      data.sensors.dispose();
      throw error;
    }
  }
}
