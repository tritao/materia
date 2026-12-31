package materia.sim.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import haxeon.ui.core.View;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;

/** What an extension shows in the Telemetry panel, under the frame plot. */
interface TelemetrySection {
  /** `frame` reads the frame shown now; views that change with it must read it inside their own scope. */
  public function build(simulation:SimulationControlSurface,
      frame:() -> Null<SimulationFrameSummary>):View;
}

/** Contributed to the simulation workbench, adds a section to its Telemetry panel. */
class TelemetrySectionCapability implements WorkbenchCapability {
  public function new(public final create:() -> TelemetrySection) {}
}
