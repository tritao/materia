package materia.sim.ui;

import app.core.ui.SceneCollisionPair;
import app.core.ui.SimulationPlaybackHost;
import app.core.ui.SimulationPlaybackHost.PlaybackFrameSnapshot;
import materia.scene.SceneRenderer;
import materia.sim.SimulationCheck;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SceneCollision;
import materia.sim.runtime.SceneCollision.SceneCollisionEntry;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationSessionController.SimulationSessionHost;
import std.Disposable;

/**
 * Implements the generic `app.core.ui.SimulationPlaybackHost` contract on top of
 * `ApplicationSimulation`, `SimulationHostState`, and `SimulationSessionController`.
 */
class SimulationPlaybackAdapter implements SimulationPlaybackHost implements Disposable {
  var disposed = false;

  public function new(final simulation:ApplicationSimulation,
      final state:SimulationHostState,
      final host:SimulationSessionHost) {}

  public function isActive():Bool return simulation.isActive();
  public function isRunning():Bool return simulation.isRunning();
  public function isTransitioning():Bool return state.isTransitioning();
  public function isStopping():Bool return state.isStopping();
  public function isStopDetached():Bool {
    final stop = state.simulationStop;
    return stop == null || stop.isDetached();
  }
  public function isBusy():Bool return state.simulationBusy();
  public function isPrepareQueued():Bool return state.prepareAfterSimulationStop != null;
  public function isPending():Bool return simulation.pending(host.sensorConfiguration(), host.sceneSurface());
  public function isPreviewOpen():Bool return state.kinematicPreview != null;
  public function isPreviewPlaying():Bool return state.geometryPlaying();
  public function buildPhase():String return state.simulationBuildPhase;
  public function errorMessage():Null<String> return simulation.error;
  public function collisionSummary():Null<String> return state.collisionSummary;
  public function fidelityLabel():String return simulation.fidelityLabel();
  public function backendName():String return simulation.userBackendName();
  public function worldStatusLabel():String return simulation.worldStatusLabel();

  public function previewExplanation():String {
    final level = state.resolvePreviewFidelity(simulation, host.simulationProject());
    final label = SimulationCheck.label(level);
    final blocked = simulation.previewBlock(level, host.simulationProject());
    if (blocked != null) return label + " preview is unavailable: " + blocked;
    return "Preview at " + label + " fidelity" + (level == SimulationFidelity.Kinematic
      ? ", geometry only" : "") + "; the level is chosen in Sensors";
  }

  public function previewStatusText():Null<String> return state.kinematicPreview?.statusText();

  public function frameSnapshot():Null<PlaybackFrameSnapshot> {
    final frame = state.currentFramePresentation(simulation.isActive());
    if (frame == null) return null;
    return {
      revision: frame.revision,
      poses: frame.environment,
      sourceToken: state.kinematicPreview
    };
  }

  public function editingCollisions(nearMillimetres:Float, enabled:Bool,
      labelOf:(String) -> String):Array<SceneCollisionPair> {
    if (!enabled) {
      state.collisionSummary = null;
      return [];
    }
    var collision = state.sceneCollision;
    if (collision == null) {
      collision = SceneCollision.native();
      state.sceneCollision = collision;
    }
    final collisionSource = host.sceneSurface().extensions.get(SimulationHostServices.COLLISION);
    if (collisionSource == null) {
      state.collisionSummary = "Collisions unavailable: missing SceneCollisionSource";
      return [];
    }
    final generation = host.documentGeneration();
    final frame = simulation.isActive() || state.kinematicPreview != null ? state.activeFramePresentation : null;
    var entries:Array<SceneCollisionEntry> = [];
    try {
      entries = frame == null ? collision.query(collisionSource, host.simulationProject(),
        nearMillimetres / 1000.0,
        SceneCollision.EDITING_CONTACT, {
          projectGeneration: generation
        }) : collision.query(collisionSource,
        host.simulationProject(),
        nearMillimetres / 1000.0,
        SceneCollision.SIMULATION_CONTACT, {
          poses: frame.environment,
          posesRevision: frame.revision,
          projectGeneration: generation
        });
    } catch (error:Exception) {
      state.collisionSummary = "Collisions unavailable: " + '$error';
      return [];
    }
    state.collisionSummary = SceneCollision.summary(entries, labelOf);
    return [for (entry in entries) SceneCollisionPair(entry.a,
      entry.b,
      entry.distance,
      entry.pointA,
      entry.pointB,
      entry.colliding())];
  }

  public function rebuildNow():Bool
    return simulation.rebuild(host.sensorConfiguration(), host.sceneSurface(), host.simulationProject());

  public function prepare(?after:() -> Void):Void SimulationSessionController.prepare(host, after);
  public function cancelBuild():Void SimulationSessionController.cancelBuild(host);
  public function stop():Void SimulationSessionController.stop(host);
  public function clear():Void SimulationSessionController.clear(host);
  public function finishStop():Void SimulationSessionController.finishStop(host);

  public function openPreview():Void {
    if (simulation.isActive()) throw "Stop the current simulation before opening geometry preview";
    SimulationWorkbench.existingMachineControlPanel(host.workbenchHost())?.commitGesture();
    state.openGeometryPreview(host.simulationProject(), host.simulationScene(), simulation.timestep, host.log);
  }

  public function closePreview(?reason:String):Void state.closeGeometryPreview(host.log, reason);

  public function configure(backend:Int, timestep:Float):Void {
    simulation.setBackend(backend);
    simulation.setTimestep(timestep);
  }

  public function queueAfterStop(callback:() -> Void):Void {
    if (state.simulationStop != null) state.closeAfterSimulationStop = callback;
    else callback();
  }

  public function pollStop():Void SimulationSessionController.pollStop(host);
  public function pollBuild():Void SimulationSessionController.pollBuild(host);
  public function pollRuntime():Void SimulationSessionController.pollRuntime(host);

  public function samplePresentation():Void {
    final preview = state.kinematicPreview;
    if (preview != null) {
      state.activeFramePresentation = ApplicationPresentationSnapshot(null,
        [],
        preview.poses(),
        SimulationFidelity.Kinematic, {
          geometryTime: preview.geometryTime(),
          geometryRevision: preview.geometryRevision()
        });
    } else if (simulation.isActive()) {
      state.activeFramePresentation = simulation.capturePresentationSnapshot();
    } else {
      state.idleFramePresentation = simulation.capturePresentationSnapshot();
    }
  }

  public function syncReadOnlyState():Void {
    host.sensorConfiguration().setReadOnlyRobots(simulation.readOnlyRobotIds());
  }

  public function setLaserRendererFactory(escaping factory:() -> SceneRenderer):Void {
    simulation.laserRendererFactory = factory;
  }

  public function shutdownPlanners():Void SimulationRuntime.shutdownPlanners();

  public function leaveSimulationMode():Void host.leaveSimulationMode();

  /** Tears down pending jobs, preview, collision world, simulation runtime, and owned world. Idempotent. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    state.dispose(host.log);
    simulation.dispose();
    simulation.closeWorld();
  }
}
