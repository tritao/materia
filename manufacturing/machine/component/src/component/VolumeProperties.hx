package materia.machine.component;

import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;

/** Volume in mm³, centroid in mm, and centroidal inertia at unit density (mm⁵) of a solid in its own frame. */
class VolumeProperties {

  public function new(public final volume:Float, public final centre:Vector, public final inertia:InertiaTensor) {
    if (!Math.isFinite(volume) || volume <= 0) throw "Volume properties need a positive volume";
  }
}
