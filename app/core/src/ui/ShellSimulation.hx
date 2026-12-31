package app.core.ui;

import app.core.project.DocumentSessionSurface;
import app.core.ui.LaunchContributor.LaunchEnvironmentPose;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.settings.SettingsStore;
import materia.scene.ScenePoseOverride;

/** The 3D view as the runtime's presentation drives it. */
interface SimulationViewport {
  public function setSimulationState(active:Bool, poses:Array<ScenePoseOverride>, revision:Int):Void;
  public function setSimulationOverlays(visible:Bool):Void;
  public function setAnnotations(value:ViewportAnnotations):Void;
  public function annotationsRequested():Bool;
  public function requestFrame():Void;
}

/** What one presentation update reads from the shell. */
typedef SimulationViewportFrame = {
  final viewport:SimulationViewport;
  final session:DocumentSessionSurface;
  final scene:SceneSurface;
  final visualRevision:Int;
  final simulationActive:Bool;
  final previewOpen:Bool;
  final overlaysVisible:Bool;
  final sensorPanelVisible:Bool;
  final settings:SettingsStore;
}

/**
 * The editor shell's view of the composed runtime simulation. The desktop composition root builds it; the shell
 * never names the runtime behind it.
 */
interface ShellSimulation {
  /** Why the last build or step failed, or null. */
  public var error:Null<String> {
    get;
  }
  public var timestep:Float {
    get;
  }

  /** Makes this the runtime of `host`, before its workbenches register their host services. */
  public function install(host:WorkbenchHost):Void;
  public function clear():Void;
  /** Selects the engine and step size a scripted document asks for. */
  public function configure(backend:Int, timestep:Float):Void;
  /** Selects the physics engine, the one a project runs on unless its script says otherwise. */
  public function usePhysicsEngine():Void;
  /** Builds the runtime of the open document; false when it failed, with `error` set. */
  public function rebuild(session:DocumentSessionSurface, scene:SceneSurface):Bool;
  public function start():Void;
  public function step():Void;
  public function isRunning():Bool;
  public function environmentPoses():Array<LaunchEnvironmentPose>;
  /** How many parts the current presentation frame moves. */
  public function environmentPartCount():Int;
  public function worldDiagnostics():Any;
  /** A per-frame reporter of render and simulation progress, for capture runs. */
  public function performanceTrace():() -> Void;
  public function createMission(session:DocumentSessionSurface, invalidate:() -> Void,
      onSelect:(String) -> Void):ShellMission;
  /** Hands the viewport the current presentation frame, inspection annotations and robot overlay. */
  public function updateViewport(host:WorkbenchHost, frame:SimulationViewportFrame):Void;
  public function manualControlDragging(host:WorkbenchHost):Bool;
  /** Commits the manual control gesture in progress; true when there was one. */
  public function commitManualControl(host:WorkbenchHost):Bool;
  /** Whether `surface` is what `session` hands to the runtime's panels as its document. */
  public function presentsDocument(session:DocumentSessionSurface, surface:Any):Bool;
  public function cancelManualControl(host:WorkbenchHost):Void;
  /** Whether the open document has machine axes to move by hand. */
  public function hasManualControls(session:DocumentSessionSurface):Bool;
}
