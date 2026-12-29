import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.FlangeGeometry;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.ReliefGeometry;
import materia.cad.sheetmetal.ReliefType;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetProfile;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.WallOutlineEditor;
import materia.cad.sheetmetal.ir.BoundaryOrigin;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Boundary purpose follows exact material geometry, independently of authored naming and loop order. */
class SheetBoundaryOriginSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function key(origin:BoundaryOrigin):String {
    return switch (origin) {
      case Authored:
        "authored";
      case Cut(owner):
        "cut " + owner;
      case Relief(owner):
        "relief " + owner;
    };
  }
  static function count(outline:WallOutline, cut:Bool):Int {
    var result = 0;
    for (roles in outline.origins()) {
      for (origin in roles) {
        switch (origin) {
          case Cut(_):
            if (cut) result++;
          case Relief(_):
            if (!cut) result++;
          case Authored:
            {}
        }
      }
    }
    return result;
  }
  public static function run():Int {
    checks = 0;
    final stock = WallOutline.rectangle(40, 20);
    final tool = WallOutline([Segment.arc(Vec2(39, 10), 2, 0, 2 * Math.PI)]);
    final notch = OutlineBoolean.subtract(stock, tool, "notch");
    check(count(notch, true) > 0 && count(notch, false) == 0, "actual notch boundaries have typed cut purpose");
    for (roles in notch.origins()) {
      for (origin in roles) {
        switch (origin) {
          case Cut(owner):
            check(owner == "notch", "cut owner is authored data");
          case _:
            {}
        }
      }
    }
    final relief = ReliefGeometry.cut(stock, stock.segment(0, 1),
      {type: Rectangular, width: 1, depth: 2}, "flange");
    check(count(relief, false) > 0 && count(relief, true) == 0, "relief slots retain their explicit purpose");
    final roles = stock.origins();
    roles[0][1] = Cut("selected");
    check(key(stock.origin(0, 1)) == "authored", "origin access returns isolated arrays");
    final marked = WallOutline(stock.loops()[0], [], stock.identities(), roles);
    roles[0][1] = Authored;
    check(key(marked.origin(0, 1)) == "cut selected", "outline owns supplied origin arrays");
    final spanned = FlangeGeometry.span(marked, WallEdge(1), 2, 3);
    check(count(spanned.outline, true) == 3, "all authored-edge fragments retain cut purpose");
    check(count(WallOutlineEditor.offset(marked, WallEdge(1), 1), true) == 1,
      "supporting-edge edits retain purpose");
    final reflected = SheetProfile.transform(notch,
      Plane.XY(), Plane(Vector(), Vector.X(), Vector.Z().scale(-1)));
    final originals:Map<String, String> = [];
    final ids = notch.identities();
    for (i in 0...ids.length) {
      for (j in 0...ids[i].length) originals.set(ids[i][j], key(notch.origin(i, j)));
    }
    final reflectedIds = reflected.identities();
    for (i in 0...reflectedIds.length) {
      for (j in 0...reflectedIds[i].length) {
        check(originals.get(reflectedIds[i][j])
          == key(reflected.origin(i, j)),
          "normal reversal maps identities and purposes together");
      }
    }
    final sheetPart = SheetBuilder(SheetDemoParts.materialA());
    final sheet = sheetPart.sheet;
    sheetPart.wall(relief);
    check(count(FlatPattern.of(sheet).regions()[0], false) == count(relief, false),
      "developed drawing retains relief purpose");
    var adjacent = SheetProfile.transform(stock, Plane(Vector(40, 0), Vector.X(), Vector.Z()), Plane.XY());
    adjacent = WallOutline(adjacent.loops()[0], [], [["next:0", "next:1", "next:2", "next:3"]], adjacent.origins());
    final united = OutlineBoolean.union(notch, adjacent);
    check(united.length == 1 && count(united[0], true) > 0, "flat union retains visible cut boundaries");
    return checks;
  }
  static function main():Void {
    trace("Boundary origin smoke passed (" + run() + " assertions)");
  }
}
