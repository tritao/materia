package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.InspectorHostService;
import app.core.workbench.HostServices.PanelHostService;
import app.core.workbench.HostServices.PlanToolService;
import app.core.workbench.HostServices.ProjectBrowserService;
import app.core.workbench.HostServices.ViewportHostService;
import app.editor.chrome.ProjectBrowserPanel;
import app.simulation.SimulationSessionController;
import app.ui.EditorPerspectiveViewport;
import cadkit.ui.CadHostService;
import cadkit.ui.CadHostService.CadHostServices;
import cadkit.ui.MechanicalDrawingSession.DrawingAssemblySource;
import haxeon.platform.event.EventPump;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import humankit.ui.HumanLaunchContributor;
import humankit.ui.HumanLaunchContributor.HumanSimulationHost;
import machinekit.recipe.ui.MatePickTool;
import machinekit.recipe.ui.RecipeHostSurface.RecipeHostService;
import machinekit.recipe.ui.RecipeHostSurface.RecipeHostServices;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import machinekit.recipe.ui.RecipeHostSurface.RecipeViewportSurface;
import machinekit.recipe.ui.RecipeMateViewportHandler;
import machinekit.ui.CncHostService;
import machinekit.ui.CncHostService.CncHostServices;
import materialkit.MaterialDef;
import nativekit.sim.SimulationFidelity;
import processkit.session.SessionMembers;
import processkit.session.SessionParticipant;
import simkit.blueprint.ui.BlueprintAssemblyCommands;
import simkit.blueprint.ui.BlueprintHostService;
import simkit.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import simkit.blueprint.ui.ProjectVariantModel;
import simkit.ui.FidelityPanel.GeometryPreviewTransport;
import simkit.ui.MissionController;
import simkit.ui.SimulationControlSurface;
import simkit.ui.SimulationControlSurface.MachineDocumentSurface;
import simkit.ui.SimulationControlSurface.SimulationFrameSummary;
import simkit.ui.SimulationHostService;
import simkit.ui.SimulationHostService.SimulationHostServices;
import simkit.ui.SimulationHostService.SimulationTransportHost;

/**
 * Puts the editor's services in the `WorkbenchHost.extensions` slots that built-in and plugin workbenches read. The
 * services are objects of their own, as the slots dispose what they hold and the editor outlives them.
 */
class EditorHostServices {
  /** Called once by the editor's constructor, before any workbench registers its commands and panels. */
  public static function register(app:ReferenceEditorApp):Void {
    final slots = app.extensions;
    final shell = ShellServices(app);
    slots.set<PanelHostService>(HostServices.PANELS, shell);
    slots.set<ProjectBrowserService>(HostServices.PROJECT_BROWSER, shell);
    slots.set<PlanToolService>(HostServices.PLAN_TOOL, shell);
    slots.set<ViewportHostService>(HostServices.VIEWPORT, shell);
    slots.set<InspectorHostService>(HostServices.INSPECTOR, shell);
    slots.set(HostServices.CATALOG, app.catalogBrowser);
    final documents = DocumentServices(app);
    slots.set<CadHostService>(CadHostServices.HOST, documents);
    slots.set<BlueprintHostService>(BlueprintHostServices.HOST, documents);
    slots.set<CncHostService>(CncHostServices.HOST, documents);
    slots.set<RecipeHostService>(RecipeHostServices.HOST, documents);
    final simulation = SimulationServices(app);
    slots.set<SimulationHostService>(SimulationHostServices.HOST, simulation);
    slots.set<SimulationTransportHost>(SimulationHostServices.TRANSPORT, simulation);
    slots.set<HumanSimulationHost>(HumanLaunchContributor.SIMULATION_KEY, simulation);
  }

  /** Returns the cached `RecipeViewportSurface` adapter stored on `viewport.extensions`. */
  @:borrowed public static function recipeViewportFor(viewport:EditorPerspectiveViewport):RecipeViewportSurface
    return viewport.extensions.getOrCreate(RecipeMateViewportHandler.SURFACE_KEY,
      () -> PerspectiveRecipeViewport(viewport));
}

/** Panels, project browser, Escape routing, viewport gestures, and inspector state. */
private class ShellServices implements PanelHostService implements ProjectBrowserService implements PlanToolService implements ViewportHostService implements InspectorHostService {
  public function new(final app:ReferenceEditorApp) {}

  public function openDrawingPanel(id:String):Void app.showDrawingPanel(id);

  public function buildProjectBrowser(context:BuildContext):Null<View> {
    final sections = app.activeDomain()?.projectSections(app.session, app.showDrawingPanel);
    return sections == null ? null
      : ProjectBrowserPanel.build(app.session.label(), sections, context.theme.tokens);
  }

  public function canLeavePlanTool():Bool return app.canLeavePlanTool();
  public function leavePlanTool():Void app.leavePlanTool();

  public function isViewportDragging():Bool return app.perspectiveViewport?.dragging() == true;
  public function cancelViewportPointPick():Void app.perspectiveViewport?.cancelPointPick();

  public function inspectorController(key:String):PropertyInspectorController return app.inspectorState(key);
  public function inspectorBuilt(inspector:PropertyInspector):Void app.sceneInspector = inspector;
}

/** What the document in front offers the CAD, assembly, recipe, and CNC workbenches. */
private class DocumentServices implements CadHostService implements BlueprintHostService implements CncHostService implements RecipeHostService {
  public var recipeSession:RecipeSessionSurface {
    get return app.session;
  }
  @:borrowed public var recipeViewport:Null<RecipeViewportSurface> {
    get {
      final viewport = app.perspectiveViewport;
      return viewport == null ? null : EditorHostServices.recipeViewportFor(viewport);
    }
  }

  public function new(final app:ReferenceEditorApp) {}

  public function selectedGroupLabel():Null<String>
    return app.treeModel.groupInfo(app.treeModel.selectionKey())?.label;
  public function selectTreeKey(key:String):Void app.treeModel.selectKey(key);

  public function customMaterials():Null<Array<MaterialDef>> return app.session.customMaterials;
  public function drawingAssembly():Null<DrawingAssemblySource> return app.session.blueprintAssembly;
  public function canExportAssemblyStep():Bool return BlueprintAssemblyCommands.exportable(app) != null;
  public function exportAssemblyStep():Void BlueprintAssemblyCommands.exportBlueprint(app, Step);

  public function retryBlueprintRegistry():Void _ = app.session.retryBlueprintRegistry();

  public function createVariantModel():ProjectVariantModel return ProjectVariantModel(() -> app.session,
    {isBlocked: () -> app.documents.blocked() || app.simState.kinematicPreview != null,
    isSimulationActive: () -> app.simulation.isActive(),
    isSimulationRunning: () -> app.simulation.isRunning(),
    stopSimulation: () -> {
      SimulationSessionController.clear(app);
      app.leaveSimulationMode();
    },
      rebuildSimulation: () -> app.simulation.rebuild(app.sensors, app.scene, app.session) ? Ok()
      : Err(app.simulation.error ?? "Simulation rebuild failed"),
      runPlayMode: () -> app.commands.execute(app.simulation.isRunning() ? "sim.stop" : "sim.play"),
      onStateChanged: () -> {
    app.documentChanged();
    app.invalidateView();
  }
  });

  public function printerEventPump():Null<EventPump> return app.hostContext?.events;

  public function isDocumentOpen(document:MachineDocumentSurface):Bool
    return app.tabs.openTabs.any(tab -> tab.session == document);
}

/** The editor's simulation, its geometry preview, and the Simulate mode. */
private class SimulationServices implements SimulationHostService implements SimulationTransportHost implements HumanSimulationHost {
  public var simulation:SimulationControlSurface {
    get return app.simulation;
  }
  public var machineDocument:MachineDocumentSurface {
    get return app.session;
  }
  public var missionController:MissionController {
    get return app.missionController;
  }
  public var previewFidelity:SimulationFidelity {
    get return app.previewFidelity;
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return app.previewTransport;
  }

  public function new(final app:ReferenceEditorApp) {}

  public function framePresentation():Null<SimulationFrameSummary> return app.currentFramePresentation();
  public function isGeometryPreviewOpen():Bool return app.isKinematicPreviewOpen();
  public function isPartDocument():Bool return app.scene.part != null;
  public function isDemoDocument():Bool return app.session.demoContent;

  public function isPreviewPlaying():Bool return app.kinematicPreview?.isPlaying() == true;
  public function previewBlock(level:SimulationFidelity):Null<String> return app.previewBlockFor(level);
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void app.prepareSimulation(after);
  public function enterSimulationMode():Void app.enterSimulationMode();
  public function stopSimulation():Void app.stopSimulation();
  public function openGeometryPreview():Void app.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);

  public function members():SessionMembers return app.simulation;
  public function addParticipant(participant:SessionParticipant):Void app.simulation.addParticipant(participant);
  public function removeParticipant(participant:SessionParticipant):Void app.simulation.removeParticipant(participant);
}

/** Narrow `RecipeViewportSurface` adapter keeping `machinekit.recipe.ui` out of `EditorPerspectiveViewport`. */
private class PerspectiveRecipeViewport implements RecipeViewportSurface {
  public function new(final viewport:EditorPerspectiveViewport) {}

  public function dragging():Bool return viewport.dragging();

  public function previewPlacement(poses:Null<Array<simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual>>):Void
    viewport.previewPlacement(poses);

  public function beginMatePick(tool:MatePickTool):Void {
    viewport.cancelExtrusionPick();
    RecipeMateViewportHandler.begin(viewport.inputHost, tool);
  }

  public function activeMatePick():Null<MatePickTool> return RecipeMateViewportHandler.active(viewport.inputHost);

  public function cancelGesture():Void viewport.cancelGesture();
}
