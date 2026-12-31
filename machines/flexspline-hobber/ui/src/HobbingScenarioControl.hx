package hobber.ui;

import app.core.project.DocumentSessionSurface;
import hobber.session.HobbingSessionProvider;
import materia.machine.sim.ui.MachineSimulationSurface;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;

/** Switches the hobber's scenario: a fresh runtime and stock, without editing the machine document. */
class HobbingScenarioControl {
  public static function select(simulation:MachineSimulationSurface, project:MachineDocumentSurface,
      session:DocumentSessionSurface, id:String):Void {
    if ((switch id {
      case "idle" | "cutting" | "loading": false;
      default: true;
    })) {
      throw "Unknown hobbing scenario";
    }
    if (simulation.isRunning()) throw "Pause before changing the scenario";
    final config = project.machineMotion?.hobbing;
    if (config == null || config.scenario == null) throw "This scene does not define hobbing scenarios";
    final state = HobbingScenarioState.of(session);
    if (state.scenario == id) return;
    if (simulation.isActive()) simulation.reset();
    state.scenario = id;
    final player = HobbingSessionProvider.player(simulation);
    player?.selectScenario(id);
  }
}
