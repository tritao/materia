package app;

/** The desktop's background preparation must publish the same physical stock it built. */
class BendingPreparedStockTests {
  public static function main():Void {
    var root = Sys.getCwd();
    var generated = Sys.args().length > 0
      ? new ProjectArtifactLoader(PreparedSceneCaches.current()).load(sys.io.File.getBytes(Sys.args()[0]))
      : MateriaProjectRunner.loadProject(root + "/machinekit/examples/press-brake/materia.cell.project.json");
    run(root, generated);
  }

  public static function run(root:String, generated:GeneratedAssemblyScene):Void {
    var project = new ProjectDocumentSession(null, false);
    var simulation = new ApplicationSimulation(new robotkit.world.RobotWorld());
    var prepared:Null<ApplicationSimulation> = null;
    try {
      project.openGeneratedProject(generated, root + "/machinekit/examples/press-brake/materia.cell.project.json");
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      var job = new SimulationBuildJob(simulation, project.sensors, project.scene, project);
      while (!job.isFinished()) Sys.sleep(0.005);
      prepared = job.take();
      var stock = prepared.sheetStock("project:blank");
      if (stock == null) throw "Background preparation did not build the physical stock";
      var rootObject = stock.sheet.root;
      simulation.installPrepared(prepared, project.scene);
      if (simulation.sheetStock(stock.id) != stock)
        throw "Installing the background scene must retain its physical stock";
      if (prepared.sheetStock(stock.id) != null)
        throw "Installed stock must leave the preparation target's ownership";
      prepared = null;
      simulation.step();
      if (stock.sheet.root != rootObject || simulation.sheetStock(stock.id) != stock)
        throw "Desktop stepping must retain the installed stock and its native root";
      if (!simulation.reset() || stock.sheet.root != rootObject || simulation.sheetStock(stock.id) != stock)
        throw "Desktop reset must preserve the installed stock identity";
      simulation.clear();
      if (simulation.sheetStock(stock.id) != null || simulation.isActive())
        throw "Desktop clear must retire the installed physical stock and world";
    } catch (error:Dynamic) {
      simulation.dispose();
      if (prepared != null && prepared.isActive()) prepared.dispose();
      project.dispose();
      throw error;
    }
    simulation.dispose(); project.dispose();
    Sys.println("Prepared bending stock installation, stepping, reset and retirement passed");
  }
}
