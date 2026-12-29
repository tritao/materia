package app.project;

import app.core.editor.ObjectKindRegistry;
import app.core.workbench.EditorPluginBundle;
import app.scene.EditorScene;
import haxeon.ui.editing.EditorDocument;
import materia.project.scene.ScriptOwnershipRecord;
import materia.sim.ui.ScriptOwnership.ScriptedMaterializationData;
import materia.sim.ui.SensorConfiguration;

typedef ScriptMaterialization = {
  var scene:EditorScene;
  var sensors:SensorConfiguration;
  var backend:Int;
  var timestep:Float;
}

/**
 * App-shell wrapper around `materia.sim.ui.ScriptOwnership` that instantiates `EditorScene`
 * from materialized script data. Kept while out-of-scope callers migrate to `materia.sim.ui`.
 */
class ScriptOwnership extends materia.sim.ui.ScriptOwnership {
  final plugins:Null<EditorPluginBundle>;
  final objectKinds:Null<ObjectKindRegistry>;

  public function new(reference:String, ?record:ScriptOwnershipRecord,
      ?sharedDocument:EditorDocument, ?plugins:EditorPluginBundle, ?objectKinds:ObjectKindRegistry) {
    this.plugins = plugins;
    this.objectKinds = objectKinds;
    super(reference, record, sharedDocument);
  }

  public function reload():ScriptMaterialization return withReload(buildScene);

  public function materialize():ScriptMaterialization return buildScene(materializeData());

  function buildScene(data:ScriptedMaterializationData):ScriptMaterialization {
    try {
      final scene = EditorScene(data.objects, document, plugins:, objectKinds:);
      return {scene: scene, sensors: data.sensors, backend: data.backend, timestep: data.timestep};
    } catch (error:Exception) {
      data.sensors.dispose();
      throw error;
    }
  }
}
