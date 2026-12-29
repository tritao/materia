package hobber.ui;

import hobber.session.HobbingSessionProvider;
import materia.sim.ui.SimulationControlSurface;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;

/** Switches the hobber's scenario: a fresh runtime and stock, without editing the machine document. */
class HobbingScenarioControl {
  public static function select(simulation:SimulationControlSurface, project:MachineDocumentSurface, id:String):Void {
    if ((switch id {
      case "idle" | "cutting" | "loading": false;
      default: true;
    })) {
      throw "Unknown hobbing scenario";
    }
    if (simulation.isRunning()) throw "Pause before changing the scenario";
    final config = project.machineMotion?.hobbing;
    if (config == null || config.scenario == null) throw "This scene does not define hobbing scenarios";
    if (project.hobbingScenario == id) return;
    if (simulation.isActive()) simulation.reset();
    project.hobbingScenario = id;
    final player = HobbingSessionProvider.player(simulation);
    player?.selectScenario(id);
  }
}
