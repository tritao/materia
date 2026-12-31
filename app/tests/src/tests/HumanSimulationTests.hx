package tests;

import app.EditorApp;
import app.Present;
import haxeon.ui.FontCollection;
import materia.human.ui.HumanLaunchContributor;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.sim.ui.TwoRobotSetupScript;
import materia.sim.SimSession;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.spatial.Transform3;

/** A humanoid character preview takes part in the application simulation as a person. */
class HumanSimulationTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function main():Int {
    try {
      run();
      println("Human simulation tests passed");
      return 0;
    } catch (error:Exception) {
      println("Human simulation tests failed: " + '$error');
      return 1;
    }
  }

  public static function run():Void {
    final directory = "build/human-simulation-test";
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    final fonts = FontCollection.create();
    fonts.add(requirePath(TestPaths.font()));
    final editor = EditorApp(fonts, directory + "/workspace.json", null,
      {setupScript: TwoRobotSetupScript.REFERENCE});
    HumanLaunchContributor.enableCharacterPreview(editor,
      requirePath(TestPaths.of("sim/anim/assets/quaternius/worker.glb")));
    editor.tick();
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).pending(SensorConfiguration.of(editor.session),
      editor.scene),
      "a new person requires a rebuild");
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene,
      Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
      "the simulation builds with a person: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
    final session = materia.machine.sim.ui.ApplicationSimulation.of(editor).activeSession();
    check(session != null, "the application simulation has a session");
    final live:SimSession = Present.of(session);

    // The walk starts 2.5 m along +X; a ray along +Y at chest height meets the person.
    final start = torsoDistance(live);
    check(start > 2.4 && start < 3.0, 'the person does not stand at the start of the walk: $start');

    // Frames without simulation ticks leave the person where the physics has them.
    for (_ in 0...5) editor.tick();
    check(Math.abs(torsoDistance(live) - start) < 1e-9, "the person moved without the simulation advancing");

    // Half a second of ticks: the person walks on along the circle, towards +Y.
    for (_ in 0...50) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      editor.tick();
    }
    final walked = torsoDistance(live);
    check(walked > start + 0.3, 'the person did not walk with simulation time: $start then $walked');
    editor.dispose();
  }

  static function torsoDistance(session:SimSession):Float return session.raycast(Transform3(2.5, -3.0, 1.0),
    0.0,
    1.0,
    0.0,
    10.0);

  static function requirePath(path:String):String {
    if (!std.fs.Files.metadata(path).isOk()) throw "Missing test file: " + path;
    return path;
  }
}
