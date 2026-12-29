package materia.cad.parametric.features;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.TopologyFingerprint;

/**
  Where a constrained sketch lies: on a face of an earlier feature, found again after every recompute by its topological name
  (`support`, with the x direction, offset and flip that orient it), or on a fixed `plane` when it has no support (a detached sketch).
  An immutable record, so a placement change can be undone by putting the old one back.
 */
class ConstrainedSketchPlacement {
  /** The support face as last known; null when the sketch has no support. */
  public final face:Null<TopologyFingerprint>;
  /** The fixed plane of a detached sketch (also kept, unused, while attached). */
  public final plane:Plane;

  public function new(public final support:Null<Feature>, public final selection:Null<SelectionRecipe>,
      public final xDirection:Null<Vector>, public final offset:Float,
      public final flipped:Bool,
      face:Null<TopologyFingerprint>, plane:Plane) {
    this.face = face;
    this.plane = plane;
  }
}
