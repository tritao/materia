package machinekit.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import machinekit.ui.FidelityPanel.GeometryPreviewTransport;
import nativekit.sim.SimulationFidelity;

/** Host transport surface decoupling simulation transport commands from concrete editor application types. */
typedef SimulationTransportHost = {
  final canSimulate:() -> Bool;
  final isActive:() -> Bool;
  final isRunning:() -> Bool;
  final isPending:() -> Bool;
  final appliedFidelity:() -> SimulationFidelity;
  final setFidelity:(SimulationFidelity) -> Bool;
  final previewFidelity:() -> SimulationFidelity;
  final previewBlock:(SimulationFidelity) -> Null<String>;
  final hasKinematicPreview:() -> Bool;
  final isPreviewPlaying:() -> Bool;
  final previewTransport:() -> Null<GeometryPreviewTransport>;
  final prepareSimulation:(Null<() -> Void>) -> Void;
  final start:() -> Void;
  final stop:() -> Void;
  final step:() -> Void;
  final reset:() -> Bool;
  final emergencyStop:() -> Bool;
  final retryFailedStep:() -> Bool;
  final canRetryFailedStep:() -> Bool;
  final enterSimulationMode:() -> Void;
  final stopSimulation:() -> Void;
  final openGeometryPreview:() -> Void;
  final closeGeometryPreview:(Null<String>) -> Void;
}

/** The simulation workbench's transport commands: play, pause, step, reset, preview, recovery, and stop. */
class SimulationCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost,
      transportHost:SimulationTransportHost):Void {
    function available():Bool return transportHost.canSimulate();
    function previewPlaying():Bool return transportHost.isPreviewPlaying();
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:() -> Void):Void {
      if (transportHost.isActive() && !transportHost.isPending()) after();
      else transportHost.prepareSimulation(after);
    }
    function play():Void {
      transportHost.closeGeometryPreview("starting the physical simulation");
      _ = transportHost.setFidelity(SimulationFidelity.Physical);
      ensureBuilt(() -> try {
        transportHost.start();
        host.clearFailure();
        host.log("Simulation running");
        transportHost.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Run rejected: " + '$error');
      });
    }
    function pause():Void {
      final preview = transportHost.previewTransport();
      if (preview != null) {
        preview.pause();
        return;
      }
      transportHost.stop();
      host.log("Simulation paused");
    }
    // Continues whatever is open, so pausing a geometry preview and playing again never replaces it with physics.
    function toggle():Void {
      final preview = transportHost.previewTransport();
      if (transportHost.isRunning() || previewPlaying()) pause();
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
          final fidelity = transportHost.previewFidelity();
          if (fidelity == SimulationFidelity.Kinematic) {
            final preview = transportHost.previewTransport();
            if (preview == null) transportHost.openGeometryPreview();
            else preview.resume();
            host.clearFailure();
            host.log("Kinematic geometry preview; no forces, devices or contact observations");
          } else {
            transportHost.closeGeometryPreview("starting the simulation preview");
            _ = transportHost.setFidelity(fidelity);
            ensureBuilt(() -> {
              transportHost.start();
              host.clearFailure();
              transportHost.enterSimulationMode();
            });
          }
        } catch (error:Exception) {
          host.reportFailure("Preview rejected: " + '$error');
        }
      }),
        null,
        () -> available() && !transportHost.isRunning()
        && transportHost.previewBlock(transportHost.previewFidelity()) == null
        && (!transportHost.isActive() || (transportHost.previewFidelity() != SimulationFidelity.Kinematic
        && transportHost.appliedFidelity() == transportHost.previewFidelity()))));
    commands.register(Command("sim.play",
      "Simulation: Play",
      transport(play),
      null,
      () -> available() && !transportHost.isRunning()));
    commands.register(Command("sim.pause",
      "Simulation: Pause",
      transport(pause),
      null,
      () -> available() && (transportHost.isRunning() || previewPlaying())));
    commands.register(Command("sim.toggle",
      "Simulation: Play / Pause",
      transport(toggle),
      Shortcut(UiKey.F5),
      available,
      () -> transportHost.isRunning() || previewPlaying()));
    commands.register(Command("sim.step", "Simulation: Step", transport(() -> {
      final preview = transportHost.previewTransport();
      if (preview != null) {
        preview.step(0.02);
        return;
      }
      ensureBuilt(() -> try {
        transportHost.step();
        host.clearFailure();
        transportHost.enterSimulationMode();
      } catch (error:Exception) {
        host.reportFailure("Step rejected: " + '$error');
      });
    }), Shortcut(UiKey.F10), () -> available() && !transportHost.isRunning()));
    commands.register(Command("sim.reset", "Simulation: Reset", transport(() -> {
      final preview = transportHost.previewTransport();
      if (preview != null) {
        preview.reset();
        return;
      }
      host.log(transportHost.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), Shortcut(UiKey.F5, UiModifier.Shift), () -> available()
      && (transportHost.isActive() || transportHost.hasKinematicPreview())));
    commands.register(Command("sim.emergency-stop",
      "Simulation: Emergency Stop",
      transport(() -> host.log(transportHost.emergencyStop()
      ? "Emergency stop requested for every simulated robot" : "No simulated robots to stop")),
      null,
      () -> available() && transportHost.isActive()));
    commands.register(Command("sim.retry-mission",
      "Simulation: Reset Fault and Retry Mission", transport(() -> host.log(transportHost.retryFailedStep()
      ? "Mission recovery requested" : "No recoverable mission fault")), null,
      () -> available() && transportHost.canRetryFailedStep()));
    commands.register(Command("sim.stop",
      "Simulation: Stop and return to Design",
      transport(() -> transportHost.stopSimulation()),
      Shortcut(UiKey.F8),
      () -> available() && (transportHost.isActive() || transportHost.hasKinematicPreview())));
    commands.register(Command("sim.rebuild",
      "Simulation: Apply / Rebuild",
      transport(() -> transportHost.prepareSimulation(null)),
      null,
      available));
  }
}
