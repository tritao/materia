package app.editor;

import app.ApplicationSimulation;
import app.workbench.Workbench.WorkbenchHost;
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
    commands.register(new Command("scene.create-worker", "Add worker", () -> {
      host.runSceneEdit("Could not add worker", () -> host.scene.createWorker());
    }, null, () -> host.canEditObjects() && host.scene.canCreate()));
    for (command in [
      "scene.worker-add-step",
      "scene.worker-remove-step",
      "scene.worker-step-up",
      "scene.worker-step-down"
    ]) {
      var selected = command;
      commands.register(new Command(selected, switch selected {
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
          var selectedObject = host.scene.object(host.scene.selectedId);
          return host.canEditObjects() && selectedObject != null && selectedObject.kind == HumanWorkerKind.KIND;
        }));
    }
    var simulation = host.simulation;
    function available():Bool return host.canSimulate();
    function previewPlaying():Bool return host.kinematicPreview?.cursor?.playing == true;
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:Void->Void):Void {
      if (simulation.isActive() && !simulation.pending(host.session.sensors, host.scene)) after();
      else host.prepareSimulation(after);
    }
    function play():Void {
      host.closeGeometryPreview();
      simulation.setFidelity(nativekit.sim.SimulationFidelity.Physical);
      ensureBuilt(() -> try {
        simulation.start();
        host.log("Simulation running");
        host.enterSimulationMode();
      } catch (error:Exception) {
        host.log("Run rejected: " + '$error');
      });
    }
    function pause():Void {
      var preview = host.kinematicPreview;
      if (preview != null) {
        preview.cursor.pause();
        return;
      }
      simulation.stop();
      host.log("Simulation paused");
    }
    function transport(action:Void->Void):Void->Void return () -> {
      action();

      host.invalidateView();
    };
    commands.register(new Command("sim.preview",
      "Simulation: Preview selected fidelity",
      transport(() -> {
        try {
          if (host.previewFidelity == nativekit.sim.SimulationFidelity.Kinematic) {
            var preview = host.kinematicPreview;
            if (preview == null) host.openGeometryPreview();
            else preview.cursor.resume();
            host.log("Kinematic geometry preview; no forces, devices or contact observations");
          } else {
            host.closeGeometryPreview();
            if (simulation.backend != ApplicationSimulation.MUJOCO)
              throw "Ideal/Physical preview requires MuJoCo; Test remains diagnostic";
            simulation.setFidelity(host.previewFidelity);
            ensureBuilt(() -> {
              simulation.start();
              host.enterSimulationMode();
            });
          }
        } catch (error:Exception) host.log("Preview rejected: " + '$error');
      }),
        null,
        () -> available() && !simulation.isRunning()
        && (!simulation.isActive() || (host.previewFidelity != nativekit.sim.SimulationFidelity.Kinematic
        && simulation.appliedFidelity == host.previewFidelity))));
    commands.register(new Command("sim.play",
      "Simulation: Play",
      transport(play),
      null,
      () -> available() && !simulation.isRunning()));
    commands.register(new Command("sim.pause",
      "Simulation: Pause",
      transport(pause),
      null,
      () -> available() && (simulation.isRunning() || previewPlaying())));
    commands.register(new Command("sim.toggle",
      "Simulation: Play / Pause",
      transport(() -> if (simulation.isRunning() || previewPlaying()) pause() else play()),
      new Shortcut(UiKey.F5),
      available,
      () -> simulation.isRunning()));
    commands.register(new Command("sim.step", "Simulation: Step", transport(() -> {
      var preview = host.kinematicPreview;
      if (preview != null) {
        preview.cursor.seek(preview.cursor.time + 0.02);
        return;
      }
      ensureBuilt(() -> try {
        simulation.step();
        host.enterSimulationMode();
      } catch (error:Exception) {
        host.log("Step rejected: " + '$error');
      });
    }), new Shortcut(UiKey.F10), () -> available() && !simulation.isRunning()));
    commands.register(new Command("sim.reset", "Simulation: Reset", transport(() -> {
      var preview = host.kinematicPreview;
      if (preview != null) {
        preview.cursor.seek(0.0);
        return;
      }
      host.log(simulation.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), new Shortcut(UiKey.F5, UiModifier.Shift), () -> available()
      && (simulation.isActive() || host.kinematicPreview != null)));
    commands.register(new Command("sim.emergency-stop",
      "Simulation: Emergency Stop",
      transport(() -> host.log(simulation.emergencyStop()
      ? "Emergency stop requested for every simulated robot" : "No simulated robots to stop")),
      null,
      () -> available() && simulation.isActive()));
    commands.register(new Command("sim.retry-mission",
      "Simulation: Reset Fault and Retry Mission", transport(() -> host.log(simulation.retryFailedStep()
      ? "Mission recovery requested" : "No recoverable mission fault")), null, () -> {
        var mission = processkit.session.MissionSessionProvider.player(simulation);
        return available() && mission != null && mission.failure != null;
      }));
    commands.register(new Command("sim.stop",
      "Simulation: Stop and return to Design",
      transport(() -> host.stopSimulation()),
      null,
      () -> available() && (simulation.isActive() || host.kinematicPreview != null)));
    commands.register(new Command("sim.rebuild",
      "Simulation: Apply / Rebuild",
      transport(() -> host.prepareSimulation()),
      null,
      available));
  }
}
