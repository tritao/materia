package cadkit.parametric.features;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.TopologyFingerprint;

/**
  Where a constrained sketch lies: on a face of an earlier feature, found again after every recompute by its topological name
  (`support`, with the x direction, offset and flip that orient it), or on a fixed `plane` when it has no support (a detached sketch).
  An immutable record, so a placement change can be undone by putting the old one back.
 */
class ConstrainedSketchPlacement {
  public final support:Null<Feature>;
  public final selection:Null<SelectionRecipe>;
  public final xDirection:Null<Vector>;
  public final offset:Float;
  public final flipped:Bool;
  /** The support face as last known; null when the sketch has no support. */
  public final face:Null<TopologyFingerprint>;
  /** The fixed plane of a detached sketch (also kept, unused, while attached). */
  public final plane:Plane;

  public function new(support:Null<Feature>, selection:Null<SelectionRecipe>, xDirection:Null<Vector>, offset:Float,
      flipped:Bool,
      face:Null<TopologyFingerprint>, plane:Plane) {
    this.support = support;
    this.selection = selection;
    this.xDirection = xDirection;
    this.offset = offset;
    this.flipped = flipped;
    this.face = face;
    this.plane = plane;
  }
}
