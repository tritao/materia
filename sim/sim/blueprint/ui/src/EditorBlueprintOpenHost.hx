package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.persistence.DesignProject;
import haxeon.ui.editing.EditorDocument;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneInstall;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneTarget;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorMembers;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;

/** The kernel-backed state of a session that no domain-free contract can name. */
typedef BlueprintSessionBindings = {
  final cache:CompiledBlueprintCache;
  final designProject:() -> Null<DesignProject>;
  final applyAssembly:(Null<AssemblyDefinition>, Null<AssemblyState>, Null<Map<String, Array<Float>>>, Float,
    Null<AssemblyPhysicalData>) -> Void;
  final localCenters:() -> Null<Map<String, Array<Float>>>;
}

/** Installs blueprint assemblies and overlay documents into one session. */
class EditorBlueprintOpenHost extends SessionContributorMembers implements BlueprintOpenHost implements FamilyProjectSession {
  public function new(final target:SceneInstallSurface, final bindings:BlueprintSessionBindings,
      contributors:SessionContributors) {
    super(contributors);
  }

  public var session:DocumentSessionSurface {
    get return target;
  }

  @:borrowed public function blueprintCache():CompiledBlueprintCache return bindings.cache;
  public function openProjectPath():Null<String> return bindings.designProject()?.path;
  public function designProject():Null<DesignProject> return bindings.designProject();
  public function isDirty():Bool return target.isDirty();
  public function installEmptyOverlay(absolute:Null<String>):Void target.installEmptyOverlay(absolute);
  public function createBlueprintDocument():EditorDocument return target.createViewDocument();
  public function installBlueprintScene(install:BlueprintSceneInstall):BlueprintSceneTarget
    return EditorBlueprintSceneTarget(target.installViewScene(install.records, install.meshes, install.absolute,
      install.document));

  public function applyBlueprintAssembly(definition:Null<AssemblyDefinition>, state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>, metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void
    bindings.applyAssembly(definition, state, centers, metresPerUnit, physical);
  public function assemblyLocalCenters():Null<Map<String, Array<Float>>> return bindings.localCenters();
}

private class EditorBlueprintSceneTarget implements BlueprintSceneTarget {
  public var sceneSurface:SceneSurface {
    get return scene;
  }

  public function new(final scene:SceneEditSurface) {}

  public function hasObject(id:String):Bool return scene.sceneObject(id) != null;

  public function copyVisibilityOnto(records:Array<SceneObjectData>):Void {
    for (record in records) {
      final previous = scene.sceneObject(record.id);
      if (previous != null) {
        record.visible = previous.visible;
        record.hiddenBy = previous.hiddenBy.copy();
      }
    }
  }

  public function replaceGeneratedGeometry(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>):Void
    scene.replaceGeneratedGeometry(records, meshes);

  public function setOccurrenceTransforms(transforms:Array<{
    id:String,
    x:Float,
    y:Float,
    z:Float,
    rotation:Array<Float>
  }>):Void scene.setAssemblyOccurrenceTransforms(transforms);
}
