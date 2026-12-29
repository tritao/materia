package materia.framing;

/** Alaço C5-1000 data sheet, 6 Dec 2024. Width is effective cover after side laps. */
struct PanelProduct {
  public final material:String;
  public final thickness:Int;
  public final kgM2:Float;
  /** Declared thermal resistance in m²K/W without surface films. */
  public final resistance:Float;
  public final cover:Int = 1000;
  public final longest:Int = 20000;
}

struct PanelCut {
  public final face:String;
  public final column:Int;
  public final course:Int;
  public final x:Float;
  public final start:Float;
  public final width:Float;
  public final length:Float;
  public final lap:Int;
  public final orderLength:Int;
}

/** Cassette-local X follows the eave and Y climbs the slope. No offcut reuse assumed. */
class RoofPanelLayout {
  public static function catalog():Array<PanelProduct> return [
    PanelProduct("Alaço C5-1000 PIR 60", 60, 11.21, 2.53),
    PanelProduct("Alaço C5-1000 PIR 80", 80, 12.00, 3.39),
    PanelProduct("Alaço C5-1000 PIR 100", 100, 12.77, 4.26)
  ];

  public final product:PanelProduct;
  public final pieces:Array<PanelCut> = [];
  public private(set) var ordered = 0.0;
  public private(set) var net = 0.0;
  public private(set) var endLaps = 0.0;
  public private(set) var sideSeams = 0.0;

  public function new(product:PanelProduct) this.product = product;

  public static function supports(unit:RoofCassette):Array<Float> {
    final rows = [for (e in unit.schedule) if (e.member.lattice && e.member.role == "top-track")
      e.member.component.offset];
    rows.sort((a, b) -> std.Comparison.compare(a, b));
    return rows;
  }

  /** Cover one slope. Rows are the upslope positions of the steel that can carry an end lap. */
  public function add(unit:RoofFace, rows:Array<Float>, limit:Int = 20000, lap:Int = 150):Result<Bool, String> {
    final spec = unit.roof.spec;
    final cover = spec.cassetteCover;
    if (cover == null || cover.layers.length != 1 || cover.layers[0].material != product.material
      || cover.thickness != product.thickness || unit.roof.openings.length > 0) {
      return Err("Panel needs an uninterrupted matching single-layer cover");
    }
    final cap = Math.min(limit, product.longest);
    if (cap <= lap || lap < 50 || lap > 250) return Err("Invalid panel length or end lap");
    if (Math.abs(spec.pitch) < (unit.width > cap ? 10 : 7)) return Err("Panel slope outside catalogue limits");
    final spans:Array<{start:Float, end:Float}> = [];
    var y = 0.0;
    while (y < unit.width) {
      var end = unit.width;
      if (end - y > cap) {
        // Put the lap centre over a chord. Never create an unsupported joint.
        end = y;
        for (row in rows) {
          if (row - lap / 2 > y && row + lap / 2 <= y + cap)
            end = row + lap / 2;
        }
        if (end == y) return Err("No support for panel lap on " + unit.id);
      }
      spans.push({start: y, end: end});
      if (end == unit.width) break;
      y = end - lap;
    }
    final columns = Math.ceil(unit.length / product.cover);
    for (i in 0...columns) {
      final x = i * product.cover;
      final width = Math.min(product.cover, unit.length - x);
      for (j in 0...spans.length) {
        final s = spans[j];
        final length = s.end - s.start;
        final order = Math.ceil(length - 1e-8);
        pieces.push(PanelCut(unit.id, i + 1, j + 1, x, s.start, width, length, j == 0 ? 0 : lap, order));
        ordered += product.cover * 1.0 * order / 1e6;
        if (j > 0) endLaps += width * lap / 1e6;
      }
    }
    net += unit.length * unit.width / 1e6;
    sideSeams += (columns - 1) * unit.width / 1000;
    return Ok(true);
  }

  public function csv():String {
    final lines =
      ["cassette,product,column,course,x_mm,upslope_mm,installed_width_mm,cut_length_mm,end_lap_mm,stock_width_mm,order_length_mm,order_kg"];
    function mm(x:Float):Float return x.roundTo(3);
    for (p in pieces) {
      final kg = product.kgM2 * product.cover * p.orderLength / 1e6;
      lines.push('${SteelFraming.quote(p.face)},${SteelFraming.quote(product.material)},${p.column},${p.course},${mm(p.x)},${mm(p.start)},${mm(p.width)},${mm(p.length)},${p.lap},${product.cover},${p.orderLength},${mm(kg)}');
    }
    return lines.join("\n") + "\n";
  }
}
