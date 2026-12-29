package materia.machine.welding;

import materia.cad.modeling.Vector;
import materia.machine.welding.WeldProbeGeometry.WeldProbeFace;
import materia.machine.welding.WeldProbeParkingBounds.WeldProbeRegionBounds;

/** Search-ray intersection bounds in the CAD model's length unit, for the current probe placement. */
interface WeldProbeUncertainty {
  public function region(face:WeldProbeFace, point:Vector):WeldProbeRegionBounds;
}

/** Bind observed uncertainty without making CAD geometry depend on a runtime registration implementation. */
class WeldProbeObservedBounds implements WeldProbeUncertainty {
  public function new(final bounds:(WeldProbeFace, Vector) -> WeldProbeRegionBounds) {
    if (bounds == null) throw "Observed probe uncertainty needs a region provider";
  }
  public function region(face:WeldProbeFace, point:Vector):WeldProbeRegionBounds return bounds(face, point);
}
