import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockComponent;
import materia.stock.StockComponents;
import materia.stock.StockGrid;
import materia.stock.StockInterval;
import materia.stock.StockLattice;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

class StockComponentsChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw 'Stock components: $label';
  }
  static function interval(lo:Float, hi:Float):StockInterval return StockInterval(lo,
    hi,
    -1,
    -1,
    [0, 0, -1],
    [0, 0, 1]);
  static function scan(rows:Array<Array<Array<StockInterval>>>):Array<StockComponent> {
    final grid = StockGrid(Z, 0.5, 0.5, 1, rows[0].length, rows.length);
    return StockComponents.fromRows(grid, j -> rows[j]);
  }
  static function synthetic():Void {
    final full = [interval(0, 1)];
    final empty:Array<StockInterval> = [];
    final diagonal = scan([[full, empty], [empty, full]]);
    check(diagonal.length == 2, "diagonal point contact is disconnected");
    check(diagonal[0].seedRay == 0 && diagonal[1].seedRay == 3, "deterministic component order");
    check(scan([[full, [interval(0, 0.0005)], full]]).length == 1, "thin onion skin retains connectivity");
    check(scan([[full, empty, full]]).length == 2, "through kerf separates the piece");
    final layers = scan([[[interval(0, 1), interval(2, 3)]]]);
    check(layers.length == 2 && layers[0].supportArea == 1 && layers[1].supportArea == 0,
      "floating layers receive no support footprint");
    final bridge = scan([[[interval(0, 1), interval(2, 3)], [interval(0, 3)]]]);
    check(bridge.length == 1 && bridge[0].volume == 5 && bridge[0].supportArea == 2,
      "neighbouring full-height material joins both layers");
    check(scan([[[interval(0, 1), interval(1, 2)]]]).length == 1, "vertically shared material faces connect");
    final grid = StockGrid(Z, 0.5, 0.5, 1, 3, 1);
    final regional = StockComponents.fromRows(grid, j -> [full, full, full], 0, 1e-12, 2, (x, y) -> x < 1.5 ? 0 : 1);
    check(regional.length == 1 && regional[0].supportByRegion[0] == 1 && regional[0].supportByRegion[1] == 2,
      "support area partitions without counting empty footprint");
    var invalid = false;
    try {
      scan([[[interval(0, 2), interval(1, 3)]]]);
    } catch (_:Exception) {
      invalid = true;
    }
    check(invalid, "overlapping intervals are rejected");
  }
  public static function contour(stock:Stock, bottom:Float):Void {
    final tool = Tool(3, 0.06, 0.006, null, 0.04, 0.06);
    final xy = [[0.047, 0.047], [0.103, 0.047], [0.103, 0.103], [0.047, 0.103], [0.047, 0.047]];
    final moves:Array<CutMove> = [];
    for (i in 0...4) {
      moves.push(CutMove(tool,
        Path(Line(Vec3(xy[i][0], xy[i][1], bottom), Vec3(xy[i + 1][0], xy[i + 1][1], bottom))),
        Cut,
        i,
        Provenance(40 + i, 1, 1)));
    }
    stock.cut(moves);
  }
  static function native():Void {
    final lattice = StockLattice.coveringZ(0, 0, 0, 0.4, 0.4, 0.018, 0.001);
    final stock = Stock.box(lattice, 0, 0, 0, 0.4, 0.4, 0.018);
    stock.setThreads(1);
    final snapshot = stock.snapshot();
    defer {
      stock.dispose();
      snapshot.dispose();
    }
    check(StockComponents.measure(stock).length == 1, "native initial sheet is connected");
    contour(stock, -0.001);
    final parts = StockComponents.measure(stock);
    check(parts.length == 2, "native 50 mm through-cut part separates");
    parts.sort((a, b) -> a.supportArea < b.supportArea ? -1 : 1);
    check(Math.abs(parts[0].supportArea - 0.0025) < 1e-9, "native part has a 50 x 50 mm support footprint");
    var volume = 0.0;
    for (part in parts) volume += part.volume;
    check(Math.abs(volume - stock.volume()) < 1e-11, "component volumes conserve the native stock volume");
    final repeat = StockComponents.measure(stock);
    check(repeat[0].seedRay < repeat[1].seedRay, "repeat scan has stable seed order");
    stock.restore(snapshot);
    check(StockComponents.measure(stock).length == 1, "restored snapshot restores connectivity");
    contour(stock, 0.0005);
    check(StockComponents.measure(stock).length == 1, "native 0.5 mm onion skin retains the part");
  }
  public static function main():Void {
    synthetic();
    if (!std.process.Environment.arguments().contains("--synthetic-only")) native();
    println('Stock components: $assertions assertions passed');
  }
}
