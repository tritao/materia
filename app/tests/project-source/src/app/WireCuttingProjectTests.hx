package app;

import app.Present;
import app.ProjectSourceTestSupport.check;
import app.project.ProjectDocumentSession;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.FoamCutterJobsFixture;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Comparison;

/** Project-source checks for the four-axis hot-wire foam cutter and its selectable CAM variants. */
class WireCuttingProjectTests {
  /** The machine opens and both selectable CAM jobs complete physical playback. */
  public static function checkFoamCutter(root:String):Void {
    final generated =
      MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(FoamCutterJobsFixture.cutter());
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the foam cutter has no assembly to build a robot from";
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    check(model.actuators.length == 4, 'the foam cutter has four steppers, got ${model.actuators.length}');
    final homes = [for (contact in model.switches) if (contact.role == "home") contact.joint];
    homes.sort((a, b) -> Comparison.compare(a, b));
    check(homes.join(",") == "u,v,x,y", 'the foam cutter has a home switch on each axis, got $homes');
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the foam cutter builds in the shared simulation: " + simulation.error);
    simulation.step();
    simulation.dispose();
    session.dispose();
    WireCamPlayerTests.project(root);
  }
}
