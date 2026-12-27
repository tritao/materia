package codes.pt;

import archkit.FloorMeasure.FloorSpan;

private struct FloorEdge {
  public final vertical:Bool;
  public final at:Float;
  public final from:Float;
  public final to:Float;
}

/** The floor of one room between its finished walls and around its furniture. */
class ClearFloor {
  final parts:Array<FloorSpan>;
  final blocks:Array<FloorSpan>;
  final edges:Array<FloorEdge> = [];

  public function new(parts:Array<FloorSpan>, blocks:Array<FloorSpan>) {
    this.parts = parts;
    this.blocks = blocks;
    // Where two parts meet there is no wall.
    for (p in parts) {
      side(true, p.west, p.south, p.north, [for (q in parts) if (q.east == p.west) {from: q.south, to: q.north}]);
      side(true, p.east, p.south, p.north, [for (q in parts) if (q.west == p.east) {from: q.south, to: q.north}]);
      side(false, p.south, p.west, p.east, [for (q in parts) if (q.north == p.south) {from: q.west, to: q.east}]);
      side(false, p.north, p.west, p.east, [for (q in parts) if (q.south == p.north) {from: q.west, to: q.east}]);
    }
  }

  function side(vertical:Bool, at:Float, from:Float, to:Float, gaps:Array<{from:Float, to:Float}>):Void {
    gaps.sort((a, b) -> std.Comparison.compare(a.from, b.from));
    var cursor = from;
    for (g in gaps) {
      if (g.to > cursor && g.from < to) {
        if (g.from > cursor) edges.push(new FloorEdge(vertical, at, cursor, g.from));
        cursor = g.to;
      }
    }
    if (cursor < to) edges.push(new FloorEdge(vertical, at, cursor, to));
  }

  /**
    Whether a circle fits, with its centre within `reach` of `near` when given. It tries a coarse grid and every line that
    touches a wall or a piece of furniture, so it can miss a fit but never invent one.
   **/
  public function holds(diameter:Float, ?near:FloorSpan, reach:Float = 0):Bool {
    final r = diameter / 2;
    final xs:Array<Float> = [], ys:Array<Float> = [];
    for (e in edges) {
      for (at in [e.at - r, e.at + r])(e.vertical ? xs : ys).push(at);
    }
    for (b in blocks) {
      for (x in [b.west - r, b.east + r]) xs.push(x);
      for (y in [b.south - r, b.north + r]) ys.push(y);
    }
    for (p in parts) {
      for (i in 0...Math.ceil(p.width() / 100)) xs.push(p.west + i * 100);
      for (i in 0...Math.ceil(p.depth() / 100)) ys.push(p.south + i * 100);
    }
    for (x in xs) {
      for (y in ys) {
        if (near != null && distance(x, y, near.west, near.east, near.south, near.north) > reach) continue;
        if (clear(x, y, r)) return true;
      }
    }
    return false;
  }

  function clear(x:Float, y:Float, r:Float):Bool {
    if (!parts.exists(p -> x >= p.west && x <= p.east && y >= p.south && y <= p.north)) return false;
    final least = r - 0.01;
    for (e in edges) {
      final gap = e.vertical ? distance(x, y, e.at, e.at, e.from, e.to) : distance(x, y, e.from, e.to, e.at, e.at);
      if (gap < least) return false;
    }
    return !blocks.exists(b -> distance(x, y, b.west, b.east, b.south, b.north) < least);
  }

  static function distance(x:Float, y:Float, west:Float, east:Float, south:Float, north:Float):Float {
    final dx = Math.max(0, Math.max(west - x, x - east)), dy = Math.max(0, Math.max(south - y, y - north));
    return Math.sqrt(dx * dx + dy * dy);
  }
}
