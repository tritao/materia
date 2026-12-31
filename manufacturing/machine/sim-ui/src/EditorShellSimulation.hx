package materia.machine.sim.ui;

import materia.sim.ui.SimulationHostState;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.ui.LaunchContributor.LaunchEnvironmentPose;
import app.core.ui.SceneSurface;
import app.core.ui.ShellMission;
import app.core.ui.ShellSimulation;
import app.core.ui.ShellSimulation.SimulationViewportFrame;
import app.core.ui.SimulationViewSettings;
import app.core.ui.ViewportAnnotations;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.sim.runtime.PreviewPerformanceTrace;
import materia.machine.sim.ui.RobotViewportOverlayLayer.RobotAnnotationVisibility;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.toolpath.motion.CncJob;

private class AnnotationVisibility implements RobotAnnotationVisibility {
  public function new(final annotations:ViewportAnnotations) {}

  public function linksVisible():Bool return annotations.linksVisible();
  public function mountVisible(robot:String, sensor:String):Bool return annotations.mountVisible(robot, sensor);
  public function readingsVisible(robot:String, sensor:String):Bool return annotations.readingsVisible(robot, sensor);
}

/** The editor shell's simulation, over one `ApplicationSimulation`. */
class EditorShellSimulation implements ShellSimulation {
  /** `cncJob` finds the machining job attached to a document, for the missions this creates. */
  public function new(final runtime:ApplicationSimulation,
      final cncJob:(MachineDocumentSurface) -> Null<CncJob>) {}

  public var error:Null<String> {
    get return runtime.error;
  }
  public var timestep:Float {
    get return runtime.timestep;
  }

  public function install(host:WorkbenchHost):Void
    host.extensions.set<ApplicationSimulation>(MachineSimulationServices.RUNTIME, runtime);

  public function clear():Void runtime.clear();

  public function configure(backend:Int, timestep:Float):Void {
    runtime.setBackend(backend);
    runtime.setTimestep(timestep);
  }

  public function usePhysicsEngine():Void runtime.setBackend(ApplicationSimulation.MUJOCO);

  public function rebuild(session:DocumentSessionSurface, scene:SceneSurface):Bool
    return runtime.rebuild(SensorConfiguration.of(session), scene,
      session.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost"));

  public function start():Void runtime.start();
  public function step():Void runtime.step();
  public function isRunning():Bool return runtime.isRunning();

  public function environmentPoses():Array<LaunchEnvironmentPose>
    return [for (entry in runtime.environmentVisualState()) {id: entry.id, position: entry.position}];

  public function environmentPartCount():Int return runtime.capturePresentationSnapshot().environment.length;

  public function worldDiagnostics():Any return runtime.worldDiagnostics();

  public function performanceTrace():() -> Void {
    final trace = PreviewPerformanceTrace();
    return () -> trace.rendered(runtime);
  }

  public function createMission(session:DocumentSessionSurface, escaping invalidate:() -> Void,
      escaping onSelect:(String) -> Void):ShellMission
    return MissionController(machineDocument(session), runtime, invalidate, onSelect, cncJob);

  public function updateViewport(host:WorkbenchHost, frame:SimulationViewportFrame):Void {
    final state = SimulationHostState.of(host);
    final viewport = frame.viewport;
    final presented = state.currentFramePresentation(frame.simulationActive);
    final active = frame.simulationActive || frame.previewOpen;
    if (state.syncedViewport != viewport || state.syncedPerspectiveFrame != presented
      || state.syncedPerspectiveActive != active) {
      viewport.setSimulationState(active,
        presented == null ? [] : presented.environment,
        presented == null ? 0 : presented.revision);
      state.syncedViewport = viewport;
      state.syncedPerspectiveFrame = presented;
      state.syncedPerspectiveActive = active;
    }
    viewport.setSimulationOverlays(frame.overlaysVisible);
    final sensors = SensorConfiguration.of(frame.session);
    final inspected = frame.sensorPanelVisible ? sensors.selected() : null;
    final settings = frame.settings;
    final annotations = ViewportAnnotations({
      enabled: frame.overlaysVisible,
      sensors: settings.getBool(SimulationViewSettings.SENSOR_MOUNTS),
      readings: settings.getBool(SimulationViewSettings.SENSOR_READINGS),
      links: settings.getBool(SimulationViewSettings.LINK_FRAMES),
      throughGeometry: settings.getBool(SimulationViewSettings.ANNOTATIONS_THROUGH_GEOMETRY),
      robotId: inspected == null ? null : sensors.robotId,
      sensorId: inspected?.id,
      collisions: settings.getBool(SimulationViewSettings.COLLISION_DETAILS)
    });
    viewport.setAnnotations(annotations);
    if (RobotOverlaySync.of(host).sync(frame.scene, {
      doc: machineDocument(frame.session),
      sensors: sensors,
      visualRevision: frame.visualRevision,
      active: active,
      frame: presented as? ApplicationPresentationSnapshot,
      requested: viewport.annotationsRequested(),
      annotations: AnnotationVisibility(annotations),
      annotationKey: annotations.key()
    })) {
      viewport.requestFrame();
    }
  }

  public function manualControlDragging(host:WorkbenchHost):Bool
    return MachineSimulationWorkbench.existingMachineControlPanel(host)?.dragging() == true;

  public function commitManualControl(host:WorkbenchHost):Bool {
    final panel = MachineSimulationWorkbench.existingMachineControlPanel(host);
    final dragging = panel != null && panel.dragging();
    panel?.commitGesture();
    return dragging;
  }

  public function presentsDocument(session:DocumentSessionSurface, surface:Any):Bool
    return (machineDocument(session):Any) == surface;

  public function cancelManualControl(host:WorkbenchHost):Void
    MachineSimulationWorkbench.existingMachineControlPanel(host)?.cancelGesture();

  public function hasManualControls(session:DocumentSessionSurface):Bool
    return MachineControlModel.axes(machineDocument(session)).length > 0;

  static function machineDocument(session:DocumentSessionSurface):EditorMachineDocument
    return EditorMachineDocument.of(session as? AssemblyDocumentSurface
      ?? throw Exception("Document session has no assembly"));
}
