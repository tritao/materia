package materia.machine.sim.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.PlaybackRuntime.GeometryPreview;

/** How a process previews its program's geometry, contributed to the `simulation` workbench. */
class GeometryPreviewCapability implements WorkbenchCapability {
  public function new(public final open:(SimulationProjectHost, SimulationSceneHost, Float) -> GeometryPreview) {}
}
