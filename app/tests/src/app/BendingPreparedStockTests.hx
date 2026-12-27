package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.MateriaProjectRunner;
import app.project.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import app.simulation.SheetStockPresentation;
import app.simulation.SheetStockSessionProvider;
import app.simulation.SimulationBuildJob;
import projectkit.scene.PreparedSceneCaches;
import std.fs.Files;
import std.process.Environment;
import std.time.Clock;

/** The desktop's background preparation must publish the same physical stock it built. */
class BendingPreparedStockTests {
  public static function main():Void {
    var root = Files.workingDirectory().toString();
    var args = Environment.arguments();
    var generated = args.length > 0
      ? new ProjectArtifactLoader(PreparedSceneCaches.current()).load(Files.read(args[0]).unwrap())
      : MateriaProjectRunner.loadProject(root
      + "/manufacturing/machinekit/examples/press-brake/materia.cell.project.hxon");
    run(root, generated);
  }

  public static function run(root:String, generated:GeneratedAssemblyScene):Void {
    var project = new ProjectDocumentSession(false);
    var simulation = new ApplicationSimulation(new robotkit.world.RobotWorld());
    var prepared:Null<ApplicationSimulation> = null;
    try {
      project.openGeneratedProject(generated,
        root + "/manufacturing/machinekit/examples/press-brake/materia.cell.project.hxon");
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      var job = new SimulationBuildJob(simulation, project.sensors, project.scene, project);
      while (!job.isFinished()) Clock.sleep(0.005);
      prepared = job.take();
      var stock = SheetStockSessionProvider.stock(prepared, "project:blank");
      if (stock == null) throw "Background preparation did not build the physical stock";
      var rootObject = stock.sheet.root;
      simulation.installPrepared(prepared, project.scene);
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
      var view = simulation.capturePresentationSnapshot();
      if (view.sheets.length != 1 || view.sheets[0].id != stock.id
        || view.sheets[0].meshes.length != stock.sheet.physicalParts().length) {
        throw "Presentation must capture every physical sheet patch";
      }
      var capturedCount = view.sheets[0].meshes.length;
      var mesh = view.sheets[0].meshes[0];
      stock.presentSnapshot(new SheetStockPresentation(stock.id, [mesh, mesh]));
      if (project.scene.runtimePartNodes(stock.id).length != 2)
        throw "Sheet presentation must upload every patch in a complete frame";
      stock.presentSnapshot(new SheetStockPresentation(stock.id, [mesh]));
      if (project.scene.runtimePartNodes(stock.id).length != 1)
        throw "A patch-count change must retain unchanged geometry when replacing the viewport parts";
      stock.presentSnapshot(view.sheets[0]);
      if (project.scene.runtimePartNodes(stock.id).length != capturedCount)
        throw "A complete frame must restore all patches after skipped presentations";
      simulation.backgroundPacing = true;
      simulation.start();
      var until = Clock.unixTime() + 1.0;
      while (Clock.unixTime() < until) {
        simulation.pump();
        Clock.sleep(0.005);
      }
      simulation.stop();
      if (simulation.error != null) throw simulation.error;
      var played = simulation.capturePresentationSnapshot();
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
