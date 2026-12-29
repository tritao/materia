package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** One wall and seam attachment side of a sheet bend. */
typedef BendSide = {
  wall:Int,
  edge:BendAttachment
}

/** A permanent connection between two nominal straight wall seams, with angle in radians. */
class Bend {
  public final wallA:Int;
  public final edgeA:BendAttachment;
  public final wallB:Int;
  public final edgeB:BendAttachment;
  final cuts:Array<BendCut>;

  public function new(public final id:Int,
      sideA:BendSide,
      sideB:BendSide,
      public final angle:Float,
      public final radius:Float,
      ?cuts:ReadonlyArray<BendCut>) {
    this.wallA = sideA.wall;
    this.edgeA = sideA.edge;
    this.wallB = sideB.wall;
    this.edgeB = sideB.edge;
    this.cuts = cuts?.copy() ?? [];
  }
  public function cutTools():ReadonlyArray<BendCut> {
    return cuts;
  }
  public function hasCuts():Bool {
    return cuts.length > 0;
  }
  /** Material regions derive from current allowance and authored cuts on every evaluation. */
  public function developedRegion(allowance:Float):WallOutline {
    if (!Math.isFinite(allowance) || allowance <= 0) {
      throw SheetDiagnosis("sheet.zero-bend-allowance",
        "Bend material needs positive developed length",
        ["bend:" + id]);
    }
    final width = edgeA.span.length();
    return WallOutline(WallOutline.rectangle(allowance, width).loops()[0],
      [],
      [["bend:" + id + ":end:0", "bend:" + id + ":join:b", "bend:" + id + ":end:1", "bend:" + id + ":join:a"]]);
  }
  public function materialRegions(allowance:Float):Array<WallOutline> {
    var regions = [developedRegion(allowance)];
    for (cut in cuts) {
      final next:Array<WallOutline> = [];
      for (region in regions) {
        for (part in OutlineBoolean.regions(region,
          cut.region, cut.owner, cut.origin)) {
          next.push(part);
        }
      }
      regions = next;
    }
    return regions;
  }
}
