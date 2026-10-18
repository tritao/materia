package app.editor;

import app.Main.ReferenceEditorApp;
import app.ApplicationSimulation;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.UiModifier;

/** Transport commands for the shared simulation: play, pause, step, reset, and return to design. */
@:access(app.Main.ReferenceEditorApp)
class SimulationCommands {
  public static function install(app:ReferenceEditorApp):Void {
    var simulation = app.simulation;
    function available():Bool return !app.documents.blocked() && app.simulationBuild==null && app.simulationStop==null;
    // Applies the pending configuration, or builds the first one, before a transport action.
    function ensureBuilt(after:Void->Void):Void {
      if (simulation.isActive() && !simulation.pending(app.sensors, app.scene)) after();
      else app.prepareSimulation(after);
    }
    function play():Void {
      app.closeGeometryPreview();
      simulation.setFidelity(nativekit.sim.SimulationFidelity.Physical);
      ensureBuilt(function() try {
        simulation.start();
        app.log("Simulation running");
        app.enterSimulationMode();
      } catch (error:Dynamic) {
        app.log("Run rejected: " + Std.string(error));
      });
    }
    function pause():Void {
      var preview=app.kinematicPreview;
      if (preview!=null) { preview.cursor.pause(); return; }
      simulation.stop();
      app.log("Simulation paused");
    }
    function transport(action:Void->Void):Void->Void
      return function() {
        action();
        app.commands.refresh();
        app.invalidateView();
      };
    app.commands.register(new Command("sim.preview", "Simulation: Preview selected fidelity", transport(function() {
      try {
        if (app.previewFidelity==nativekit.sim.SimulationFidelity.Kinematic) {
          var preview=app.kinematicPreview;
          if (preview==null) app.openGeometryPreview(); else preview.cursor.resume();
          app.log("Kinematic geometry preview; no forces, devices or contact observations");
        } else {
          app.closeGeometryPreview();
          if (simulation.backend!=ApplicationSimulation.MUJOCO)
            throw "Ideal/Physical preview requires MuJoCo; Test remains diagnostic";
          simulation.setFidelity(app.previewFidelity);
          ensureBuilt(function() { simulation.start(); app.enterSimulationMode(); });
        }
      } catch (error:Dynamic) { app.log("Preview rejected: "+Std.string(error)); }
    }),null,function() return available() && !simulation.isRunning() &&
      (!simulation.isActive() || (app.previewFidelity!=nativekit.sim.SimulationFidelity.Kinematic &&
        simulation.appliedFidelity==app.previewFidelity))));
    app.commands.register(new Command("sim.play", "Simulation: Play", transport(play), null,
      function() return available() && !simulation.isRunning()));
    app.commands.register(new Command("sim.pause", "Simulation: Pause", transport(pause), null,
      function() return available() && (simulation.isRunning() || app.geometryPlaying())));
    app.commands.register(new Command("sim.toggle", "Simulation: Play / Pause",
      transport(function() if (simulation.isRunning() || app.geometryPlaying()) pause() else play()),
      new Shortcut(UiKey.F5), available, function() return simulation.isRunning()));
    app.commands.register(new Command("sim.step", "Simulation: Step", transport(function() {
      var preview=app.kinematicPreview;
      if (preview!=null) { preview.cursor.seek(preview.cursor.time+0.02); return; }
      ensureBuilt(function() try {
        simulation.step();
        app.enterSimulationMode();
      } catch (error:Dynamic) {
        app.log("Step rejected: " + Std.string(error));
      });
    }), new Shortcut(UiKey.F10), function() return available() && !simulation.isRunning()));
    app.commands.register(new Command("sim.reset", "Simulation: Reset", transport(function() {
      var preview=app.kinematicPreview;
      if (preview!=null) { preview.cursor.seek(0); return; }
      app.log(simulation.reset() ? "Shared simulation reset" : "No simulation to reset");
    }), new Shortcut(UiKey.F5, UiModifier.Shift), function() return available() && (simulation.isActive() || app.kinematicPreview!=null)));
    app.commands.register(new Command("sim.emergency-stop", "Simulation: Emergency Stop",
      transport(function() app.log(simulation.emergencyStop() ?
        "Emergency stop requested for every simulated robot" : "No simulated robots to stop")), null,
      function() return available() && simulation.isActive()));
    app.commands.register(new Command("sim.retry-mission", "Simulation: Reset Fault and Retry Mission",
      transport(function() app.log(simulation.retryMission() ? "Mission recovery requested" :
        "No recoverable mission fault")), null, function() {
          var mission = simulation.missionPlayer();
          return available() && mission != null && mission.failure != null;
        }));
    app.commands.register(new Command("sim.stop", "Simulation: Stop and return to Design",
      transport(function() app.stopSimulation()), null, function() return available() && (simulation.isActive() || app.kinematicPreview!=null)));
    app.commands.register(new Command("sim.rebuild", "Simulation: Apply / Rebuild",
      transport(function() app.prepareSimulation()), null, available));
  }
}
