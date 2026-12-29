package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;

/** Exact cut tool in developed bend coordinates, in millimetres, with an authored naming role. */
class BendCut {
  public final origin:BoundaryOrigin;
  public function new(public final region:WallOutline, public final owner:String, ?origin:BoundaryOrigin) {
    if (owner == null || owner == "") {
      throw SheetDiagnosis("sheet.cut-identity",
        "Bend cut requires an authored identity");
    }
    this.origin = origin ?? BoundaryOrigin.Cut(owner);
  }
}
