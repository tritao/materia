package cadkit.sheetmetal;

import materia.sheetmetal.BoundaryOrigin;
import materialkit.sheetmetal.SheetDiagnosis;

/** Exact cut tool in developed bend coordinates, in millimetres, with an authored naming role. */
class BendCut {
  public final region:WallOutline;
  public final owner:String;
  public final origin:BoundaryOrigin;
  public function new(region:WallOutline, owner:String, ?origin:BoundaryOrigin) {
    if (owner == null || owner.length == 0) throw new SheetDiagnosis("sheet.cut-identity",
      "Bend cut requires an authored identity");
    this.region = region;
    this.owner = owner;
    this.origin = origin == null ? BoundaryOrigin.Cut(owner) : origin;
  }
}
