package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import materia.bim.ui.BimDocumentOpeners.BimOpenHost;
import materia.bim.ui.BimDocumentOpeners.BimOpenHosts;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/** Installs building and site documents into one session. */
class EditorBimOpenHost implements BimOpenHost {
  public function new(final target:SceneInstallSurface, final cache:CompiledBlueprintCache) {}

  public var session:DocumentSessionSurface {
    get return target;
  }

  public function register():Void target.extensions.set<BimOpenHost>(BimOpenHosts.KEY, this);

  @:borrowed public function blueprintCache():CompiledBlueprintCache return cache;
  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void
    target.installSceneRecords(records, meshes, absolute, viewOnly);
}
