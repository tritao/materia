package materia.sim.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;
import nativekit.sim.SimulationFidelity;

/** The simulation workbench's transport commands: play, pause, step, reset, preview, recovery, and stop. */
class SimulationCommands {
  /** Registers the transport commands on a host that has the simulation services, and none on another. */
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    final service = host.extensions.get(SimulationHostServices.HOST);
    final transportHost = host.extensions.get(SimulationHostServices.TRANSPORT);
    if (service == null || transportHost == null) return;
    registerTransport(commands, host, service, transportHost);
  }

  static function registerTransport(commands:CommandRegistry, host:WorkbenchHost, service:SimulationHostService,
      transportHost:SimulationTransportHost):Void {
    final simulation = service.simulation;
    function available():Bool return host.canSimulate();
    function previewPlaying():Bool return transportHost.isPreviewPlaying();
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:() -> Void):Void {
      if (simulation.isActive() && !transportHost.isSimulationPending()) after();
      else transportHost.prepareSimulation(after);
    }
    function play():Void {
      transportHost.closeGeometryPreview("starting the physical simulation");
      _ = simulation.setFidelity(SimulationFidelity.Physical);
      ensureBuilt(() -> try {
        simulation.start();
        host.clearFailure();
        host.log("Simulation running");
        transportHost.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Run rejected: " + '$error');
      });
    }
    function pause():Void {
      final preview = transportHost.previewTransport;
      if (preview != null) {
        preview.pause();
        return;
      }
      simulation.stop();
      host.log("Simulation paused");
    }
    // Continues whatever is open, so pausing a geometry preview and playing again never replaces it with physics.
    function toggle():Void {
      final preview = transportHost.previewTransport;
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
          final fidelity = transportHost.previewFidelity;
          if (fidelity == SimulationFidelity.Kinematic) {
            final preview = transportHost.previewTransport;
            if (preview == null) transportHost.openGeometryPreview();
            else preview.resume();
            host.clearFailure();
            host.log("Kinematic geometry preview; no forces, devices or contact observations");
          } else {
            transportHost.closeGeometryPreview("starting the simulation preview");
            _ = simulation.setFidelity(fidelity);
            ensureBuilt(() -> {
              simulation.start();
              host.clearFailure();
              transportHost.enterSimulationMode();
            });
          }
        } catch (error:Exception) {
          host.reportFailure("Preview rejected: " + '$error');
        }
      }),
        null,
        () -> available() && !simulation.isRunning()
        && transportHost.previewBlock(transportHost.previewFidelity) == null
        && (!simulation.isActive() || (transportHost.previewFidelity != SimulationFidelity.Kinematic
        && simulation.appliedFidelity == transportHost.previewFidelity))));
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
      final preview = transportHost.previewTransport;
      if (preview != null) {
        preview.step(0.02);
        return;
      }
      ensureBuilt(() -> try {
        simulation.step();
        host.clearFailure();
        transportHost.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Step rejected: " + '$error');
      });
    }), Shortcut(UiKey.F10), () -> available() && !simulation.isRunning()));
    commands.register(Command("sim.reset", "Simulation: Reset", transport(() -> {
      final preview = transportHost.previewTransport;
      if (preview != null) {
        preview.reset();
        return;
      }
      host.log(simulation.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), Shortcut(UiKey.F5, UiModifier.Shift), () -> available()
      && (simulation.isActive() || service.isGeometryPreviewOpen())));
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
      transport(() -> transportHost.stopSimulation()),
      Shortcut(UiKey.F8),
      () -> available() && (simulation.isActive() || service.isGeometryPreviewOpen())));
    commands.register(Command("sim.rebuild",
      "Simulation: Apply / Rebuild",
      transport(() -> transportHost.prepareSimulation()),
      null,
      available));
  }
}
