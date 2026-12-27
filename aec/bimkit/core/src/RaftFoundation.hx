package bimkit.core;

import bimkit.core.PadFooting.ConcreteBox;
import bimkit.core.StripFoundation.StripRect;

struct RaftSpec {
  public final level:String;
  public final thickness:Int;
  public final projection:Int = 200;
  public final edgeWidth:Int = 600;
  public final edgeDrop:Int = 300;
  public final slab:Int = 0;
  /** Raft face left showing above finished ground where no survey sets the level. */
  public final exposure:Int = 0;
}

/** A continuous mat below the floor, with a downstand around exposed edges.
    Both courses use disjoint plan rectangles, including around courtyards. */
class RaftFoundation {
  public final id:String;
  public final spec:RaftSpec;
  public final top:Float;
  public final bottom:Float;
  public final footprint:Array<StripRect>;
  public final edges:Array<StripRect>;
  public final parts:Array<ConcreteBox> = [];
  public final polygon:Null<PolygonMat>;
  public final area:Float;
  public final edgeArea:Float;

  function new(spec:RaftSpec, top:Float, footprint:Array<StripRect>, edges:Array<StripRect>, ?polygon:PolygonMat) {
    this.polygon = polygon;
    this.spec = spec;
    this.top = top;
    this.footprint = footprint;
    this.edges = edges;
    id = spec.level + ":derived:raft";
    final seat = top - spec.thickness;
    bottom = seat - spec.edgeDrop;
    function course(rects:Array<StripRect>, low:Float, high:Float):Float {
      var total = 0.0;
      for (r in rects) {
        total += (r.east - r.west) * (r.north - r.south);
        parts.push(new ConcreteBox(r.west, r.south, low, r.east, r.north, high));
      }
      return total;
    }
    area = polygon == null ? course(footprint, seat, top) : PolygonMat.pour(polygon.deck, seat, top, parts);
    edgeArea = (polygon == null
      || polygon.rim == null) ? course(edges, bottom, seat) : PolygonMat.pour(polygon.rim, bottom, seat, parts);
  }

  public function volume():Float return area * spec.thickness + edgeArea * spec.edgeDrop;

  public function key():String {
    final values:Array<Float> = [];
    for (p in parts) {
      for (v in [p.west, p.south, p.bottom, p.east, p.north, p.top]) values.push(v);
    }
    for (p in parts) {
      if (p.path != null) {
        for (v in p.path) {
          values.push(v.x);
          values.push(v.y);
        }
      }
    }
    return "raft:" + values.join("/");
  }

  public static function resolve(level:Storey, spec:RaftSpec):Result<RaftFoundation, String> {
    final top = level.elevation - 1.0 * spec.slab;
    if (spec.level != level.id || spec.slab < 0 || spec.thickness <= 0 || spec.projection < 0
      || spec.edgeWidth < 0 || spec.edgeDrop < 0 || (spec.edgeDrop > 0 && spec.edgeWidth == 0)
      || spec.exposure < 0 || spec.exposure > spec.thickness + spec.edgeDrop
      || top - spec.thickness - spec.edgeDrop < -2147483648.0) {
      return Err("Invalid raft dimensions or level");
    }
    final margin = spec.projection * 1.0;
    if (level.polygons.length > 0) {
      // Rooms named inside standalone walls have no boundaries to offset.
      for (space in level.spaces) {
        if (!level.boundaries.exists(e -> e.owner == space.id || e.neighbor == space.id))
          return Err('Draw room #${space.id} as a rectangle to put it on a raft with polygon rooms');
      }
      final mat = try PolygonMat.resolve(level, margin, spec.edgeDrop == 0 ? 0 : spec.edgeWidth);
      return Ok(new RaftFoundation(spec, top, [], [], mat));
    }
    final rooms:Array<StripRect> = [];
    for (space in level.spaces) {
      for (p in space.parts) {
        final r = new StripRect(p.x - margin, p.y - margin, p.east() + margin, p.north() + margin);
        if (r.west < -2147483648.0 || r.south < -2147483648.0 || r.east > 2147483647.0 || r.north > 2147483647.0)
          return Err("Raft projection exceeds coordinate range");
        rooms.push(r);
      }
    }
    if (rooms.length == 0) return Err("Draw the lowest level footprint before adding a raft");
    final footprint = StripFoundation.union(rooms);
    final edges = spec.edgeDrop == 0 ? [] : perimeter(footprint, spec.edgeWidth);
    return Ok(new RaftFoundation(spec, top, footprint, edges));
  }

  // Grow the empty space around the projected mat, then clip to the mat.
  // This includes re-entrant corners without thickening internal room seams.
  static function perimeter(mat:Array<StripRect>, width:Float):Array<StripRect> {
    var south = mat[0].south, north = mat[0].north;
    for (r in mat) {
      south = Math.min(south, r.south);
      north = Math.max(north, r.north);
    }
    var empty = [new ConcreteBox(mat[0].west - width, south - width, 0, mat[mat.length - 1].east + width, north + width,
      1)];
    for (r in mat) {
      final cut = new ConcreteBox(r.west, r.south, 0, r.east, r.north, 1);
      final next:Array<ConcreteBox> = [];
      for (p in empty) p.subtract(cut, next);
      empty = next;
    }
    final band:Array<StripRect> = [];
    for (p in empty) {
      for (r in mat) {
        final x = Math.max(r.west, p.west - width), y = Math.max(r.south, p.south - width);
        final east = Math.min(r.east, p.east + width), northEdge = Math.min(r.north, p.north + width);
        if (x < east && y < northEdge) band.push(new StripRect(x, y, east, northEdge));
      }
    }
    return StripFoundation.union(band);
  }
}
