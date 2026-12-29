package materia.arch;

import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Axis-aligned quarter disc swept by a leaf, in world millimetres. */
private class Swing {
  public final cut:Opening;
  final x:Float;
  final y:Float;
  final dx:Int;
  final dy:Int;
  final radius:Float;

  public function new(plan:Plan, wall:Wall, door:Opening, direction:Int) {
    cut = door;
    radius = door.swingRadius();
    final symbol = PlanDrawing.symbol(wall, door, plan);
    final offset = door.hingeOffset(direction);
    final cross = door.frameCentre(wall.assembly.thickness);
    x = symbol.x + (wall.vertical ? -cross : offset);
    y = symbol.y + (wall.vertical ? offset : cross);
    dx = wall.vertical ? symbol.side : direction;
    dy = wall.vertical ? direction : -symbol.side;
  }

  public function hits(left:Float, bottom:Float, right:Float, top:Float):Bool {
    if ((dx > 0 ? right <= x : left >= x) || (dy > 0 ? top <= y : bottom >= y)) return false;
    final u = Math.max(0, Math.max(left - x, x - right));
    final v = Math.max(0, Math.max(bottom - y, y - top));
    return u * u + v * v < radius * radius;
  }

  public function conflicts(other:Swing):Bool {
    final u = (other.x - x) * dx;
    final v = (other.y - y) * dy;
    final r = other.radius;
    if ((dx != other.dx && u <= 0) || (dy != other.dy && v <= 0)) return false;
    // Opposing quadrants meet along the segment joining their hinges.
    if (dx != other.dx && dy != other.dy) return u * u + v * v < (radius + r) * (radius + r);
    // For a shared direction the widest common slice starts at the later hinge.
    if (dx == other.dx && dy == other.dy) {
      final a = Math.max(0, u);
      final b = Math.max(0, v);
      return a * a + b * b < radius * radius && (a - u) * (a - u) + (b - v) * (b - v) < r * r;
    }
    final shift = dx == other.dx ? u : v;
    final gap = dx == other.dx ? v : u;
    if (shift >= radius || -shift >= r) return false;
    return gap < (shift > 0 ? Math.sqrt(radius * radius - shift * shift) : radius)
      + (shift < 0 ? Math.sqrt(r * r - shift * shift) : r);
  }
}

/** Advisory checks on one immutable floor. Never reject a document during authoring. */
class PlanWarnings {
  final messages = Map<String, String>();
  public private(set) var count:Int = 0;

  public function get(id:String):Null<String> return messages.get(id);

  /** The element each warning is about and what it says, in the order found. */
  public function entries():Array<{id:String, reason:String}>
    return [for (id => reason in messages) {id: id, reason: reason}];

  function warn(id:String, reason:String):Void {
    if (messages.exists(id)) return;
    messages.set(id, reason);
    count++;
  }

  public function new(plan:Plan, level:Storey) {
    for (wall in level.walls) {
      for (change in wall.studOverrides) {
        if (change.spacing == null) {
          warn(change.id,
            'No spacing recorded for ${change.member}. Check the stud and add spacing = ${wall.studSpacing}mm');
        }
      }
    }
    final links = Map<String, Array<String>>();
    links.set("", []);
    final floors = plan.building.stairs.length == 0 ? [level] : plan.levels;
    for (floor in floors) {
      for (room in floor.spaces) links.set(room.id, []);
    }
    function connect(a:String, b:String):Void {
      if (a == b) return;
      final first = links.get(a);
      final second = links.get(b);
      if (first == null || second == null) return;
      first.push(b);
      second.push(a);
    }
    for (floor in floors) collect(plan, floor, level.id, connect);
    for (s in plan.building.stairs) connect(s.bottomRoom, s.topRoom);
    final queue = [""];
    final reached = Map<String, Bool>();
    reached.set("", true);
    var index = 0;
    while (index < queue.length) {
      for (next in (links.get(queue[index++]) ?? [])) {
        if (!reached.exists(next)) {
          reached.set(next, true);
          queue.push(next);
        }
      }
    }
    final trace = plan.building.stairs.length > 0 || queue.length > 1
      || !plan.levels.exists(l -> l.elevation < level.elevation);
    for (room in level.spaces) {
      if (!reached.exists(room.id)) {
        if (links.get(room.id)?.length == 0) warn(room.id, "No clear entrance");
        else if (trace) warn(room.id, "No route to exterior");
      }
    }
  }

  /** An opening as the plan names it, such as "Door D02". Only a label that others share needs the source ID. */
  static function openingName(plan:Plan, level:Storey, cut:Opening):String {
    final tag = plan.openingTag(cut.id);
    if (tag != "") return cut.label + " " + tag;
    final shared = level.openingHosts().exists(host -> host.openings.exists(o -> o.id != cut.id
      && o.label == cut.label));
    return shared ? cut.label + " #" + cut.id : cut.label;
  }

  function collect(plan:Plan, level:Storey, active:String, connect:(String, String) -> Void):Void {
    final messages = level.id == active ? this.messages : Map<String, String>();
    function report(id:String, reason:String):Void {
      if (level.id == active) warn(id, reason);
      else messages.set(id, reason);
    }
    // Generated spaces can share a deliberately open span. Promoted rooms
    // use independent physical walls instead of generated boundary walls.
    for (edge in level.boundaries) {
      if (plan.followsWalls(edge.owner)) continue;
      if (!level.walls.exists(w -> w.owner == edge.owner && w.x == edge.x1 && w.y == edge.y1
        && w.endX() == edge.x2 && w.endY() == edge.y2)) {
        connect(edge.owner, edge.neighbor ?? "");
      }
    }
    for (room in level.polygons) {
      for (part in room.parts) {
        for (o in part.openings) {
          if (o.floorStep > 0) report(o.id, "Floor step of " + o.floorStep + " mm");
        }
      }
    }
    final swings:Array<Swing> = [];
    for (wall in level.walls) {
      for (cut in wall.openings) {
        final door = cut.kind == "door";
        final leaves = [for (dir in cut.swings(PlanDrawing.symbol(wall, cut, plan).direction)) Swing(plan, wall,
          cut,
          dir)];
        final along = cut.along + cut.width / 2;
        final x = wall.x + (wall.vertical ? 0.0 : along);
        final y = wall.y + (wall.vertical ? along : 0.0);
        final halfX = (wall.vertical ? wall.assembly.thickness : cut.width) / 2;
        final halfY = (wall.vertical ? cut.width : wall.assembly.thickness) / 2;
        function obstacle(left:Float, bottom:Float, right:Float, top:Float, label:String):Void {
          if (left < x + halfX && right > x - halfX && bottom < y + halfY && top > y - halfY)
            report(cut.id, "Opening blocked by " + label);
          else if (leaves.exists(s -> s.hits(left, bottom, right, top)))
            report(cut.id, "Door swing hits " + label);
        }
        for (c in plan.building.columns) {
          if (c.crosses(level))
            obstacle(c.left(), c.south(), c.left() + c.width, c.south() + c.depth, c.label);
        }
        for (w in level.walls) {
          if (w.id != wall.id) obstacle(w.left(), w.bottom(), w.right(), w.top(), w.label);
        }
        if (!door) continue;
        for (stair in plan.building.stairs) {
          if (stair.visible(level.id)) {
            if (level.id == stair.spec.top) {
              for (g in stair.guards) {
                obstacle(g.x, g.y, g.east(), g.north(),
                  stair.spec.label);
              }
            }
            for (part in stair.parts(level.id)) obstacle(part.x, part.y, part.east(), part.north(), stair.spec.label);
          }
        }
        if (!messages.exists(cut.id)) {
          final dx = wall.vertical ? 0.5 : 0.0;
          final dy = wall.vertical ? 0.0 : 0.5;
          connect(PlanDrawing.room(level, x - dx, y - dy)?.id ?? "", PlanDrawing.room(level, x + dx, y + dy)?.id ?? "");
        }
        for (other in swings) {
          if (leaves.exists(s -> s.conflicts(other))) {
            report(cut.id, "Swing conflicts with " + openingName(plan, level, other.cut));
            report(other.cut.id, "Swing conflicts with " + openingName(plan, level, cut));
          }
        }
        // An uneven threshold is advisory and does not disconnect the rooms.
        if (cut.floorStep > 0) report(cut.id, "Floor step of " + cut.floorStep + " mm");
        for (leaf in leaves) swings.push(leaf);
      }
    }
  }
}
