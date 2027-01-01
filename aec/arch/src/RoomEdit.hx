package materia.arch;

import materia.arch.Enclosure.Strip;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Value;
import std.schema.Binding;

private typedef Point = {x:Int, y:Int}

/** Match old rooms to new faces using floor area that did not cross a moving wall. */
internal class RoomEdit {
  static function swept(before:Storey, after:Storey):Array<Strip> {
    final bands:Array<Strip> = [];
    for (w in before.walls) {
      if (w.independent()) {
        final next = after.walls.find(n -> n.id == w.id);
        if (next == null) continue;
        if (w.vertical && w.x != next.x)
          bands.push(Strip(w.x.min(next.x), w.x.max(next.x), w.y, w.endY()));
        if (!w.vertical && w.y != next.y)
          bands.push(Strip(w.x, w.endX(), w.y.min(next.y), w.y.max(next.y)));
      }
    }
    return bands;
  }

  static function overlaps(room:Space, face:Enclosure, bands:Array<Strip>):Bool {
    for (p in room.parts) {
      for (q in face.parts) {
        final x = p.x.max(q.west);
        final y = p.y.max(q.south);
        final east = p.east().min(q.east);
        final north = p.north().min(q.north);
        if (east <= x || north <= y) continue;
        // Connected translations sweep disjoint lengths of the same axis.
        var area = (east * 1.0 - x) * (north * 1.0 - y);
        for (b in bands) {
          final width = east.min(b.east) * 1.0 - x.max(b.west);
          final depth = north.min(b.north) * 1.0 - y.max(b.south);
          if (width > 0 && depth > 0) area -= width * depth;
        }
        if (area > 0) return true;
      }
    }
    return false;
  }

  static function interior(face:Enclosure, ?previous:Point):Result<Point, String> {
    var best:Null<Strip> = null;
    for (p in face.parts) {
      if (p.east * 1.0 - p.west >= 2 && p.north * 1.0 - p.south >= 2
        && (best == null || p.area() > best.area())) {
        best = p;
      }
    }
    if (best == null) return Err("No interior room point on the millimetre grid");
    // Preserve the unaffected coordinate, including any expression driving it.
    final x = previous != null && previous.x > best.west && previous.x < best.east
      ? previous.x : Math.round((best.west * 1.0 + best.east) / 2);
    final y = previous != null && previous.y > best.south && previous.y < best.north
      ? previous.y : Math.round((best.south * 1.0 + best.north) / 2);
    return Ok({x: x, y: y});
  }

  internal static function propose(plan:Plan, id:String, binding:Binding<BuildingInput>):Result<Plan, String> {
    final input = binding.value.level.find(l -> l.header.id == id);
    final before = plan.levels.find(l -> l.id == id);
    if (input == null || before == null) return Err("Missing storey");
    if (input.room.length == 0) return Plan.provisional(binding, plan.idHighWater, plan.framing, plan.extensions);
    final after = (try Plan.structure(binding, id, null, null, plan.framing)).storeys.find(l -> l.id == id);
    if (after == null) return Err("Missing storey");
    final faces = Enclosure.detect(after);
    final bands = swept(before, after);
    final fresh = Authoring.reserve(binding.document, plan.idHighWater);
    final names = RoomNames(before);
    final claimed:Array<Enclosure> = [];
    final remove:Array<String> = [];
    final insert:Array<String> = [];
    final edits:Array<{field:Field, value:Value}> = [];
    // Source order breaks merge ties. New siblings append after their parent.
    for (r in input.room) {
      final key = try Plan.identity(r.header);
      final room = before.spaces.find(s -> s.id == key);
      final block = binding.document.byId(key);
      if (room == null || block == null) return Err('Missing room #$key');
      final matches = faces.filter(f -> overlaps(room, f, bands));
      if (matches.length == 0) return Err('Wall edit would open room "${room.label}"');
      final x = try Plan.mm(r.x, key);
      final y = try Plan.mm(r.y, key);
      final onWall = after.walls.exists(w -> w.independent() && x >= w.x && x <= w.endX() && y >= w.y && y <= w.endY());
      final current = onWall ? null : matches.find(f -> f.contains(x, y));
      var keep = matches[0];
      if (current != null) keep = current;
      else for (f in matches) {
        if (f.areaM2 > keep.areaM2) keep = f;
      }
      if (claimed.contains(keep)) {
        if (matches.length != 1 || bands.length > 0) return Err("Ambiguous room change");
        remove.push(key);
        continue;
      }
      if (current == null) {
        final point = try interior(keep, {x: x, y: y});
        for (axis in ["x", "y"]) {
          final value = axis == "x" ? point.x : point.y;
          if (value == (axis == "x" ? x : y)) continue;
          final field = block.field(axis);
          if (field == null) return Err('Missing room point #$key');
          edits.push({field: field, value: Number(value, "length")});
        }
      }
      for (f in matches) {
        if (claimed.contains(f)) return Err("Ambiguous room change");
        claimed.push(f);
        if (f == keep) continue;
        final name = fresh();
        final point = try interior(f);
        insert.push(Authoring.roomText(name, names.next(), r.use, point.x, point.y, Authoring.finishText(r.floorFinish,
          r.ceilingAssembly, r.ceilingHeight.amount, r.skirtingAssembly, r.skirtingHeight.amount, r.wallFinish)));
      }
    }
    final moved = try binding.edit(edits);
    final changes:Array<StructureEdit> = [];
    for (key in remove) {
      final block = moved.document.byId(key);
      if (block == null) return Err('Missing room #$key');
      changes.push(Delete(block));
    }
    final level = moved.document.byId(id);
    if (level == null) return Err("Missing storey");
    for (text in insert) changes.push(Insert(level, text));
    final result = try Plan.provisional(changes.length == 0 ? moved : try moved.restructure(changes), plan.idHighWater,
      plan.framing, plan.extensions);
    if (edits.length > 0) {
      final resolved = result.levels.find(l -> l.id == id);
      if (resolved == null) return Err("Missing storey");
      for (w in after.walls) {
        if (!resolved.walls.exists(n -> n.id == w.id && n.x == w.x && n.y == w.y
          && n.vertical == w.vertical && n.length == w.length)) {
          return Err('Room point relocation would move dependent wall #${w.id}');
        }
      }
    }
    return Ok(result);
  }
}
