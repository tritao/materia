package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Transport commands for the shared simulation: play, pause, step, reset, and return to design. */
@:access(app.Main.ReferenceEditorApp) class SimulationCommands {
  public static function install(app:ReferenceEditorApp):Void {
    var simulation = app.simulation;
    function available():Bool return app.activeDomain()?.supportsSimulation() != false && !app.documents.blocked()
      && app.simulationBuild == null
      && app.simulationStop == null;
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:Void->Void):Void {
      if (simulation.isActive() && !simulation.pending(app.sensors, app.scene)) after();
      else app.prepareSimulation(after);
    }
    function play():Void {
      app.closeGeometryPreview("starting the physical simulation");
      simulation.setFidelity(nativekit.sim.SimulationFidelity.Physical);
      ensureBuilt(() -> try {
        simulation.start();
        app.lastFailure = null;
        app.log("Simulation running");
        app.enterSimulationMode();
      } catch (error:Exception) {
        app.reportFailure("Run rejected: " + '$error');
      });
    }
    function pause():Void {
      var preview = app.previewTransport;
      if (preview != null) {
        preview.pause();
        return;
      }
      simulation.stop();
      app.log("Simulation paused");
    }
    // Continues whatever is open, so pausing a geometry preview and playing again never replaces it with physics.
    function toggle():Void {
      var preview = app.previewTransport;
      if (simulation.isRunning() || app.geometryPlaying()) pause();
      else if (preview != null) preview.resume();
      else play();
    }
    function transport(action:Void->Void):Void->Void return () -> {
      action();

      app.invalidateView();
    };
    app.commands.register(new Command("sim.preview",
      "Simulation: Preview selected fidelity",
      transport(() -> {
        try {
          if (app.previewFidelity == nativekit.sim.SimulationFidelity.Kinematic) {
            var preview = app.previewTransport;
            if (preview == null) app.openGeometryPreview();
            else preview.resume();
            app.lastFailure = null;
            app.log("Kinematic geometry preview; no forces, devices or contact observations");
          } else {
            app.closeGeometryPreview("starting the simulation preview");
            simulation.setFidelity(app.previewFidelity);
            ensureBuilt(() -> {
              simulation.start();
              app.lastFailure = null;
              app.enterSimulationMode();
            });
          }
        } catch (error:Exception) app.reportFailure("Preview rejected: " + '$error');
      }),
        null,
        () -> available() && !simulation.isRunning()
        && simulation.previewBlock(app.previewFidelity, app.session) == null
        && (!simulation.isActive() || (app.previewFidelity != nativekit.sim.SimulationFidelity.Kinematic
        && simulation.appliedFidelity == app.previewFidelity))));
    app.commands.register(new Command("sim.play",
      "Simulation: Play",
      transport(play),
      null,
      () -> available() && !simulation.isRunning()));
    app.commands.register(new Command("sim.pause",
      "Simulation: Pause",
      transport(pause),
      null,
      () -> available() && (simulation.isRunning() || app.geometryPlaying())));
    app.commands.register(new Command("sim.toggle",
      "Simulation: Play / Pause",
      transport(toggle),
      new Shortcut(UiKey.F5),
      available,
      () -> simulation.isRunning() || app.geometryPlaying()));
    app.commands.register(new Command("sim.step", "Simulation: Step", transport(() -> {
      var preview = app.previewTransport;
      if (preview != null) {
        preview.step(0.02);
        return;
      }
      ensureBuilt(() -> try {
        simulation.step();
        app.lastFailure = null;
        app.enterSimulationMode();
      } catch (error:Exception) {
        app.reportFailure("Step rejected: " + '$error');
      });
    }), new Shortcut(UiKey.F10), () -> available() && !simulation.isRunning()));
    app.commands.register(new Command("sim.reset", "Simulation: Reset", transport(() -> {
      var preview = app.previewTransport;
      if (preview != null) {
        preview.reset();
        return;
      }
      app.log(simulation.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), new Shortcut(UiKey.F5, UiModifier.Shift), () -> available()
      && (simulation.isActive() || app.kinematicPreview != null)));
    app.commands.register(new Command("sim.emergency-stop",
      "Simulation: Emergency Stop",
      transport(() -> app.log(simulation.emergencyStop()
      ? "Emergency stop requested for every simulated robot" : "No simulated robots to stop")),
      null,
      () -> available() && simulation.isActive()));
    app.commands.register(new Command("sim.retry-mission",
      "Simulation: Reset Fault and Retry Mission", transport(() -> app.log(simulation.retryFailedStep()
      ? "Mission recovery requested" : "No recoverable mission fault")), null, () -> {
        var mission = processkit.session.MissionSessionProvider.player(simulation);
        return available() && mission != null && mission.failure != null;
      }));
    app.commands.register(new Command("sim.stop",
      "Simulation: Stop and return to Design",
      transport(() -> app.stopSimulation()),
      new Shortcut(UiKey.F8),
      () -> available() && (simulation.isActive() || app.kinematicPreview != null)));
    app.commands.register(new Command("sim.rebuild",
      "Simulation: Apply / Rebuild",
      transport(() -> app.prepareSimulation()),
      null,
      available));
  }
}
