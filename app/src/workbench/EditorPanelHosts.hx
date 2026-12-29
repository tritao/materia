package app.workbench;

import app.EditorApp;
import app.core.ui.CatalogBrowser;
import app.core.workbench.ForwardingWorkbenchHost;
import app.project.ProjectDocumentSession;
import app.project.TabSessionController;
import app.simulation.ApplicationSimulation;
import app.session.EditorHostRuntime;
import materia.cad.parametric.Document;
import materia.human.ui.HumanLaunchContributor;
import materia.machine.ui.CncWorkbench;
import materia.machine.ui.ExtrusionBrowser;
import materia.machine.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import materia.machine.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;
import materia.machine.ui.ProcessJobCapabilities.CncJobCapability;
import materia.sim.blueprint.ui.AssemblyWorkbench;
import materia.sim.blueprint.ui.ProjectVariantModel;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.MachineControlPanel.MachineControlHost;
import materia.sim.ui.MachineControlPanel.MachineControlHosts;
import materia.sim.ui.MissionController;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SimulationWorkbench;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SensorPanel.SensorPanelHost;
import materia.sim.ui.SensorPanel.SensorPanelHosts;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.SimulationControlSurface;
import materia.sim.ui.SimulationControlSurface.JointEditHandle;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.SimulationFidelity;
import std.Observable;
import std.bytes.Bytes;

/** The editor as each domain panel sees it, and the domain launch actions that run against it. */
class EditorPanelHosts {
  public final extrusion:ExtrusionPanelAdapter;
  public final machine:MachineControlAdapter;
  public final sensors:SensorPanelAdapter;

  /** Registers the hardware the machine panels can drive; the editor calls it before it builds anything. */
  public static function registerHardwareDrivers():Void CncWorkbench.registerHardwareDrivers();

  /** The mission monitor of one document. */
  public static function createMissionController(session:ProjectDocumentSession, simulation:ApplicationSimulation,
      invalidate:() -> Void, select:(String) -> Void):MissionController
    return MissionController(session.surfaces.machine, simulation, invalidate, select, CncJobCapability.of);

  /** Ends a joint drag in the machine panel, when the panel has one. */
  public static function commitMachineGesture(host:EditorApp):Void
    SimulationWorkbench.existingMachineControlPanel(host)?.commitGesture();

  public function new(final app:EditorApp) {
    extrusion = ExtrusionPanelAdapter(app);
    machine = MachineControlAdapter(app);
    sensors = SensorPanelAdapter(app);
    app.extensions.set<ExtrusionPanelHost>(ExtrusionPanelHosts.KEY, extrusion);
    app.extensions.set<MachineControlHost>(MachineControlHosts.KEY, machine);
    app.extensions.set<SensorPanelHost>(SensorPanelHosts.KEY, sensors);
  }

  public var designVariantModel:ProjectVariantModel {
    get return AssemblyWorkbench.designVariantModel(app);
  }

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public function enableCharacterPreview(path:String, ?clipName:String, ?propPath:String,
      ?route:Array<Array<Float>>, ?reachTarget:Array<Float>, ?reachClip:String):Void
    HumanLaunchContributor.enableCharacterPreview(app, path, {
      clipName: clipName,
      propPath: propPath,
      route: route,
      reachTarget: reachTarget,
      reachClip: reachClip
    });

  public function hasCharacterPreview():Bool return HumanLaunchContributor.hasCharacterPreview(app);
}

/** The editor as the extrusion library and frame panels see it. */
class ExtrusionPanelAdapter extends ForwardingWorkbenchHost implements ExtrusionPanelHost implements Observable {
  public final catalogBrowser:CatalogBrowser;

  public function new(final app:EditorApp) {
    super(app);
    catalogBrowser = app.catalogBrowser;
  }

  public var extrusionBrowser:ExtrusionBrowser {
    get return ExtrusionBrowser.of(this);
  }
  public var extrusionScene:ExtrusionEditingSurface {
    get return app.scene.extrusion;
  }
  public var extrusionFrameSession:ExtrusionFrameSessionSurface {
    get return app.session.surfaces.extrusionFrame;
  }

  public function isKinematicPreviewOpen():Bool return app.isKinematicPreviewOpen();
  public function extrusionDocumentLock():Null<String> return EditorHostRuntime.extrusionDocumentLock(app);
  public function extrusionPendingReason():Null<String> return EditorHostRuntime.extrusionPendingReason(app);
  public function requestNewSceneTab():Void TabSessionController.requestNewInTab(app);
  public function isEmptyUntitledTab():Bool return TabSessionController.isEmptyUntitledTab(app);
  public function hasOpenDocumentPath(path:String):Bool return app.tabs.hasOpenPath(path);
  public function extrusionRecipeDocument():Null<Document> return app.session.recipeDocument;
  public function openGeneratedFrameArtifact(bytes:Bytes, path:String):Void
    TabSessionController.openGeneratedFrameArtifact(app, bytes, path);
  public function beginExtrusionPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void):Void
    app.perspectiveViewport?.beginExtrusionPick(onPick, onCancel);
  public function cancelExtrusionPick():Void app.perspectiveViewport?.cancelExtrusionPick();
}

/** The editor as the machine control panel sees it. */
class MachineControlAdapter extends ForwardingWorkbenchHost implements MachineControlHost implements Observable {

  public function new(final app:EditorApp) {
    super(app);
  }

  public var machineSession:MachineDocumentSurface {
    get return app.session.surfaces.machine;
  }
  public var machineSimulation:SimulationControlSurface {
    get return app.simulation;
  }

  public function beginAssemblyJointEdit(jointId:String):JointEditHandle
    return app.session.beginAssemblyJointEdit(jointId);
}

/** The editor as the sensor panel sees it. */
class SensorPanelAdapter extends ForwardingWorkbenchHost implements SensorPanelHost implements Observable {

  public function new(final app:EditorApp) {
    super(app);
  }

  public var sensors:SensorConfiguration {
    get return SensorConfiguration.of(app.session);
  }
  public var machineSession:MachineDocumentSurface {
    get return app.session.surfaces.machine;
  }
  public var machineSimulation:SimulationControlSurface {
    get return app.simulation;
  }
  public var previewFidelity:SimulationFidelity {
    get return app.previewFidelity;
    set(level) return app.previewFidelity = level;
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return app.previewTransport;
  }

  public function previewBlockFor(level:SimulationFidelity):Null<String> return app.previewBlockFor(level);
  public function activeFidelityLabel():String return app.simulation.fidelityLabel();
  public function kinematicPreviewState():Null<FidelityPreviewCursorState>
    return app.kinematicPreview?.cursorSummary();
  public function kinematicPreviewStockTime():Float return app.kinematicPreview?.stockTime ?? 0.0;
  public function scriptOwnership():Null<ScriptOwnershipSurface> return app.session.scriptOwnership;
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function sensorPresentation():Null<SensorPresentationSnapshot> return app.currentFramePresentation();
  public function simulatedCameraProblems():Array<String> {
    final cameras = app.simulation.simulatedCameras();
    return cameras == null ? [] : cameras.problems();
  }
  public function simulatedCameraStatus(id:String):String {
    final cameras = app.simulation.simulatedCameras();
    return cameras == null ? "Not simulated" : cameras.status(id);
  }
  public function reloadScript():Void EditorHostRuntime.reloadScript(app);
  public function refreshScriptMaterialization(message:String):Void app.refreshScriptMaterialization(message);
}
