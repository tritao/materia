package app.workbench;

import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameRecipes;
import materia.sim.ui.SensorConfiguration;
import haxeon.ui.editing.EditorDocument;
import app.project.ProjectDocumentLoader;
import app.core.project.DocumentSessionSurface;
import app.core.project.ProjectEditCoordinator;
import app.project.ProjectAssemblyController;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.project.ProjectSceneInstaller;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.bim.ui.BimDocumentOpeners.BimOpenHost;
import materia.bim.ui.BimDocumentOpeners.BimOpenHosts;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.Document;
import materia.machine.ui.ExtrusionFrameEditing;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.material.MaterialDef;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.scene.SceneObjectData;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneInstall;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneTarget;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorMembers;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSummary;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.scene.GeometryData;
import std.Observable;

/**
 * What each domain reads and edits of one `ProjectDocumentSession`. One object per domain for the life of the session,
 * so a domain can keep its surface and compare it.
 */
class SessionSurfaces {
  public final bim:SessionBimAdapter;
  public final blueprint:SessionBlueprintAdapter;
  public final contributors:SessionContributors;
  public final variants:SessionVariantAdapter;
  public final extrusionFrame:SessionExtrusionFrameAdapter;
  public final machine:SessionMachineAdapter;
  public final simulation:SessionSimulationAdapter;

  public function new(final session:ProjectDocumentSession) {
    contributors = SessionContributors(session);
    bim = SessionBimAdapter(session);
    blueprint = SessionBlueprintAdapter(session, contributors);
    variants = SessionVariantAdapter(session, contributors);
    extrusionFrame = SessionExtrusionFrameAdapter(session);
    machine = SessionMachineAdapter(session, contributors);
    simulation = SessionSimulationAdapter(session, contributors);
  }

  /**
   * Puts the document's sensors and the surfaces that workbenches look up into `session.extensions`, again after a
   * replaced document.
   */
  public function register(sensors:SensorConfiguration):Void {
    session.extensions.set(SensorConfiguration.DOC_KEY, sensors);
    session.extensions.set<BimOpenHost>(BimOpenHosts.KEY, bim);
    session.extensions.set<BlueprintOpenHost>(BlueprintOpenHosts.KEY, blueprint);
    session.extensions.set<ProjectVariantSessionSurface>(ProjectVariantSessions.KEY, variants);
  }

  public function createSensors(document:EditorDocument):SensorConfiguration
    return SensorConfiguration(null, document);

  /** Closes the recipe of a document that is going away, after its scene. */
  public function closeRecipe(recipe:Null<Document>):Void ExtrusionFrameEditing.forgetAndCloseRecipe(recipe);
}

/** Installs building and site documents. */
class SessionBimAdapter implements BimOpenHost {
  final target:ProjectDocumentSession;

  public function new(target:ProjectDocumentSession) this.target = target;

  public var session:DocumentSessionSurface {
    get return target;
  }

  @:borrowed public function blueprintCache():CompiledBlueprintCache return target.sharedBlueprintCache;
  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void
    ProjectSceneInstaller.installSceneRecords(target, records, meshes, absolute, viewOnly);
}

/** Installs blueprint assemblies and overlay documents. */
class SessionBlueprintAdapter extends SessionContributorMembers implements BlueprintOpenHost {
  public function new(final target:ProjectDocumentSession, contributors:SessionContributors) {
    super(contributors);
  }

  public var session:DocumentSessionSurface {
    get return target;
  }

  @:borrowed public function blueprintCache():CompiledBlueprintCache return target.sharedBlueprintCache;
  public function openProjectPath():Null<String> return target.designProject?.path;
  public function installEmptyOverlay(absolute:Null<String>):Void
    ProjectSceneInstaller.installEmptyOverlay(target, absolute);
  public function createBlueprintDocument() return ProjectDocumentSession.createDocument();
  public function installBlueprintScene(install:BlueprintSceneInstall):BlueprintSceneTarget
    return ProjectSceneInstaller.installBlueprintScene(target, install);
  public function applyBlueprintAssembly(definition:Null<AssemblyDefinition>, state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>, metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void
    ProjectSceneInstaller.applyBlueprintAssembly(target, definition, state, centers, metresPerUnit, physical);
  public function assemblyLocalCenters():Null<Map<String, Array<Float>>> return target.assemblyLocalCentersByDefinition;
}

/** The declarative design variants of the open project. */
class SessionVariantAdapter extends SessionContributorMembers implements ProjectVariantSessionSurface {
  public function new(final session:ProjectDocumentSession, contributors:SessionContributors) {
    super(contributors);
  }

  public var generation:Int {
    get return session.generation;
  }
  public var projectFilePath:Null<String> {
    get return session.projectFilePath;
  }
  public var activeVariantId:Null<String> {
    get return session.activeVariantId;
  }
  public var availableVariants:Array<ProjectVariantSummary> {
    get return ProjectDocumentLoader.availableVariants(session.designProject);
  }

  public function designProjectName():Null<String> return session.designProject?.name;
  public function switchDesignVariant(variantId:Null<String>):Result<Void, String>
    return session.switchDesignVariant(variantId);
}

/** The generated extrusion frame of the open recipe. */
class SessionExtrusionFrameAdapter implements ExtrusionFrameSessionSurface implements Observable {
  final session:ProjectDocumentSession;

  public function new(session:ProjectDocumentSession) this.session = session;

  public var edits:ProjectEditCoordinator {
    get return session.edits;
  }
  public var projectReference:Null<String> {
    get return session.projectReference;
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get return session.recipeDocument;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get return session.scene.extrusion;
  }

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool
    return ExtrusionFrameEditing.applyRecipeEdit(this, label, change);
  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<ExtrusionTarget>
    return ExtrusionFrameEditing.extrusionTarget(this, sceneId);
  public function extrusionAssemblyRuntime():Null<AssemblyState> return session.assemblyRuntime;
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();
  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext
    return ProjectSceneInstaller.extrusionFrameResizeContext(session);
  public function retainFrameRecipe(recipe:Document):Void {
    session.extensions.getOrCreate(ExtrusionFrameEditing.DOC_KEY,
      () -> ExtrusionFrameRecipes(() -> session.recipeDocument)).retain(recipe);
  }
  public function applyResizedFrame(payload:ResizedFramePayload):Void
    ProjectSceneInstaller.applyResizedFrame(session, payload);
  public function refreshRecipeSceneForEdit():Void ProjectPersistence.refreshRecipeScene(session);
}

/** The machine, its joints, and its jobs, as the machine and sensor panels see them. */
class SessionMachineAdapter extends SessionContributorMembers implements MachineDocumentSurface {
  public function new(final session:ProjectDocumentSession, contributors:SessionContributors) {
    super(contributors);
  }

  public var generation:Int {
    get return session.generation;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get return session.missions;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get return session.machineMotion;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get return session.robotSensors;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get return session.controllers;
  }
  public var hobbingScenario:Null<String> {
    get return session.hobbingScenario;
    set(value) return session.hobbingScenario = value;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get return session.liveAssemblyState;
  }

  public function hasScriptOwnership():Bool return session.scriptOwnership != null;
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();
  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);
  public function saveCurrentPoseAsInitial():Bool return ProjectAssemblyController.saveCurrentPoseAsInitial(session);
  public function initialJointCoordinate(id:String, fallback:Float):Float
    return ProjectAssemblyController.initialJointCoordinate(session, id, fallback);
  public function assemblyJointIsDependent(jointId:String):Bool return session.assemblyJointIsDependent(jointId);
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool
    return session.setAssemblyJointCoordinate(jointId, value);
  public function previewAssemblyJoints(values:Map<String, Float>):Void session.previewAssemblyJoints(values);
}

/** The project as the simulation builds and runs it. */
class SessionSimulationAdapter extends SessionContributorMembers implements SimulationProjectHost {
  public function new(final session:ProjectDocumentSession, contributors:SessionContributors) {
    super(contributors);
  }

  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get return session.projectPhysical;
  }
  public var customMaterials:Array<MaterialDef> {
    get return session.customMaterials;
  }
  public var robotMotions:Array<RobotMotionTrack> {
    get return session.robotMotions;
  }
  public var mobileBase:Null<SceneArtifactMobileBase> {
    get return session.mobileBase;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get return session.missions;
  }
  public var robotTools:Array<SceneArtifactRobotTool> {
    get return session.robotTools;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get return session.robotSensors;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get return session.machineMotion;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get return session.controllers;
  }
  public var artifactExtensions:Array<SceneArtifactExtension> {
    get return session.artifactExtensions;
  }
  public var signals:Array<SceneArtifactCellSignal> {
    get return session.signals;
  }
  public var hobbingScenario:Null<String> {
    get return session.hobbingScenario;
    set(value) return session.hobbingScenario = value;
  }

  public function simulationScene():SimulationSceneHost return session.scene.simulated;
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String>
    return session.assemblyFaceDescriptorsFor(definitionId);
  public function assemblyStateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState
    return ProjectAssemblyController.assemblyStateAt(session, definition, record);
  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return session.assemblyPreviewCenter(definitionId);
  public function sessionProviders() return WorkbenchSessionProviders.collect(session.workbenches());
}
