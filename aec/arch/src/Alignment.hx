package materia.arch;

import materia.arch.BuildingRoomInput.AlignmentInput;
import materia.arch.DrivingDimension.DimensionReference;
import materia.bim.core.Boundary.Face;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import std.json.Json;

private typedef End = {level:Storey, room:Space, face:Face, key:String, at:Int}
private typedef Link = {source:End, target:End, rule:DrivingDimension}

/** Directed offsets of rectangular room edges in building coordinates. */
class Alignment {
  static function name(face:Face):String return switch face {
    case East: "east";
    case West: "west";
    case North: "north";
    case South: "south";
  };

  static function parse(value:String):Result<Face, String> return switch value {
    case "east": Ok(East);
    case "west": Ok(West);
    case "north": Ok(North);
    case "south": Ok(South);
    default: Err('Invalid alignment side "$value"');
  };

  static function vertical(face:Face):Bool return face == East || face == West;

  static function endpoint(plan:Plan, id:String, face:Face):Result<End, String> {
    for (level in plan.levels) {
      for (room in level.spaces) {
        if (room.id == id) {
          if (room.parts.length != 1 || plan.followsWalls(id))
            return Err('Alignment requires an explicit rectangular space #$id');
          // Both sides of a divider and all branches at a T junction share one node.
          var key = id + ":" + name(face);
          for (other => side in RoomResize.connected(level, room, face)) {
            final alias = other + ":" + name(side);
            if (alias < key) key = alias;
          }
          return Ok({level: level, room: room, face: face, key: key, at: RoomResize.coordinate(room, face)});
        }
      }
    }
    return Err('Missing aligned space #$id. Unlink before deleting it');
  }

  static function ordered(plan:Plan):Result<Array<Link>, String> {
    final links = Map<String, Link>();
    final rules:Array<DrivingDimension> = [];
    for (level in plan.binding.value.level) {
      for (item in level.align) {
        final id = try Plan.identity(item.header);
        final source = try endpoint(plan, item.driver, try parse(item.side));
        final target = try endpoint(plan, item.room, try parse(item.header.labels[0]));
        if (target.level.id != level.header.id || target.level.id == source.level.id)
          return Err('Alignment #$id must reference another storey from the follower storey');
        if (vertical(source.face) != vertical(target.face)) return Err('Alignment #$id needs parallel edges');
        final rule = DrivingDimension(id, DimensionReference(item.driver, item.side, source.key),
          DimensionReference(item.room, item.header.labels[0], target.key), try Plan.mm(item.offset, id));
        links.set(id, {source: source, target: target, rule: rule});
        rules.push(rule);
      }
    }
    final result:Array<Link> = [];
    for (rule in try DrivingDimension.ordered(rules)) {
      final link = links.get(rule.id);
      if (link == null) return Err("Missing aligned edge");
      result.push(link);
    }
    return Ok(result);
  }

  internal static function validate(plan:Plan):Result<Plan, String> {
    for (link in try ordered(plan)) {
      if (link.rule.desired(link.source.at) != link.target.at)
        return Err('Move the driver #${link.source.room.id} or unlink #${link.target.room.id} first');
    }
    return Ok(plan);
  }

  internal static function follow(base:Plan, proposed:Plan):Result<Plan, String> {
    var current = proposed;
    for (link in try ordered(proposed)) {
      final source = try endpoint(current, link.source.room.id, link.source.face);
      final target = try endpoint(current, link.target.room.id, link.target.face);
      final desired = link.rule.desired(source.at);
      if (desired == target.at) continue;
      if (desired < -2147483648.0 || desired > 2147483647.0) return Err("Edge offset outside coordinate range");
      final previous = try endpoint(base, target.room.id, target.face);
      if (target.at != previous.at) return Err('Move the driver #${source.room.id} or unlink #${target.room.id} first');
      final shared = RoomResize.shared(target.level, target.room.id, target.face);
      // Never rewrite a third room through an alias on the follower.
      current = try RoomResize.edit(current, target.room.id, target.face, (desired).toInt(), shared, true);
      if ((try endpoint(current, source.room.id, source.face)).at != source.at)
        return Err("Alignment would move its own driver");
    }
    return Ok(current);
  }

  static function find(plan:Plan, room:String, face:Face):Null<AlignmentInput> {
    for (level in plan.binding.value.level) {
      for (item in level.align) {
        if (item.room == room && item.header.labels[0] == name(face)) return item;
      }
    }
    return null;
  }

  public static function linked(plan:Plan, room:String, face:Face):Bool return find(plan, room, face) != null;

  public static function link(plan:Plan, room:String, face:Face, driver:String, side:Face):Result<Plan, String> {
    final target = try endpoint(plan, room, face);
    final parent = plan.binding.document.byId(target.level.id);
    if (parent == null) return Err("Missing follower storey");
    final id = Authoring.allocator(plan)();
    final text =
      'align "${name(face)}" #$id { room = ${Json.print(Text(room))} driver = ${Json.print(Text(driver))} side = "${name(side)}" }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(parent, text)]));
  }

  /** Match the edge under the handle, preferring the same side of a shared seam. */
  public static function toggle(plan:Plan, room:String, face:Face, reference:Null<Storey>):Result<Plan, String> {
    final existing = find(plan, room, face);
    if (existing != null) {
      final block = plan.binding.document.byId(try Plan.identity(existing.header));
      if (block == null) return Err("Missing alignment");
      return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
    }
    if (reference == null) return Err("Choose a reference level first");
    final target = try endpoint(plan, room, face);
    final s = target.room;
    final middle = vertical(face) ? s.y + s.depth / 2 : s.x + s.width / 2;
    for (side in [face, RoomResize.opposite(face)]) {
      for (other in reference.spaces) {
        if (other.parts.length != 1 || plan.followsWalls(other.id)
          || RoomResize.coordinate(other, side) != target.at) {
          continue;
        }
        if (vertical(face) ? middle >= other.y && middle < other.north() : middle >= other.x && middle < other.east())
          return link(plan, room, face, other.id, side);
      }
    }
    return Err("Snap this handle onto a reference room edge first");
  }
}
