package app.editor.commands;

import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.machine.HumanWorkerKind;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import app.workbench.WorkbenchCapabilities.SimulationWorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/**
 * The simulation workbench's commands: the transport of the shared simulation (play, pause, step, reset, and return to
 * design), and the workers in it.
 */
class SimulationCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (host is EditorWorkbenchHost) {
      commands.register(Command("scene.create-worker", "Add worker", () -> {
        host.runSceneEdit("Could not add worker", () -> host.scene.createWorker());
      }, null, () -> host.canEditObjects() && host.scene.canCreate()));
      for (command in [
        "scene.worker-add-step",
        "scene.worker-remove-step",
        "scene.worker-step-up",
        "scene.worker-step-down"
      ]) {
        final selected = command;
        commands.register(Command(selected, switch selected {
          case "scene.worker-add-step":
            "Add job step";
          case "scene.worker-remove-step":
            "Remove job step";
          case "scene.worker-step-up":
            "Move job step up";
          default:
            "Move job step down";
        }, () -> host.runSceneEdit("Could not edit worker job",
          () -> HumanWorkerKind.command(host.scene, selected)), null, () -> {
            final selectedObject = host.scene.object(host.scene.selectedId);
            return host.canEditObjects() && selectedObject != null && selectedObject.kind == HumanWorkerKind.KIND;
          }));
      }
    }
    if (!(host is SimulationWorkbenchHost)) return;
    registerSimulationTransport(commands, host);
  }

  static function registerSimulationTransport(commands:CommandRegistry, host:SimulationWorkbenchHost):Void {
    final simulation = host.simulation;
    function available():Bool return host.canSimulate();
    function previewPlaying():Bool return host.kinematicPreview?.cursor?.playing == true;
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:() -> Void):Void {
      if (simulation.isActive() && !simulation.pending(host.session.sensors, host.scene)) after();
      else host.prepareSimulation(after);
    }
    function play():Void {
      host.closeGeometryPreview("starting the physical simulation");
      simulation.setFidelity(nativekit.sim.SimulationFidelity.Physical);
      ensureBuilt(() -> try {
        simulation.start();
        host.clearFailure();
        host.log("Simulation running");
        host.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Run rejected: " + '$error');
      });
    }
    function pause():Void {
      final preview = host.previewTransport;
      if (preview != null) {
        preview.pause();
        return;
      }
      simulation.stop();
      host.log("Simulation paused");
    }
    // Continues whatever is open, so pausing a geometry preview and playing again never replaces it with physics.
    function toggle():Void {
      final preview = host.previewTransport;
      if (simulation.isRunning() || previewPlaying()) pause();
      else if (preview != null) preview.resume();
      else play();
    }
    function transport(action:() -> Void):() -> Void return () -> {
      action();

      host.invalidateView();
    };
    commands.register(Command("sim.preview",
      "Simulation: Preview selected fidelity",
      transport(() -> {
        try {
          if (host.previewFidelity == nativekit.sim.SimulationFidelity.Kinematic) {
            final preview = host.previewTransport;
            if (preview == null) host.openGeometryPreview();
            else preview.resume();
            host.clearFailure();
            host.log("Kinematic geometry preview; no forces, devices or contact observations");
          } else {
            host.closeGeometryPreview("starting the simulation preview");
            simulation.setFidelity(host.previewFidelity);
            ensureBuilt(() -> {
              simulation.start();
              host.clearFailure();
              host.enterSimulationMode();
            });
          }
        } catch (error:Exception) host.reportFailure("Preview rejected: " + '$error');
      }),
        null,
        () -> available() && !simulation.isRunning()
        && simulation.previewBlock(host.previewFidelity, host.session) == null
        && (!simulation.isActive() || (host.previewFidelity != nativekit.sim.SimulationFidelity.Kinematic
        && simulation.appliedFidelity == host.previewFidelity))));
    commands.register(Command("sim.play",
      "Simulation: Play",
      transport(play),
      null,
      () -> available() && !simulation.isRunning()));
    commands.register(Command("sim.pause",
      "Simulation: Pause",
      transport(pause),
      null,
      () -> available() && (simulation.isRunning() || previewPlaying())));
    commands.register(Command("sim.toggle",
      "Simulation: Play / Pause",
      transport(toggle),
      Shortcut(UiKey.F5),
      available,
      () -> simulation.isRunning() || previewPlaying()));
    commands.register(Command("sim.step", "Simulation: Step", transport(() -> {
      final preview = host.previewTransport;
      if (preview != null) {
        preview.step(0.02);
        return;
      }
      ensureBuilt(() -> try {
        simulation.step();
        host.clearFailure();
        host.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Step rejected: " + '$error');
      });
    }), Shortcut(UiKey.F10), () -> available() && !simulation.isRunning()));
    commands.register(Command("sim.reset", "Simulation: Reset", transport(() -> {
      final preview = host.previewTransport;
      if (preview != null) {
        preview.reset();
        return;
      }
      host.log(simulation.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), Shortcut(UiKey.F5, UiModifier.Shift), () -> available()
      && (simulation.isActive() || host.kinematicPreview != null)));
    commands.register(Command("sim.emergency-stop",
      "Simulation: Emergency Stop",
      transport(() -> host.log(simulation.emergencyStop()
      ? "Emergency stop requested for every simulated robot" : "No simulated robots to stop")),
      null,
      () -> available() && simulation.isActive()));
    commands.register(Command("sim.retry-mission",
      "Simulation: Reset Fault and Retry Mission", transport(() -> host.log(simulation.retryFailedStep()
      ? "Mission recovery requested" : "No recoverable mission fault")), null,
      () -> available() && simulation.canRetryFailedStep()));
    commands.register(Command("sim.stop",
      "Simulation: Stop and return to Design",
      transport(() -> host.stopSimulation()),
      Shortcut(UiKey.F8),
      () -> available() && (simulation.isActive() || host.kinematicPreview != null)));
    commands.register(Command("sim.rebuild",
      "Simulation: Apply / Rebuild",
      transport(() -> host.prepareSimulation()),
      null,
      available));
  }
}
