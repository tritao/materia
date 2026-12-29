package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.material.sheetmetal.SheetDiagnosis;

/** Nominal straight seam in a wall frame; material cuts may interrupt it without moving the bend datum. */
class BendAttachment {
  public function new(public final identity:String, public final span:Segment) {
    if (identity == null || identity == "" || !span.isLine()) {
      throw SheetDiagnosis("sheet.bend-edge-mismatch",
        "A bend attachment needs an authored identity and a straight span");
    }
  }
  public static function fromOutline(outline:WallOutline, edge:WallEdge):BendAttachment {
    return BendAttachment(outline.identity(edge.loop, edge.segment), outline.segment(edge.loop, edge.segment));
  }
}
