package app;

import hobber.session.HobbingSessionProvider;

/** Switches the hobber's scenario: a fresh runtime and stock, without editing the machine document. */
class HobbingScenarioControl {
  public static function select(simulation:ApplicationSimulation, project:ProjectDocumentSession, id:String):Void {
    if (["idle", "cutting", "loading"].indexOf(id) < 0) throw "Unknown hobbing scenario";
    if (simulation.isRunning()) throw "Pause before changing the scenario";
    var config = project.machineMotion == null ? null : project.machineMotion.hobbing;
    if (config == null || config.scenario == null) throw "This scene does not define hobbing scenarios";
    if (project.hobbingScenario == id) return;
    if (simulation.isActive()) simulation.reset();
    project.hobbingScenario = id;
    var player = HobbingSessionProvider.player(simulation);
    if (player != null) player.selectScenario(id);
  }
}
