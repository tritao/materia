package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import app.core.ui.SceneEditSurface;
import app.persistence.DesignProject;
import haxeon.ui.editing.EditorDocument;
import materia.cad.ui.CadSessionSlots;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneInstall;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorMembers;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;

/** The session state that no domain-free contract can name. */
typedef BlueprintSessionBindings = {
  final designProject:() -> Null<DesignProject>;
}

/** Installs blueprint assemblies and overlay documents into one session. */
class EditorBlueprintOpenHost extends SessionContributorMembers implements BlueprintOpenHost implements FamilyProjectSession {
  public function new(final document:AssemblyDocumentSurface, final target:SceneInstallSurface,
      final bindings:BlueprintSessionBindings,
      contributors:SessionContributors) {
    super(contributors);
  }

  public var session:DocumentSessionSurface {
    get return target;
  }

  @:borrowed public function blueprintCache():CompiledBlueprintCache
    return CadSessionSlots.blueprintCache(target)
      ?? throw Exception("Document session is missing its blueprint cache");
  public function openProjectPath():Null<String> return bindings.designProject()?.path;
  public function designProject():Null<DesignProject> return bindings.designProject();
  public function isDirty():Bool return target.isDirty();
  public function installEmptyOverlay(absolute:Null<String>):Void target.installEmptyOverlay(absolute);
  public function createBlueprintDocument():EditorDocument return target.createViewDocument();
  public function installBlueprintScene(install:BlueprintSceneInstall):SceneEditSurface
    return target.installViewScene(install.records, install.meshes, install.absolute, install.document);

  public function applyBlueprintAssembly(definition:Null<AssemblyDefinition>, state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>, metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void {
    document.setProjectPhysical(physical);
    final runtime = AssemblySessionRuntime.of(document);
    runtime.configureScene(AssemblySessionRuntime.sceneOf(document), definition);
    runtime.installState(definition, state, centers, metresPerUnit);
  }

  public function assemblyLocalCenters():Null<Map<String, Array<Float>>>
    return AssemblySessionRuntime.find(document)?.centers;
}
