package archkit;

import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.Opening;

/** Plan symbols use baseline coordinates, before the wall's junction trims. */
struct OpeningSymbol {
  public final x:Float;
  public final y:Float;
  // Local coordinates after rotating the positive X axis along the wall.
  public final direction:Int;
  public final side:Int;
}

/** Drawing geometry and pick priority in building millimetres. */
class PlanDrawing {
  /** Prefer existing corners, then the closest whole-mm point on a wall.
      A rounded projection alone can miss a diagonal by a fraction of a mm. */
  public static function polygonSnap(level:Storey,x:Float,y:Float,radius:Float):Null<{x:Int,y:Int}> {
    var best = radius*radius;
    var hit:Null<{x:Int,y:Int}> = null;
    function consider(u:Int,v:Int):Void {
      final d = (x-u)*(x-u)+(y-v)*(y-v);
      if (d <= best) {
        best = d;
        hit = {x:u,y:v};
      }
    }
    for (room in level.polygons) for (p in room.corners) consider(Math.round(p.x),Math.round(p.y));
    if (hit != null) return hit;
    for (room in level.polygons) for (i in 0...room.corners.length) {
      final a = room.corners[i], b = room.corners[(i+1)%room.corners.length];
      final dx = b.x-a.x, dy = b.y-a.y;
      final t = ((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy);
      if (t <= 0 || t >= 1) continue;
      var n = Math.abs(dx), m = Math.abs(dy);
      while (m > 0) {
        final rest = n%m;
        n = m;
        m = rest;
      }
      final k = Math.round(t*n);
      consider(Math.round(a.x+k*dx/n),Math.round(a.y+k*dy/n));
    }
    return hit;
  }

  public static function stair(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (s in plan.building.stairs) if (s.visible(level.id)
      && (s.parts(level.id).exists(p -> p.contains(x, y)) || (level.id == s.spec.top && s.guards.exists(g -> g.contains(x,y))))) return s.spec.id;
    return null;
  }

  public static function beam(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (b in plan.building.beams) if (b.spec.level == level.id && x >= b.left && x <= b.left + b.sizeX()
      && y >= b.south && y <= b.south + b.sizeY()) return b.spec.id;
    return null;
  }

  public static function column(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (c in plan.building.columns) if (c.crosses(level) && Math.abs(x - c.x) <= c.width / 2
      && Math.abs(y - c.y) <= c.depth / 2) return c.id;
    return null;
  }

  /** Baseline extent, shared by the desktop camera and the SVG projection. */
  public static function bounds(levels:Array<Storey>, ?columns:Array<bimkit.core.Column>):{west:Int, south:Int, east:Int, north:Int} {
    var west = 0, south = 0, east = 10000, north = 8000;
    var empty = true;
    function include(x:Int, y:Int, ex:Int, ey:Int):Void {
      west = empty ? x : west.min(x);
      south = empty ? y : south.min(y);
      east = empty ? ex : east.max(ex);
      north = empty ? ey : north.max(ey);
      empty = false;
    }
    for (level in levels) {
      for (polygon in level.polygons) for (p in polygon.outer)
        include(Math.floor(p.x),Math.floor(p.y),Math.ceil(p.x),Math.ceil(p.y));
      if (columns != null) for (c in columns) if (c.crosses(level))
        include(Math.floor(c.left()), Math.floor(c.south()), Math.ceil(c.left() + c.width), Math.ceil(c.south() + c.depth));
      for (s in level.spaces) include(s.x, s.y, s.east(), s.north());
      for (w in level.walls) if (w.independent()) include(w.x, w.y, w.endX(), w.endY());
    }
    return {west:west, south:south, east:east, north:north};
  }

  public static function symbol(w:Wall, o:Opening, plan:Plan):OpeningSymbol {
    final door = plan.door(o.id);
    final direction = door != null && door.hinge == "end" ? -1 : 1;
    final inward = w.face == "east" || w.face == "north" ? -1 : 1;
    final sign = door != null && door.swing == "out" ? -inward : inward;
    return w.vertical ? new OpeningSymbol(w.x, w.y * 1.0 + o.along, direction, sign)
      : new OpeningSymbol(w.x * 1.0 + o.along, w.y, direction, -sign);
  }

  /** Nearest perpendicular walls bracketing the drag origin in a named enclosure. */
  public static function divider(level:Storey, vertical:Bool, at:Int, through:Int):Null<{low:Int, high:Int}> {
    var low:Null<Int> = null, high:Null<Int> = null;
    for (w in level.walls) if (w.independent() && w.vertical != vertical) {
      final start = vertical ? w.x : w.y;
      if (at < start || at > start + w.length) continue;
      final line = vertical ? w.y : w.x;
      if (line < through && (low == null || line > low)) low = line;
      if (line > through && (high == null || line < high)) high = line;
    }
    if (low == null || high == null) return null;
    return {low:low, high:high};
  }

  /** A door crosses the room boundary if its two sides are in different footprints. */
  public static function hasEntrance(level:Storey, room:Space):Bool {
    for (wall in level.walls) for (opening in wall.openings) if (opening.kind == "door") {
      final along = opening.along + opening.width / 2;
      final x = wall.x + (wall.vertical ? 0 : along);
      final y = wall.y + (wall.vertical ? along : 0);
      final dx = wall.vertical ? 0.5 : 0.0, dy = wall.vertical ? 0.0 : 0.5;
      if (room.parts.exists(part -> part.contains(x - dx, y - dy))
        != room.parts.exists(part -> part.contains(x + dx, y + dy))) return true;
    }
    return false;
  }

  public static function room(level:Storey, x:Float, y:Float):Null<Space> {
    for (s in level.spaces) for (p in s.parts) if (p.contains(x, y)) return s;
    return null;
  }

  public static function element(level:Storey, x:Float, y:Float, tolerance:Float):Null<String> {
    for (polygon in level.polygons) {
      for (part in polygon.parts) if (!part.floor && bimkit.core.PolygonRoom.contains(part.path,x,y)) {
        final u = part.along(x,y);
        for (o in part.openings) if (u >= o.along && u <= o.along+o.width) return o.id;
        return part.id;
      }
      if (bimkit.core.PolygonRoom.contains(polygon.inner,x,y)) return polygon.id;
    }
    var best:Null<String> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (w in level.walls) {
      final along = w.vertical ? y - w.y : x - w.x;
      final normal = w.vertical ? w.x - x : y - w.y;
      final offset = Math.abs(normal);
      if (along < w.startTrim || along > w.length - w.endTrim
        || offset > Math.max(tolerance, w.faceDepth(normal >= 0))) continue;
      for (o in w.openings) if (along >= o.along && along <= o.along + o.width) return o.id;
      if (offset < distance) {
        best = w.id;
        distance = offset;
      }
    }
    if (best != null) return best;
    final s = room(level, x, y);
    if (s != null) for (panel in level.slabs) if (panel.space.id == s.id && panel.part.contains(x, y)) return panel.id;
    return null;
  }

  public static function contains(level:Storey, id:String):Bool {
    for (polygon in level.polygons) if (polygon.parts.exists(p -> p.id == id || p.openings.exists(o -> o.id == id))) return true;
    for (panel in level.slabs) if (panel.id == id) return true;
    for (w in level.walls) {
      if (w.id == id) return true;
      for (o in w.openings) if (o.id == id) return true;
    }
    return false;
  }
}
