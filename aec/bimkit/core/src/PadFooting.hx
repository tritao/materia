package bimkit.core;

import bimkit.core.StripFoundation.StripRect;

struct PadSpec {
  public final width:Int = 0;
  public final depth:Int = 0;
  public final thickness:Int = 400;
  public final pedestal:Int = 0;
  public final slab:Int = 0;
}

/** A concrete prism. For clipped pads the bounds enclose a convex CCW path. */
struct ConcreteBox {
  public final west:Float;
  public final south:Float;
  public final bottom:Float;
  public final east:Float;
  public final north:Float;
  public final top:Float;

  public final path:Null<Array<PolygonRoom.Corner>> = null;

  public function volume():Float
    return (path == null ? (east - west) * (north - south) : PolygonRoom.area(path)) * (top - bottom);

  public function contains(x:Float, y:Float, margin:Float):Bool {
    if (x < west + margin || x > east - margin || y < south + margin || y > north - margin) return false;
    if (path != null) {
      var a = path[path.length - 1];
      for (b in path) {
        final dx = b.x - a.x, dy = b.y - a.y;
        if (dx * (y - a.y) - dy * (x - a.x) < margin * Math.sqrt(dx * dx + dy * dy)) return false;
        a = b;
      }
    }
    return true;
  }

  public function subtract(b:ConcreteBox, out:Array<ConcreteBox>):Void {
    final x = Math.max(west, b.west), y = Math.max(south, b.south), z = Math.max(bottom, b.bottom);
    final r = Math.min(east, b.east), n = Math.min(north, b.north), h = Math.min(top, b.top);
    if (x >= r || y >= n || z >= h) {
      out.push(this);
      return;
    }
    if (bottom < z) out.push(new ConcreteBox(west, south, bottom, east, north, z));
    if (h < top) out.push(new ConcreteBox(west, south, h, east, north, top));
    if (west < x) out.push(new ConcreteBox(west, south, z, x, north, h));
    if (r < east) out.push(new ConcreteBox(r, south, z, east, north, h));
    if (south < y) out.push(new ConcreteBox(x, south, z, r, y, h));
    if (n < north) out.push(new ConcreteBox(x, n, z, r, north, h));
  }
}

class PadFooting {
  public final id:String;
  public final column:Column;
  public final footprint:StripRect;
  public final bottom:Float;
  public final parts:Array<ConcreteBox>;

  function new(c:Column, base:ConcreteBox, parts:Array<ConcreteBox>) {
    column = c;
    id = c.id + ":derived:pad";
    footprint = new StripRect(base.west, base.south, base.east, base.north);
    bottom = base.bottom;
    this.parts = parts;
  }

  public function volume():Float {
    var total = 0.0;
    for (p in parts) total += p.volume();
    return total;
  }

  public function key():String {
    final values:Array<Float> = [];
    for (p in parts) {
      for (v in [p.west, p.south, p.bottom, p.east, p.north, p.top, p.path?.length ?? 0]) values.push(v);
      if (p.path != null) {
        for (v in p.path) {
          values.push(v.x);
          values.push(v.y);
        }
      }
    }
    return "pad:" + values.join("/");
  }

  /** Strips retain their full volume. At pad intersections, the first column
      owns the overlap. Clip in three dimensions so deeper bases stay intact. */
  public static function resolve(level:Storey, columns:Array<Column>,
      strip:Null<StripFoundation>):Result<Array<PadFooting>, String> {
    final pads:Array<PadFooting> = [];
    final occupied:Array<ConcreteBox> = [];
    if (strip != null) {
      for (p in strip.boxes) occupied.push(p);
    }
    final shape = strip?.polygonFootprint();
    for (c in columns) {
      final s = c.pad;
      if (s == null) continue;
      if (c.base != level.id) return Err('Pad footing #${c.id} needs a column on the lowest level');
      final w = s.width == 0 ? c.width + 900.0 : s.width * 1.0;
      final d = s.depth == 0 ? c.depth + 900.0 : s.depth * 1.0;
      final margin = s.pedestal > 0 ? 150.0 : 0.0;
      final top = c.bottom - 1.0 * s.slab;
      final seat = top - s.pedestal;
      if (w < c.width + margin || d < c.depth + margin)
        return Err('Pad must cover column and pedestal #${c.id}');
      if (s.pedestal < 0 || s.slab < 0 || s.thickness <= 0 || seat - s.thickness < -2147483648.0
        || c.x - w / 2 < -2147483648.0 || c.x + w / 2 > 2147483647.0 || c.y - d / 2 < -2147483648.0
        || c.y + d / 2 > 2147483647.0) {
        return Err('Invalid footing dimensions #${c.id}');
      }
      final base = new ConcreteBox(c.x - w / 2, c.y - d / 2, seat - s.thickness, c.x + w / 2, c.y + d / 2, seat);
      final gross = [base];
      if (s.pedestal > 0) {
        gross.push(new ConcreteBox(c.left() - 75, c.south() - 75, seat,
          c.left() + c.width + 75, c.south() + c.depth + 75, top));
      }
      var parts = gross;
      for (other in occupied) {
        if (other.east <= base.west || other.west >= base.east || other.north <= base.south
          || other.south >= base.north) {
          continue;
        }
        final next:Array<ConcreteBox> = [];
        for (box in parts) box.subtract(other, next);
        parts = next;
      }
      for (box in gross) occupied.push(box);
      // Finish all box subtraction before cutting the angled faces.
      if (strip != null && shape != null) {
        final clipped:Array<ConcreteBox> = [];
        for (box in parts) strip.clipPad(box, shape, clipped);
        parts = clipped;
      }
      if (parts.length > 0) pads.push(new PadFooting(c, base, parts));
    }
    return Ok(pads);
  }
}
