package framingkit;

import framingkit.WallSheathing.SheathingPiece;

/** Rectangular purchasing blanks. Retain the source mark for trimming gables. */
struct WallBoardBlank {
  public final mark:String;
  public final width:Float;
  public final height:Float;
  public final net:Float;

  public static function fromPiece(mark:String, p:SheathingPiece):WallBoardBlank {
    final c = p.component;
    // Reveals turn through the wall core. A head or sill runs along the opening.
    final horizontal = p.face == "opening" && (c.id.contains("/head") || c.id.contains("/sill"));
    final across = p.face == "opening" || p.face == "cap" || p.face == "wrap-return";
    return new WallBoardBlank(mark, across ? c.depth : c.width, horizontal ? c.width : c.height, p.area());
  }
}

struct BoardSlot {
  public final sheet:Int;
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final height:Float;
}

struct BoardPlacement {
  public final blank:WallBoardBlank;
  public final sheet:Int;
  public final x:Float;
  public final y:Float;
}

/** Fixed orientation, two guillotine cuts per placement. No sharing between products. */
class WallBoardLayout {
  public final cuts:Array<BoardPlacement> = [];
  public final used:Array<Float> = [];
  public final width:Float;
  public final length:Float;

  public function stockLength(sheet:Int, short:Float):Float
    return used[sheet] <= short + 1e-6 ? short : length;

  function totalLength(short:Float):Float {
    var sum = 0.0;
    for (i in 0...used.length) sum += stockLength(i, short);
    return sum;
  }

  public function new(width:Float, length:Float) {
    this.width = width;
    this.length = length;
  }

  public static function pack(parts:Array<WallBoardBlank>, width:Float, length:Float,
      gap:Float):Result<WallBoardLayout, String> {
    if (!width.isFinite() || !length.isFinite() || !gap.isFinite() || width <= 0 || length <= 0 || gap < 0)
      return Err("Invalid sheet dimensions or cutting gap");
    return arrange(parts, width, length, gap, 0);
  }

  /** Minimise purchased area at equal rates per m². Try several strip orders. */
  public static function mixed(parts:Array<WallBoardBlank>, width:Float, short:Float, length:Float,
      gap:Float):Result<WallBoardLayout, String> {
    if (!short.isFinite() || short <= 0 || short > length) return Err("Invalid short sheet length");
    var best = try pack(parts, width, length, gap);
    for (order in 1...6) {
      final candidate = try arrange(parts, width, length, gap, order);
      final delta = candidate.totalLength(short) - best.totalLength(short);
      if (delta < 0 || (delta == 0 && candidate.used.length < best.used.length)) best = candidate;
    }
    return Ok(best);
  }

  static function arrange(parts:Array<WallBoardBlank>, width:Float, length:Float, gap:Float,
      order:Int):Result<WallBoardLayout, String> {
    final layout = new WallBoardLayout(width, length);
    final slots:Array<BoardSlot> = [];
    final ordered = parts.copy();
    function rank(p:WallBoardBlank):Float return switch (order % 3) {
      case 0: p.width;
      case 1: p.height;
      default: p.width * p.height;
    }
    ordered.sort((a, b) -> rank(a) != rank(b) ? std.Comparison.compare(rank(b), rank(a))
      : a.width != b.width ? std.Comparison.compare(b.width, a.width)
      : a.height != b.height ? std.Comparison.compare(b.height, a.height) : std.Comparison.compare(a.mark, b.mark));
    for (p in ordered) {
      if (!p.width.isFinite() || !p.height.isFinite() || p.width <= 0 || p.height <= 0
        || p.width > width + 1e-6 || p.height > length + 1e-6)
        return Err("Check sheet size for " + p.mark + " " + p.width + " x " + p.height);
      var best = -1;
      for (i in 0...slots.length) {
        final s = slots[i];
        if (p.width > s.width + 1e-6 || p.height > s.height + 1e-6) continue;
        if (best < 0 || s.width * s.height < slots[best].width * slots[best].height) best = i;
      }
      if (best < 0) {
        best = slots.length;
        slots.push(new BoardSlot(layout.used.length, 0, 0, width, length));
        layout.used.push(0);
      }
      final s = slots.splice(best, 1)[0];
      layout.cuts.push(new BoardPlacement(p, s.sheet, s.x, s.y));
      layout.used[s.sheet] = Math.max(layout.used[s.sheet], s.y + p.height);
      final dx = p.width + gap, dy = p.height + gap;
      if (s.height > dy) slots.push(new BoardSlot(s.sheet, s.x, s.y + dy, order < 3 ? s.width : p.width,
        s.height - dy));
      if (s.width > dx) slots.push(new BoardSlot(s.sheet, s.x + dx, s.y, s.width - dx,
        order < 3 ? p.height : s.height));
    }
    return Ok(layout);
  }
}
