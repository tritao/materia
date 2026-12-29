package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;

/** An exact cut in one wall's developed coordinates, with an explicit authored purpose. */
class SheetDevelopedCut {
  public final origin:BoundaryOrigin;
  public function new(public final wall:Int, public final tool:WallOutline, public final owner:String,
      ?origin:BoundaryOrigin) {
    if (owner == null || owner == "") {
      throw SheetDiagnosis("sheet.cut-identity",
        "Developed cut requires an authored identity");
    }
    this.origin = origin ?? BoundaryOrigin.Cut(owner);
  }
}
