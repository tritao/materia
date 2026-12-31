package materia.machine.sim.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import materia.machine.sim.ui.MachineControlPanel.MachineControlExtension;
import materia.machine.sim.ui.MachineControlPanel.MachineGuardSection;
import materia.machine.sim.ui.MachineSimulationSurface.MachineProcessReport;
import materia.process.session.MissionProcessSkill.MissionProcessSkillContributor;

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

/** Contributed to the simulation workbench, supplies process-specific labels for mission steps. */
class MissionStepLabelCapability implements WorkbenchCapability {
  public function new(public final contributor:MissionProcessSkillContributor) {}
}
