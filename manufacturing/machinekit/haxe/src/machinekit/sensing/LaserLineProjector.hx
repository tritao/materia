package machinekit.sensing;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Laser-sheet emitter: +X central ray and +Z sheet normal at its window. */
class LaserLineProjector extends MachineComponent {
  public function new() {
    super("LASER-LINE-PROJECTOR", "Laser sheet projector", "aluminium 6061", true);
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("emitter", Mount, AssemblyFrames.identity());
    declareMass(LaserLineProfiler.MASS,
      new Vector(-LaserLineProfiler.LENGTH / 2, LaserLineProfiler.WIDTH / 2 - LaserLineProfiler.WINDOW_INSET, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return LaserLineProfiler.housing();
}
