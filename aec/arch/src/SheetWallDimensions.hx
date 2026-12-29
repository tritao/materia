package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.drawing.Sheet.Viewport;

private typedef WallRow = {wall:Wall, at:Float, side:Int, overall:Bool}

/** Resolve local chains before sizing the viewport. Coordinates are model mm, spacing is paper mm. */
class SheetWallDimensions {
  final rows:Array<WallRow> = [];
  public private(set) var west:Float = Math.POSITIVE_INFINITY;
  public private(set) var east:Float = Math.NEGATIVE_INFINITY;
  public private(set) var south:Float = Math.POSITIVE_INFINITY;
  public private(set) var north:Float = Math.NEGATIVE_INFINITY;

  public function empty():Bool return rows.length == 0;

  public function new(plan:Plan, level:Storey, scale:Int, enabled:Bool) {
    if (!enabled) return;
    final targets = WallDimensions.targets(plan, level.id);
    if (targets.length == 0) return;
    var index = 0;
    for (i in 0...plan.levels.length) {
      if (plan.levels[i].id == level.id) index = i;
    }
    final bounds = PlanDrawing.bounds([level]);
    final tags = OpeningTag.layout(plan, level, 0, 0, 1.0 / scale, 2.0, true);
    final notes = PlanNote.list(plan, level);
    final gap = 8.0 * scale;
    function conflicts(w:Wall, at:Float):Bool {
      final start = w.vertical ? w.y : w.x;
      for (note in notes) {
        final dx = note.width(3) * scale / 2;
        final dy = 2.4 * scale;
        final along = w.vertical ? note.y : note.x;
        final half = w.vertical ? dy : dx;
        if (along + half < start || along - half > start + w.length) continue;
        if (Math.abs(at - (w.vertical ? note.x : note.y))
          < (w.vertical ? dx : dy) + (plan.dimensions.textHeight + 1) * scale) {
          return true;
        }
      }
      for (row in rows) {
        final other = row.wall;
        if (w.vertical != other.vertical || Math.abs(row.at - at) >= gap) continue;
        final base = w.vertical ? other.y : other.x;
        if (start < base + other.length && base < start + w.length) return true;
      }
      return false;
    }
    function add(w:Wall, at:Float, side:Int, overall:Bool):Void {
      rows.push({wall: w, at: at, side: side, overall: overall});
      if (w.vertical) {
        west = Math.min(west, at);
        east = Math.max(east, at);
      } else {
        south = Math.min(south, at);
        north = Math.max(north, at);
      }
    }
    // Reserve authored positions before allocating automatic rows.
    for (manual in [true, false]) {
      for (id in targets) {
        final pin = WallDimensions.find(plan, level.id, id);
        if (pin == null || (pin.offset.amount != 0) != manual) continue;
        final wall = level.walls.find(w -> w.id == id);
        if (wall == null) continue;
        final cross = wall.vertical ? wall.x : wall.y;
        final centre = wall.vertical ? (bounds.west + bounds.east) / 2 : (bounds.south + bounds.north) / 2;
        final exterior = WallDimensions.exterior(plan, index, wall);
        var side = if (exterior != 0) exterior else if (cross < centre) -1 else 1;
        var distance = wall.assembly.thickness / 2 + gap;
        var choseSwing = false;
        for (cut in wall.openings) {
          if (cut.kind == "door" && !cut.sliding()) {
            final symbol = PlanDrawing.symbol(wall, cut, plan);
            final swing = wall.vertical ? symbol.side : -symbol.side;
            if (exterior == 0 && !choseSwing) side = -swing;
            choseSwing = true;
            if (side == swing) distance = Math.max(distance, cut.swingRadius() + gap);
          }
        }
        if (manual) {
          side = pin.offset.amount < 0 ? -1 : 1;
          distance = Math.abs(pin.offset.amount);
        } else {
          for (tag in tags) {
            if (!tag.leader && wall.openings.exists(o -> o.id == tag.id)) {
              final tagCentre = wall.vertical ? tag.x : -tag.y;
              final half = (wall.vertical ? tag.width : tag.height) / 2;
              distance = Math.max(distance,
                ((tagCentre - cross / scale) * side + half + 2.0 + plan.dimensions.textHeight) * scale);
            }
          }
        }
        final cuts = wall.openings.length > 0;
        var at = cross + side * distance;
        if (!manual) {
          while (conflicts(wall, at) || (cuts && conflicts(wall, at + side * gap))) at += side * gap;
        }
        if (cuts) add(wall, at, side, false);
        add(wall, cuts ? at + side * gap : at, side, true);
      }
    }
  }

  public function draw(view:Viewport, format:DimensionFormat):Void {
    for (row in rows) {
      final wall = row.wall;
      final start:Float = wall.vertical ? wall.y : wall.x;
      final points = [start, start + wall.length];
      if (!row.overall) {
        for (cut in wall.openings) {
          final at = start + cut.along;
          if (!points.contains(at)) points.push(at);
          if (!points.contains(at + cut.width)) points.push(at + cut.width);
        }
      }
      final at = wall.vertical ? view.px(row.at) : view.py(row.at);
      final crossings:Array<Float> = [];
      for (other in rows) {
        if (wall.vertical != other.wall.vertical) {
          final base = wall.vertical ? other.wall.x : other.wall.y;
          if (row.at >= base && row.at <= base + other.wall.length)
            crossings.push(wall.vertical ? view.py(other.at) : view.px(other.at));
        }
      }
      SheetDimensions.dimension(view, format, wall.vertical, points, {
        edge: 0,
        row: at,
        overall: row.overall,
        local: true,
        direction: wall.vertical ? row.side : -row.side,
        crossings: crossings
      });
    }
  }
}
