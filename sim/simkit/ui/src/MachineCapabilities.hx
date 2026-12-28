package simkit.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import simkit.ui.MachineControlPanel.MachineControlExtension;
import simkit.ui.MachineControlPanel.MachineGuardSection;
import simkit.ui.SimulationControlSurface.MachineProcessReport;

/** Contributed to the simulation workbench, adds a machine's own controls to each host's `MachineControlPanel`. */
class MachineControlCapability implements WorkbenchCapability {
  public function new(public final create:() -> MachineControlExtension) {}
}

/** Contributed to the simulation workbench, sets the guard section of each host's `MachineControlPanel`. */
class MachineGuardCapability implements WorkbenchCapability {
  public function new(public final create:() -> MachineGuardSection) {}
}

/** Contributed to the CNC workbench, adds a process report to each host's CNC panel. */
class ProcessReportCapability implements WorkbenchCapability {
  public function new(public final create:() -> MachineProcessReport) {}
}
