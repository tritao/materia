package materia.arch;

import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.Opening;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Plan symbols use baseline coordinates, before the wall's junction trims. */
struct OpeningSymbol {
  public final x:Float;
  public final y:Float;
  // Local coordinates after rotating the positive X axis along the wall.
  public final direction:Int;
  public final side:Int;
}

/** The plan rectangle of a wall's cabinet run (or one unit slot), in building millimetres. */
struct CabinetFootprint {
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;

  public function contains(x:Float, y:Float):Bool return x >= west && x <= east && y >= south && y <= north;
}

/** Plan-view slot metadata for one cabinet unit within a base or overhead wall run. */
struct CabinetSlotFootprint {
  public final id:String;
  public final label:String;
  public final kind:CabinetSlotKind;
  public final widthMm:Int;
  public final elevationMm:Int;
  public final overhead:Bool;
  public final footprint:CabinetFootprint;
}

/** Drawing geometry and pick priority in building millimetres. */
class PlanDrawing {
  /** Width and depth of a standard base cabinet, as `materia.cabinetry.BaseCabinets` builds it. */
  public static inline final CABINET_WIDTH = 600;
  public static inline final CABINET_DEPTH = 560;
  /** Depth of a standard overhead wall cabinet in plan view. */
  public static inline final WALL_CABINET_DEPTH = 320;

  /** Plan rectangle for any floor or overhead `CabinetRun` standing against `w`'s face. */
  public static function cabinetFootprint(w:Wall, run:CabinetRun):CabinetFootprint {
    final start = (w.vertical ? w.y : w.x) * 1.0 + run.along;
    final end = start + run.spanMm() * 1.0;
    final depth = run.isWallRun() ? WALL_CABINET_DEPTH : CABINET_DEPTH;
    return runBox(w, run.positiveSide, start, end, depth);
  }

  /** Ordered per-slot plan rectangles for `run` along `w`, honoring custom unit widths and overhead depth. */
  public static function cabinetSlots(w:Wall, run:CabinetRun):Array<CabinetSlotFootprint> {
    final baseStart = (w.vertical ? w.y : w.x) * 1.0 + run.along;
    final depth = run.isWallRun() ? WALL_CABINET_DEPTH : CABINET_DEPTH;
    final overhead = run.isWallRun();
    final result:Array<CabinetSlotFootprint> = [];
    var cursor = baseStart;
    for (slot in run.resolvedSlots()) {
      final next = cursor + slot.widthMm * 1.0;
      result.push(CabinetSlotFootprint(slot.id, slot.label, slot.kind, slot.widthMm, run.elevationMm, overhead,
        runBox(w, run.positiveSide, cursor, next, depth)));
      cursor = next;
    }
    return result;
  }

  /** The floor a wall's base cabinet run covers, or null without a base run. The run stands against the wall's face. */
  public static function cabinets(w:Wall):Null<CabinetFootprint> {
    final run = w.cabinetRun;
    return run == null ? null : cabinetFootprint(w, run);
  }

  /** Overhead plan footprints for all upper `wallRun`s hosted on `w`. */
  public static function wallCabinets(w:Wall):Array<CabinetFootprint>
    return [for (run in w.wallCabinetRuns) cabinetFootprint(w, run)];

  static function runBox(w:Wall, positiveSide:Bool, start:Float, end:Float, depth:Float):CabinetFootprint {
    final near = w.assembly.thickness / 2;
    final far = near + depth;
    // The positive side is to the left of the baseline: north of a horizontal wall, west of a vertical one.
    if (w.vertical) {
      return positiveSide ? CabinetFootprint(w.x - far, start, w.x - near, end)
        : CabinetFootprint(w.x + near, start, w.x + far, end);
    }
    return positiveSide ? CabinetFootprint(start, w.y + near, end, w.y + far)
      : CabinetFootprint(start, w.y - far, end, w.y - near);
  }

  public static function polygonSnap(level:Storey, x:Float, y:Float, radius:Float):Null<{x:Int, y:Int}> {
    final hit = PolygonSnap.geometry(level, x, y, radius);
    return hit == null ? null : {x: hit.x, y: hit.y};
  }

  public static function stair(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (s in plan.building.stairs) {
      if (s.visible(level.id)
        && (s.parts(level.id).exists(p -> p.contains(x, y))
        || (level.id == s.spec.top && s.guards.exists(g -> g.contains(x, y))))) {
        return s.spec.id;
      }
    }
    return null;
  }

  public static function beam(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (b in plan.building.beams) {
      if (b.spec.level == level.id && x >= b.left && x <= b.left + b.sizeX()
        && y >= b.south && y <= b.south + b.sizeY()) {
        return b.spec.id;
      }
    }
    return null;
  }

  public static function column(plan:Plan, level:Storey, x:Float, y:Float):Null<String> {
    for (c in plan.building.columns) {
      if (c.crosses(level) && Math.abs(x - c.x) <= c.width / 2
        && Math.abs(y - c.y) <= c.depth / 2) {
        return c.id;
      }
    }
    return null;
  }

  /** Baseline extent, shared by the desktop camera and the SVG projection. */
  public static function bounds(levels:Array<Storey>, ?columns:Array<materia.bim.core.Column>, decks:Bool = true):{
    west:Int,
    south:Int,
    east:Int,
    north:Int
  } {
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
      if (decks) {
        for (deck in level.decks) {
          include(Math.floor(deck.west), Math.floor(deck.south), Math.ceil(deck.east),
            Math.ceil(deck.north));
        }
      }
      for (polygon in level.polygons) {
        for (p in polygon.outer)
          include(Math.floor(p.x), Math.floor(p.y), Math.ceil(p.x), Math.ceil(p.y));
      }
      if (columns != null) {
        for (c in columns) {
          if (c.crosses(level)) {
            include(Math.floor(c.left()), Math.floor(c.south()), Math.ceil(c.left() + c.width),
              Math.ceil(c.south() + c.depth));
          }
        }
      }
      for (s in level.spaces) include(s.x, s.y, s.east(), s.north());
      for (w in level.walls) {
        if (w.independent()) include(w.x, w.y, w.endX(), w.endY());
      }
    }
    return {west: west, south: south, east: east, north: north};
  }

  public static function symbol(w:Wall, o:Opening, plan:Plan):OpeningSymbol {
    final door = plan.door(o.id);
    final direction = door != null && door.hinge == "end" ? -1 : 1;
    final inward = w.face == "east" || w.face == "north" ? -1 : 1;
    final sign = door != null && door.swing == "out" ? -inward : inward;
    return w.vertical ? OpeningSymbol(w.x, w.y * 1.0 + o.along, direction, sign)
      : OpeningSymbol(w.x * 1.0 + o.along, w.y, direction, -sign);
  }

  /** Nearest perpendicular walls bracketing the drag origin in a named enclosure. */
  public static function divider(level:Storey, vertical:Bool, at:Int, through:Int):Null<{low:Int, high:Int}> {
    var low:Null<Int> = null, high:Null<Int> = null;
    for (w in level.walls) {
      if (w.independent() && w.vertical != vertical) {
        final start = vertical ? w.x : w.y;
        if (at < start || at > start + w.length) continue;
        final line = vertical ? w.y : w.x;
        if (line < through && (low == null || line > low)) low = line;
        if (line > through && (high == null || line < high)) high = line;
      }
    }
    if (low == null || high == null) return null;
    return {low: low, high: high};
  }

  /** A door crosses the room boundary if its two sides are in different footprints. */
  public static function hasEntrance(level:Storey, room:Space):Bool {
    for (wall in level.walls) {
      for (opening in wall.openings) {
        if (opening.kind == "door") {
          final along = opening.along + opening.width / 2;
          final x = wall.x + (wall.vertical ? 0 : along);
          final y = wall.y + (wall.vertical ? along : 0);
          final dx = wall.vertical ? 0.5 : 0.0;
          final dy = wall.vertical ? 0.0 : 0.5;
          if (room.parts.exists(part -> part.contains(x - dx, y - dy))
            != room.parts.exists(part -> part.contains(x + dx, y + dy))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  public static function room(level:Storey, x:Float, y:Float):Null<Space> {
    for (s in level.spaces) {
      for (p in s.parts) {
        if (p.contains(x, y)) return s;
      }
    }
    return null;
  }

  public static function element(level:Storey, x:Float, y:Float, tolerance:Float):Null<String> {
    for (polygon in level.polygons) {
      for (part in polygon.parts) {
        if (!part.floor && materia.bim.core.PolygonRoom.contains(part.path, x, y)) {
          final u = part.along(x, y);
          for (o in part.openings) {
            if (u >= o.along && u <= o.along + o.width) return o.id;
          }
          return part.id;
        }
      }
    }
    var best:Null<String> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (w in level.walls) {
      final along = w.vertical ? y - w.y : x - w.x;
      final normal = w.vertical ? w.x - x : y - w.y;
      final offset = Math.abs(normal);
      if (along < w.startTrim || along > w.length - w.endTrim
        || offset > Math.max(tolerance, w.faceDepth(normal >= 0))) {
        continue;
      }
      for (o in w.openings) {
        if (along >= o.along && along <= o.along + o.width) return o.id;
      }
      if (offset < distance) {
        best = w.id;
        distance = offset;
      }
    }
    for (deck in level.decks) {
      if (deck.contains(x, y)) return deck.id;
    }
    if (best != null) return best;
    // Cabinets belong to their host wall. Walls and openings under the pointer come first.
    for (w in level.walls) {
      if (cabinets(w)?.contains(x, y) ?? false) return w.id;
      if (wallCabinets(w).exists(box -> box.contains(x, y))) return w.id;
    }
    // Floors come last, so what stands in a polygon room can be picked over it.
    for (polygon in level.polygons) {
      if (materia.bim.core.PolygonRoom.contains(polygon.inner, x, y)) return polygon.id;
    }
    final s = room(level, x, y);
    if (s != null) {
      for (panel in level.slabs) {
        if (panel.space.id == s.id && panel.part.contains(x, y)) return panel.id;
      }
    }
    return null;
  }

  public static function contains(level:Storey, id:String):Bool {
    for (deck in level.decks) {
      if (deck.id == id || deck.parts.exists(p -> p.id == id)) return true;
    }
    for (polygon in level.polygons) {
      if (polygon.parts.exists(p -> p.id == id || p.openings.exists(o -> o.id == id)))
        return true;
    }
    for (panel in level.slabs) {
      if (panel.id == id) return true;
    }
    for (w in level.walls) {
      if (w.id == id) return true;
      for (o in w.openings) {
        if (o.id == id) return true;
      }
    }
    return false;
  }
}
