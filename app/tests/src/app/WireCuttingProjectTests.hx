package app;

import app.ProjectSourceTestSupport.check;
import app.project.MateriaProjectRunner;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import cadbridge.AssemblySimulationBridge;
import robotkit.world.RobotWorld;
import std.Comparison;
import std.fs.Files;

/** Project-source checks for the four-axis hot-wire foam cutter and its selectable CAM variants. */
class WireCuttingProjectTests {
  /** The machine opens and both selectable CAM jobs complete physical playback. */
  public static function checkFoamCutter(root:String):Void {
    var manifest =
      Files.canonical(root + "/manufacturing/machinekit/examples/foam-cutter/materia.project.hxon").unwrap().toString();
    var generated = MateriaProjectRunner.loadProject(manifest);
    var session = new ProjectDocumentSession(false);
    session.openGeneratedProject(generated, manifest);
    var definition = session.projectAssemblyDefinition, physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the foam cutter has no assembly to build a robot from";
    var model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    check(model.actuators.length == 4, 'the foam cutter has four steppers, got ${model.actuators.length}');
    var homes = [for (contact in model.switches) if (contact.role == "home") contact.joint];
    homes.sort((a, b) -> Comparison.compare(a, b));
    check(homes.join(",") == "u,v,x,y", 'the foam cutter has a home switch on each axis, got $homes');
    var world = new RobotWorld();
    var simulation = new ApplicationSimulation(world);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(session.sensors, session.scene, session),
      "the foam cutter builds in the shared simulation: " + simulation.error);
    simulation.step();
    simulation.dispose();
    session.dispose();
    WireCamPlayerTests.project(root);
  }
}
