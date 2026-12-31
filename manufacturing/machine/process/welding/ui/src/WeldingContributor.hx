package materia.machine.welding.ui;

import materia.machine.process.welding.WeldContactSelection;
import materia.machine.sim.runtime.RuntimeSessionProviders;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;

/** Supplies MachineKit's weld contact selection as the cell's contact registration sequence. */
class WeldingContributor implements SimulationDomainContributor {
  public function new() {}

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, project:Null<SimulationProjectHost>):Void
    build.put(RuntimeSessionProviders.CONTACT_SEQUENCE,
      (job, planner, positions, toolOccurrence, toolMember, nominalRootWork) -> WeldContactSelection(job,
      planner, positions, toolOccurrence, toolMember).sequence(nominalRootWork));
}
