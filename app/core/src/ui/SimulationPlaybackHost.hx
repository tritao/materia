package app.core.ui;

import materia.scene.ScenePoseOverride;
import materia.scene.SceneRenderer;
import std.Disposable;

/** Domain-independent pose snapshot produced by an active simulation or preview playback host. */
typedef PlaybackFrameSnapshot = {
  final revision:Int;
  final poses:Array<ScenePoseOverride>;
  final sourceToken:Null<Any>;
}

/**
 * Generic playback/simulation host contract consumed by the editor shell without coupling `app-core`
 * or `app` to `materia.sim.*`. Implementations live in domain UI packages (such as `materia.sim.ui`).
 */
interface SimulationPlaybackHost extends Disposable {
  /** Whether a simulation session is currently loaded in the scene. */
  public function isActive():Bool;

  /** Whether the simulation session is actively stepping. */
  public function isRunning():Bool;

  /** Whether a simulation build or stop job is currently in flight. */
  public function isTransitioning():Bool;

  /** Whether a simulation stop job is currently in flight. */
  public function isStopping():Bool;

  /** Whether an active stop job has detached the simulation from the scene (native release may remain). */
  public function isStopDetached():Bool;

  /** Whether a build, queued rebuild/close, or undetached stop currently blocks document edits. */
  public function isBusy():Bool;

  /** Whether a rebuild is queued behind a finishing stop job. */
  public function isPrepareQueued():Bool;

  /** Whether the open document or its configuration changed since the simulation was built. */
  public function isPending():Bool;

  /** Whether a kinematic/geometry preview is currently open. */
  public function isPreviewOpen():Bool;

  /** Whether the open kinematic/geometry preview is currently playing. */
  public function isPreviewPlaying():Bool;

  /** Human-readable phase text for an in-flight background build job. */
  public function buildPhase():String;

  /** Current simulation error message, or null when healthy. */
  public function errorMessage():Null<String>;

  /** Current editing collision summary for the toolbar, or null when hidden/none. */
  public function collisionSummary():Null<String>;

  /** Evaluates editing or live-pose collision pairs and updates the toolbar collision summary. */
  public function editingCollisions(nearMillimetres:Float, enabled:Bool,
      labelOf:(String) -> String):Array<SceneCollisionPair>;

  /** Current active simulation fidelity label (e.g. "Physical", "Ideal", "Kinematic"). */
  public function fidelityLabel():String;

  /** Current backend display name (e.g. "MuJoCo"). */
  public function backendName():String;

  /** Current simulation world status summary (e.g. "0 robots"). */
  public function worldStatusLabel():String;

  /** Explanation tooltip for the Preview button at the selected fidelity. */
  public function previewExplanation():String;

  /** Status bar text for the active geometry preview, or null when no preview is open. */
  public function previewStatusText():Null<String>;

  /** Current pose snapshot for viewport rendering, or null before any frame is captured. */
  public function frameSnapshot():Null<PlaybackFrameSnapshot>;

  /** Rebuild the simulation synchronously; returns true on success. */
  public function rebuildNow():Bool;

  /** Queue or execute a simulation build without blocking transport input. */
  public function prepare(?after:() -> Void):Void;

  /** Request cancellation of an in-flight background build job. */
  public function cancelBuild():Void;

  /** Stop the active simulation or close the open geometry preview. */
  public function stop():Void;

  /** Wait for any pending stop job and clear the simulation synchronously. */
  public function clear():Void;

  /** Wait until any in-flight stop job finishes releasing native resources. */
  public function finishStop():Void;

  /** Open the geometry preview and enter Simulate mode. */
  public function openPreview():Void;

  /** Close the open geometry preview; `reason` explains why when not user-initiated. */
  public function closePreview(?reason:String):Void;

  /** Configure backend id and timestep seconds on the underlying simulation runtime. */
  public function configure(backend:Int, timestep:Float):Void;

  /** Defer `callback` until the active stop job completes (runs after native release). */
  public function queueAfterStop(callback:() -> Void):Void;

  /** Poll in-flight stop job on the owner thread. */
  public function pollStop():Void;

  /** Poll in-flight build job on the owner thread. */
  public function pollBuild():Void;

  /** Poll active playback, preview transport, and workbench frame hooks. */
  public function pollRuntime():Void;

  /** Capture the latest presentation snapshot for the active simulation or preview. */
  public function samplePresentation():Void;

  /** Synchronize read-only robot state back into document editing surfaces before submit. */
  public function syncReadOnlyState():Void;

  /** Attach a borrowed GPU renderer factory for simulated optical/laser sensors. */
  public function setLaserRendererFactory(escaping factory:() -> SceneRenderer):Void;

  /** Shut down process-wide planners owned by the simulation runtime before exit. */
  public function shutdownPlanners():Void;

  /** Exit Simulate mode back to the mode active before play started. */
  public function leaveSimulationMode():Void;
}

/** No-op `SimulationPlaybackHost` used when an editor host runs without the simulation extension. */
class NullSimulationPlaybackHost implements SimulationPlaybackHost implements Disposable {
  public function new() {}

  public function isActive():Bool return false;
  public function isRunning():Bool return false;
  public function isTransitioning():Bool return false;
  public function isStopping():Bool return false;
  public function isStopDetached():Bool return true;
  public function isBusy():Bool return false;
  public function isPrepareQueued():Bool return false;
  public function isPending():Bool return false;
  public function isPreviewOpen():Bool return false;
  public function isPreviewPlaying():Bool return false;
  public function buildPhase():String return "";
  public function errorMessage():Null<String> return null;
  public function collisionSummary():Null<String> return null;
  public function editingCollisions(_nearMillimetres:Float, _enabled:Bool,
      _labelOf:(String) -> String):Array<SceneCollisionPair> return [];
  public function fidelityLabel():String return "Design";
  public function backendName():String return "None";
  public function worldStatusLabel():String return "No simulation";
  public function previewExplanation():String return "Simulation extension is not installed";
  public function previewStatusText():Null<String> return null;
  public function frameSnapshot():Null<PlaybackFrameSnapshot> return null;
  public function rebuildNow():Bool return false;
  public function prepare(?after:() -> Void):Void {}
  public function cancelBuild():Void {}
  public function stop():Void {}
  public function clear():Void {}
  public function finishStop():Void {}
  public function openPreview():Void {}
  public function closePreview(?reason:String):Void {}
  public function configure(backend:Int, timestep:Float):Void {}
  public function queueAfterStop(callback:() -> Void):Void callback();
  public function pollStop():Void {}
  public function pollBuild():Void {}
  public function pollRuntime():Void {}
  public function samplePresentation():Void {}
  public function syncReadOnlyState():Void {}
  public function setLaserRendererFactory(escaping _factory:() -> SceneRenderer):Void {}
  public function shutdownPlanners():Void {}
  public function leaveSimulationMode():Void {}
  public function dispose():Void {}
}
