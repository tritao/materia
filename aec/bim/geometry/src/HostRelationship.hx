package materia.bim.geometry;

import materia.cad.parametric.ElementId;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.Placement;

/** Saved pre-hosting placement and depth used when unhosting an opening. */
typedef UnhostState = {
  ?placement:Placement,
  ?parent:ElementReference,
  ?depth:Float
}

/** Authoritative authored coordinates for one opening on one wall baseline. */
class HostRelationship {
  public final unhostPlacement:Placement;
  public final unhostParent:Null<ElementReference>;
  public final unhostDepth:Null<Float>;

  public function new(public final openingId:ElementId,
      public final wallId:ElementId,
      public final along:Float,
      public final sill:Float,
      public final outputName:String = "opening",
      ?unhost:UnhostState) {
    this.unhostPlacement = unhost?.placement ?? Placement.identity();
    this.unhostParent = unhost?.parent;
    this.unhostDepth = unhost?.depth;
  }
}
