package archkit;

import bimkit.core.Boundary.Face;
import bimkit.core.Space;
import bimkit.core.Storey;
import std.bytes.Bytes;
import std.document.Block;
import std.document.Field;
import std.expression.Value;
import std.text.StringBuilder;

/** Move one rectangular edge in building coordinates. Every candidate starts from the same plan. */
class RoomResize {
  public static function coordinate(s:Space, face:Face):Int {
    return switch face {
      case West: s.x;
      case East: s.east();
      case South: s.y;
      case North: s.north();
    };
  }

  public static function opposite(face:Face):Face {
    return switch face {
      case West: East;
      case East: West;
      case South: North;
      case North: South;
    };
  }

  public static function move(plan:Plan, id:String, face:Face, target:Int):Result<Plan, String>
    return PlanTransaction.move(plan, RoomEdge(id, face, target, false));

  /** Move a shared seam from either side, pinning every far edge and every storey's outline. */
  public static function moveBoundary(plan:Plan, id:String, face:Face, target:Int):Result<Plan, String>
    return PlanTransaction.move(plan, RoomEdge(id, face, target, true));

  public static function shared(level:Storey, id:String, face:Face):Bool {
    for (edge in level.boundaries) {
      if (edge.neighbor != null
        && ((edge.owner == id && edge.face == face) || (edge.neighbor == id && opposite(edge.face) == face))) {
        return true;
      }
    }
    return false;
  }

  internal static function edit(plan:Plan, id:String, face:Face, target:Int, preserve:Bool,
      localOnly:Bool = false):Result<Plan, String> {
    for (level in plan.levels) {
      for (room in level.spaces) {
        if (room.id == id)
          return resize(plan, level, room, face, target, preserve, localOnly);
      }
    }
    return Err('Unknown space #$id');
  }

  // At a T junction, moving one face can require moving several faces on both sides.
  public static function connected(level:Storey, room:Space, face:Face):Map<String, Face> {
    final faces:Map<String, Face> = [];
    faces.set(room.id, face);
    final queue = [room.id];
    var index = 0;
    while (index < queue.length) {
      final id = queue[index++];
      for (edge in level.boundaries) {
        final other = edge.neighbor;
        if (other == null) continue;
        final forward = edge.owner == id && faces.get(id) == edge.face;
        if (!forward && !(other == id && faces.get(id) == opposite(edge.face))) continue;
        final next = forward ? other : edge.owner;
        if (faces.exists(next)) continue;
        faces.set(next, forward ? opposite(edge.face) : edge.face);
        queue.push(next);
      }
    }
    return faces;
  }

  // A direct alias to another room's same dimension has an unambiguous driver.
  // Arithmetic expressions are evaluated by HXON and checked against the requested edge below.
  static function literalOwner(plan:Plan, id:String, name:String, localOnly:Bool):Null<Block> {
    var block = plan.binding.document.byId(id);
    while (block != null) {
      final field = block.field(name);
      if (field == null) return block;
      switch field.expression {
        case Decimal(_, _), Negative(Decimal(_, _)): return block;
        case Path(parts):
          if (localOnly || parts.length != 3 || parts[0] != "space" || parts[2] != name) return null;
          block = plan.binding.owner(parts.join("."));
        default: return null;
      }
    }
    return null;
  }

  static function driver(plan:Plan, id:String, name:String, localOnly:Bool):Null<Field>
    return literalOwner(plan, id, name, localOnly)?.field(name);

  // Binding.edit only accepts existing fields. Materialize omitted zero origins in a
  // private snapshot, using the parser's UTF-8 byte offsets and preserving surrounding trivia.
  static function origins(plan:Plan, level:Storey, faces:Map<String, Face>, name:String,
      localOnly:Bool):Result<Plan, String> {
    final offsets:Array<Int> = [];
    for (s in level.spaces) {
      final side = faces.get(s.id);
      if (side != West && side != South) continue;
      final block = literalOwner(plan, s.id, name, localOnly);
      if (block != null && block.field(name) == null) {
        final at = block.fields[block.fields.length - 1].end;
        if (!offsets.contains(at)) offsets.push(at);
      }
    }
    if (offsets.length == 0) return Ok(plan);
    offsets.sort((a, b) -> std.Comparison.compare(a, b));
    final bytes = Bytes.ofString(plan.binding.document.source);
    final out = new StringBuilder();
    var start = 0;
    for (at in offsets) {
      out.append(bytes.getString(start, at - start));
      out.append(' $name = 0mm');
      start = at;
    }
    out.append(bytes.getString(start, bytes.length - start));
    return Plan.provisional(try plan.binding.rebindSource(out.toString()), plan.idHighWater, plan.framing);
  }

  static function resize(plan:Plan, level:Storey, room:Space, face:Face, target:Int, preserve:Bool,
      localOnly:Bool = false):Result<Plan, String> {
    if (plan.followsWalls(room.id)) return Err("Move the walls to resize this room");
    if (preserve && !shared(level, room.id, face)) return Err("Select a shared boundary");
    if (target == coordinate(room, face)) return Ok(plan);
    final faces = connected(level, room, face);
    for (s in level.spaces) {
      if (faces.exists(s.id) && s.parts.length > 1)
        return Err("Edit the footprint parts in the inspector");
    }
    if (preserve) {
      for (edge in level.boundaries) {
        if (edge.neighbor == null && faces.get(edge.owner) == edge.face)
          return Err('Moving #${edge.owner} would shift an exposed wall');
      }
    }
    final horizontal = face == West || face == East;
    final origin = horizontal ? "x" : "y";
    final size = horizontal ? "width" : "depth";
    final base = try origins(plan, level, faces, origin, localOnly);
    // With no writable span on the west/south side, try resizing the opposite
    // neighbours against their far edges. Their formulas must still resolve exactly.
    var driven = false;
    for (s in level.spaces) {
      final side = faces.get(s.id);
      if ((side == East || side == North) && driver(base, s.id, size, localOnly) != null) driven = true;
    }
    final changes:Array<{field:Field, value:Value}> = [];
    final written:Map<Int, Float> = [];
    function set(field:Field, amount:Float):Result<Void, String> {
      if (written.exists(field.start)) {
        if (written.get(field.start) != amount) return Err("Conflicting dimensions share a driver");
      } else {
        changes.push({field: field, value: Number(amount, "length")});
        written.set(field.start, amount);
      }
      return Ok();
    }
    for (s in level.spaces) {
      final side = faces.get(s.id);
      if (side == null) continue;
      final low = side == West || side == South;
      if (low) {
        final position = driver(base, s.id, origin, localOnly);
        // Formula-positioned neighbours follow the moving edge with their authored size.
        if (!preserve && position == null && s.id != room.id && driven) continue;
        if (position != null) _ = try set(position, target);
      }
      final fixed = coordinate(s, opposite(side));
      final span = low ? fixed * 1.0 - target : target * 1.0 - fixed;
      if (span <= 0 || span > 2147483647.0) return Err('Invalid $size for #${s.id}');
      final field = driver(base, s.id, size, localOnly);
      if (field != null) _ = try set(field, span);
    }
    final candidate = try base.editSpaces(changes);
    for (storey in candidate.levels) {
      if (storey.id == level.id) {
        for (s in storey.spaces) {
          final side = faces.get(s.id);
          if (side == null) continue;
          if (coordinate(s, side) != target) return Err('Formula constrains #${s.id} $side');
          final original = level.spaces.find(item -> item.id == s.id);
          if ((preserve || s.id == room.id) && original != null
            && coordinate(s, opposite(side)) != coordinate(original, opposite(side))) {
            return Err('Formula moves the opposite edge of #${s.id}');
          }
        }
        // A cross-axis expression can separate two rooms even when their edge coordinates agree.
        for (edge in level.boundaries) {
          if (edge.neighbor == null || faces.get(edge.owner) != edge.face) continue;
          final contact = storey.boundaries.find(b -> b.owner == edge.owner && b.neighbor == edge.neighbor
            && b.face == edge.face);
          if (contact == null) return Err('Lost contact between #${edge.owner} and #${edge.neighbor}');
        }
      }
    }
    if (preserve) {
      for (before in plan.levels) {
        final after = candidate.levels.find(l -> l.id == before.id);
        if (after == null || !Topology.sameFootprint(before.boundaries, after.boundaries))
          return Err('Move changes the footprint of ${before.label}');
      }
    }
    return Ok(candidate);
  }
}
