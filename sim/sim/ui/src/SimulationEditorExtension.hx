package materia.sim.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;

/** Running machines, robots, and missions: the `simulation` workbench and the robot launch options. */
class SimulationEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.ui", displayName: "Simulation");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("simulation",
    contributed -> SimulationWorkbench.create(contributed))
    .withLaunchContributor(RobotLaunchContributor())
    .withDocumentLifecycle(() -> SensorDocumentLifecycle());
}
