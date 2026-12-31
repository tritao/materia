package materia.cadbridge.robot;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.ProcurementIntent;

/** Laser-sheet emitter: +X central ray and +Z sheet normal at its window. */
class LaserLineProjector extends MachineComponent {
  public function new() {
    super("LASER-LINE-PROJECTOR", "Laser sheet projector", "aluminium 6061", true);
    addFacet(ProcurementIntent(Buy(null, null, null)));
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("emitter", Mount, AssemblyFrames.identity());
    declareMass(LaserLineProfiler.MASS,
      Vector(-LaserLineProfiler.LENGTH / 2, LaserLineProfiler.WIDTH / 2 - LaserLineProfiler.WINDOW_INSET, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return LaserLineProfiler.housing();
}
