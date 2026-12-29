package app;

import app.ProjectSourceTestSupport.check;
import app.headless.MateriaProjectRunner;
import app.headless.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.testing.FoamCutterJobsFixture;
import materia.machine.ui.SceneArtifactValidators;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SensorConfiguration;
import std.Comparison;

/** Project-source checks for the four-axis hot-wire foam cutter and its selectable CAM variants. */
class WireCuttingProjectTests {
  /** The machine opens and both selectable CAM jobs complete physical playback. */
  public static function checkFoamCutter(root:String):Void {
    final generated =
      ProjectArtifactLoader(ValidateExtensions(SceneArtifactValidators.all())).load(FoamCutterJobsFixture.cutter());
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
    final simulation = ApplicationSimulation(world);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene, session.surfaces.simulation),
      "the foam cutter builds in the shared simulation: " + simulation.error);
    simulation.step();
    simulation.dispose();
    session.dispose();
    WireCamPlayerTests.project(root);
  }
}
