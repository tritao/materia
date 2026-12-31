package tests;

import app.GantryPickerSceneFixture;
import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Belt display caching must follow motion and reset without invalidating unrelated belts. */
class BeltDisplayTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function main():Int {
    final generated = GantryPickerSceneFixture.load(false);
    final project = ProjectDocumentSession(false);
    project.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      project.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(project), project.scene,
      Present.of(project.extensions.get(SimulationHostServices.PROJECT))),
      "gantry simulation builds: " + simulation.error);
    simulation.capturePresentationSnapshot();
    final initial = simulation.beltDisplayUpdates();
    final motion = generated.machineMotion;
    if (motion == null) throw "gantry has no belt motion";
    check(initial == motion.belts.length, "the first presentation initializes every belt");
    final revision = project.scene.revision;
    final visualRevision = project.scene.visualRevision;
    simulation.capturePresentationSnapshot();
    check(simulation.beltDisplayUpdates() == initial && project.scene.revision == revision,
      "a repeated paused presentation does not rebuild any belts or publish geometry");
    simulation.start();
    final retained = simulation.capturePresentationSnapshot();
    final retainedPositions = [for (pose in retained.environment) pose.position.copy()];
    final retainedRotations = [for (pose in retained.environment) pose.rotation.copy()];
    simulation.runTicks(100);
    final advanced = simulation.capturePresentationSnapshot();
    check(advanced.environment.length == retained.environment.length, "presentation keeps the same assembly parts");
    for (index in 0...retained.environment.length) {
      final old = retained.environment[index];
      final current = advanced.environment[index];
      check(old.id == current.id && old.position != current.position && old.rotation != current.rotation,
        "each published part pose owns its arrays");
      for (axis in 0...3) {
        check(old.position[axis] == retainedPositions[index][axis],
          "advancing simulation preserves retained snapshot positions");
      }
      for (axis in 0...4) {
        check(old.rotation[axis] == retainedRotations[index][axis],
          "advancing simulation preserves retained snapshot rotations");
      }
    }
    final settled = simulation.beltDisplayUpdates();
    var partial = false;
    for (_ in 0...10) {
      simulation.runTicks(5);
      final before = simulation.beltDisplayUpdates();
      simulation.capturePresentationSnapshot();
      final count = simulation.beltDisplayUpdates() - before;
      if (count > 0 && count < initial) partial = true;
    }
    check(simulation.beltDisplayUpdates() > settled && partial,
      "homing animates the moving belt without rebuilding all the stationary belts");
    check(project.scene.revision == revision && project.scene.visualRevision > visualRevision,
      "belt animation refreshes the viewport without invalidating document-backed panels");
    simulation.stop();
    final stopped = simulation.beltDisplayUpdates();
    simulation.capturePresentationSnapshot();
    simulation.capturePresentationSnapshot();
    check(simulation.beltDisplayUpdates() == stopped, "paused belts reuse their mesh");
    check(simulation.reset(), "the simulation resets");
    final reset = simulation.beltDisplayUpdates();
    simulation.capturePresentationSnapshot();
    check(simulation.beltDisplayUpdates() == reset + initial, "reset restores and republishes every belt");
    println("Belt display tests passed");
    return 0;
  }
}
