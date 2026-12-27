package terrainkit;

import terrainkit.Grading.Patch;
import terrainkit.Grading.Surface;
import terrainkit.Terrain.Vertex;

/** A convex volume between two affine surfaces. Channel zero denotes a non-channel volume.
    Polygon vertices retain survey Z for affine interpolation on the original facet. */
class ChannelVolume {
  public final channel:Int;
  public final poly:Array<Vertex>;
  final low:Surface;
  final high:Surface;

  internal function new(channel:Int, poly:Array<Vertex>, low:Surface, high:Surface) {
    this.channel = channel;
    this.poly = poly;
    this.low = low;
    this.high = high;
  }

  public function area():Float {
    final a = poly[0];
    var twice = 0.0;
    for (i in 2...poly.length) {
      final b = poly[i - 1], c = poly[i];
      twice += (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    }
    return twice / 2;
  }

  internal function volume():Float {
    final a = poly[0];
    var total = 0.0;
    for (i in 2...poly.length) {
      final b = poly[i - 1], c = poly[i];
      final twice = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      final depths = (high.value(a) - low.value(a)) + (high.value(b) - low.value(b)) + (high.value(c) - low.value(c));
      if (twice > 0.000002) total += twice * Math.max(0, depths) / 6e9;
    }
    return total;
  }

  internal function expose(cell:Array<Vertex>, out:Array<Array<Vertex>>):Void {
    if (cell.exists(p -> p.z > high.value(p) + 1e-6))
      out.push(Patch.half(cell, new Surface(0, 0, 0, true), high));
  }

  internal function buried(cell:Array<Vertex>, grade:Surface):Float {
    final caps:Array<Patch> = [];
    new Patch(cell, grade).select(high, true, caps);
    var total = 0.0;
    for (cap in caps) total += new ChannelVolume(0, cap.poly, low, cap.plane).volume();
    return total;
  }

  public function centre():Vertex {
    var x = 0.0, y = 0.0, z = 0.0;
    for (p in poly) {
      x += p.x;
      y += p.y;
      z += (low.value(p) + high.value(p)) / 2;
    }
    return new Vertex(x / poly.length, y / poly.length, z / poly.length);
  }

  /** Intersect a footprint or a finite prism. Split at height changes so
      every resulting top and bottom remains planar for transverse sections. */
  public function intersect(shape:GradeFootprint, ?bottom:Float, ?top:Float):Array<ChannelVolume> {
    return intersectPlanes(shape, bottom == null ? null : new Surface(0, 0, bottom),
      top == null ? null : new Surface(0, 0, top));
  }

  public function intersectBase(panel:ChannelVolume):Array<ChannelVolume>
    return intersectPlanes(new GradeFootprint([panel.poly]), panel.low, panel.high);

  function intersectPlanes(shape:GradeFootprint, bottom:Null<Surface>, top:Null<Surface>):Array<ChannelVolume> {
    final result:Array<ChannelVolume> = [];
    if (!poly.exists(p -> p.x > shape.west) || !poly.exists(p -> p.y > shape.south)) return result;
    for (cell in shape.split(poly)) {
      if (shape.region(cell) != -1) continue;
      final floors:Array<Patch> = [];
      if (bottom == null) floors.push(new Patch(cell, low));
      else new Patch(cell, low).select(bottom, false, floors);
      for (floor in floors) {
        final caps:Array<Patch> = [];
        if (top == null) caps.push(new Patch(floor.poly, high));
        else new Patch(floor.poly, high).select(top, true, caps);
        for (cap in caps) {
          if (!cap.poly.exists(p -> cap.plane.value(p) - floor.plane.value(p) > 1e-6)) continue;
          final piece = Patch.half(cap.poly, cap.plane, floor.plane);
          final overlap = new ChannelVolume(channel, piece, floor.plane, cap.plane);
          if (piece.length >= 3 && overlap.area() > 1e-6) result.push(overlap);
        }
      }
    }
    return result;
  }

  /** Vertical slice in model coordinates. A shared edge belongs to one side. */
  public function section(alongX:Bool, at:Float):Array<Vertex> {
    final hits:Array<Vertex> = [];
    var a = poly[poly.length - 1];
    for (b in poly) {
      final u = alongX ? a.y : a.x, v = alongX ? b.y : b.x;
      if ((u <= at) != (v <= at)) {
        final t = (at - u) / (v - u);
        hits.push(new Vertex(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z)));
      }
      a = b;
    }
    if (hits.length != 2) return [];
    final p = hits[0], q = hits[1];
    if (Math.abs(p.x - q.x) + Math.abs(p.y - q.y) < 1e-6
      || Math.max(high.value(p) - low.value(p), high.value(q) - low.value(q)) < 1e-6) {
      return [];
    }
    return [
      new Vertex(p.x, p.y, low.value(p)),
      new Vertex(q.x, q.y, low.value(q)),
      new Vertex(q.x, q.y, high.value(q)),
      new Vertex(p.x, p.y, high.value(p))
    ];
  }
}
