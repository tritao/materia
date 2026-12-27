package app.workbench;

import app.editor.commands.SimulationCommands;
import app.editor.machine.HumanWorkerKind;
import app.simulation.LaserProfileSessionProvider;
import app.simulation.WorkforceSessionProvider;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;

/** Built-in Simulation workbench: robots, tools, missions, laser profiles, and workforce orchestration. */
class SimulationWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("simulation", "Simulation", Simulation,
      "Run the scene's machines, robots and workers", true, [
        "sim.play",
        "sim.preview",
        "sim.pause",
        "sim.toggle",
        "sim.step",
        "sim.stop",
        "sim.reset",
        "sim.rebuild",
        "sim.retry-mission",
        "sim.emergency-stop",
        "scene.create-worker",
        "scene.worker-add-step",
        "scene.worker-remove-step",
        "scene.worker-step-up",
        "scene.worker-step-down"
      ], [
        Cad,
        Assembly
      ]), SimulationCommands.register, [HumanWorkerKind.KIND], [
        new RobotMotionSessionProvider(),
        new SimulatedToolsSessionProvider(),
        new MissionSessionProvider(),
        new LaserProfileSessionProvider(),
        new WorkforceSessionProvider()
      ]);
  }
}
