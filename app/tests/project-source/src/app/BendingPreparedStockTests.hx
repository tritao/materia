package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.process.pressbrake.SheetStockPresentation;
import materia.machine.process.pressbrake.SheetStockSessionProvider;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.sim.ui.SimulationBuildJob;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.fs.Files;
import std.process.Environment;
import std.time.Clock;

/** The desktop's background preparation must publish the same physical stock it built. */
class BendingPreparedStockTests {
  public static function main():Void {
    app.desktop.BuiltinWorkbenches.install();
    final root = Files.workingDirectory().toString();
    final args = Environment.arguments();
    final generated = args.length > 0
      ? MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(Files.read(args[0]).unwrap())
      : PressBrakeSceneFixture.loadCell();
    run(root, generated);
  }

  public static function run(_root:String, generated:MachineScene):Void {
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(materia.robot.world.RobotWorld(),
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    var prepared:Null<SimulationRuntime> = null;
    try {
      project.openGeneratedProject(generated, null);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      final job = SimulationBuildJob(simulation, SensorConfiguration.of(project),
        EditorSceneSimulationHost.of(project.scene),
        Present.of(project.extensions.get(SimulationHostServices.PROJECT)));
      while (!job.isFinished()) Clock.sleep(0.005);
      prepared = job.take();
      final stock = SheetStockSessionProvider.stock(prepared, "project:blank");
      if (stock == null) throw "Background preparation did not build the physical stock";
      final rootObject = stock.sheet.root;
      simulation.installPrepared(prepared, EditorSceneSimulationHost.of(project.scene));
      if (SheetStockSessionProvider.stock(simulation, stock.id) != stock)
        throw "Installing the background scene must retain its physical stock";
      if (SheetStockSessionProvider.stock(prepared, stock.id) != null)
        throw "Installed stock must leave the preparation target's ownership";
      prepared = null;
      simulation.step();
      if (stock.sheet.root != rootObject || SheetStockSessionProvider.stock(simulation, stock.id) != stock)
        throw "Desktop stepping must retain the installed stock and its native root";
      if (!simulation.reset() || stock.sheet.root != rootObject
        || SheetStockSessionProvider.stock(simulation, stock.id) != stock) {
        throw "Desktop reset must preserve the installed stock identity";
      }
      final view = simulation.capturePresentationSnapshot();
      if (view.sheets.length != 1 || view.sheets[0].id != stock.id
        || view.sheets[0].meshes.length != stock.sheet.physicalParts().length) {
        throw "Presentation must capture every physical sheet patch";
      }
      final capturedCount = view.sheets[0].meshes.length;
      final mesh = view.sheets[0].meshes[0];
      stock.presentSnapshot(SheetStockPresentation(stock.id, [mesh, mesh]));
      if (project.scene.runtimePartNodes(stock.id).length != 2)
        throw "Sheet presentation must upload every patch in a complete frame";
      stock.presentSnapshot(SheetStockPresentation(stock.id, [mesh]));
      if (project.scene.runtimePartNodes(stock.id).length != 1)
        throw "A patch-count change must retain unchanged geometry when replacing the viewport parts";
      stock.presentSnapshot(view.sheets[0]);
      if (project.scene.runtimePartNodes(stock.id).length != capturedCount)
        throw "A complete frame must restore all patches after skipped presentations";
      simulation.backgroundPacing = true;
      simulation.start();
      final until = Clock.unixTime() + 1.0;
      while (Clock.unixTime() < until) {
        simulation.pump();
        Clock.sleep(0.005);
      }
      simulation.stop();
      if (simulation.error != null) throw simulation.error;
      final played = simulation.capturePresentationSnapshot();
      if (played.simulationTime <= view.simulationTime || played.sheets.length != 1)
        throw "Background playback must advance physics and publish sheet geometry";
      if (view.sheets[0].meshes.length != capturedCount)
        throw "Background captures must not mutate an earlier presentation frame";
      if (SheetStockSessionProvider.stock(simulation, stock.id) != stock || stock.sheet.root != rootObject)
        throw "Background playback must retain the installed physical stock";
      simulation.clear();
      if (project.scene.runtimePartNodes(stock.id).length != 0)
        throw "Retiring stock must remove its captured runtime meshes";
      if (SheetStockSessionProvider.stock(simulation, stock.id) != null || simulation.isActive())
        throw "Desktop clear must retire the installed physical stock and world";
    } catch (error:Exception) {
      simulation.dispose();
      if (prepared != null && prepared.isActive()) prepared.dispose();
      project.dispose();
      throw error;
    }
    simulation.dispose();
    project.dispose();
    println("Prepared bending stock installation, stepping, reset and retirement passed");
  }
}
