package materia.arch;

import materia.arch.BuildingRoomInput.FurnitureInput;
import materia.arch.BuildingRoomInput.LevelInput;
import materia.bim.core.FootprintPart;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

private typedef PlacedFurniture = {
  final label:String;
  final bounds:FootprintPart;
  final role:String;
  final face:String;
  final backward:Bool;
}

/**
 * Resolves room furniture after wall assemblies are known, supporting both
 * primary-space coordinates (`x`/`y`) and interior-face anchoring (`face`,
 * `along`/`fromEnd`, `clearance`, and `after` run chaining).
 */
internal class FurnitureLayout {
  public static function resolve(storey:Storey, spec:LevelInput):Result<Void, String> {
    for (sInput in spec.space) {
      if (sInput.furniture.length == 0) continue;
      final spaceId = try Plan.identity(sInput.header);
      final room = storey.spaces.find(s -> s.id == spaceId);
      if (room == null || room.furniture.length > 0) continue;
      try placeSpace(room, storey.walls, sInput.furniture);
    }
    return Ok();
  }

  static function placeSpace(room:Space, walls:Array<Wall>, items:Array<FurnitureInput>):Result<Void, String> {
    final primary = room.parts[0];
    final rx = primary.x;
    final ry = primary.y;
    final rw = primary.width;
    final rd = primary.depth;
    final byId:Map<String, FurnitureInput> = [];
    final order:Array<String> = [];
    for (item in items) {
      final key = try Plan.identity(item.header);
      byId.set(key, item);
      order.push(key);
    }

    function wallInset(face:String, lo:Float, hi:Float):Int {
      var inset = 0.0;
      for (w in walls) {
        switch face {
          case "west":
            if (!w.vertical || w.x != rx) continue;
            if (!((w.owner == room.id && w.face == "west") || (w.neighbor == room.id && w.face == "east"))) continue;
            if (w.endY() <= lo || w.y >= hi) continue;
            inset = Math.max(inset, w.right() - rx);
          case "east":
            if (!w.vertical || w.x != rx + rw) continue;
            if (!((w.owner == room.id && w.face == "east") || (w.neighbor == room.id && w.face == "west"))) continue;
            if (w.endY() <= lo || w.y >= hi) continue;
            inset = Math.max(inset, (rx + rw) - w.left());
          case "south":
            if (w.vertical || w.y != ry) continue;
            if (!((w.owner == room.id && w.face == "south") || (w.neighbor == room.id && w.face == "north"))) continue;
            if (w.endX() <= lo || w.x >= hi) continue;
            inset = Math.max(inset, w.top() - ry);
          case "north":
            if (w.vertical || w.y != ry + rd) continue;
            if (!((w.owner == room.id && w.face == "north") || (w.neighbor == room.id && w.face == "south"))) continue;
            if (w.endX() <= lo || w.x >= hi) continue;
            inset = Math.max(inset, (ry + rd) - w.bottom());
          default:
        }
      }
      return Math.ceil(inset);
    }

    function cornerInset(hostFace:String, endFace:String):Int {
      return switch [hostFace, endFace] {
        case ["north", "west" | "east"]: wallInset(endFace, ry + rd - 1, ry + rd);
        case ["south", "west" | "east"]: wallInset(endFace, ry, ry + 1);
        case ["west", "south" | "north"]: wallInset(endFace, rx, rx + 1);
        case ["east", "south" | "north"]: wallInset(endFace, rx + rw - 1, rx + rw);
        default: 0;
      };
    }

    final resolved:Map<String, PlacedFurniture> = [];
    final active:Array<String> = [];

    function place(key:String):Result<PlacedFurniture, String> {
      final cached = resolved.get(key);
      if (cached != null) return Ok(cached);
      final item = byId.get(key);
      if (item == null) return Err('Furniture #$key must follow furniture in the same space #${room.id}');
      if (active.contains(key)) return Err('Furniture #$key follows itself');
      active.push(key);

      final w = try Plan.mm(item.width, key, true);
      final d = try Plan.mm(item.depth, key, true);
      final clearance = try Plan.mm(item.clearance, key);
      if (clearance < 0) return Err('Furniture #$key clearance cannot be negative');

      final anchored = item.face != "" || item.after != null;
      var fx = 0;
      var fy = 0;
      var effFace = "";
      var backward = false;

      if (!anchored) {
        if (item.along != null || item.fromEnd != null || clearance != 0)
          return Err('Furniture #$key requires face or after to use along, fromEnd or clearance');
        final dx = try Plan.mm(item.x, key);
        final dy = try Plan.mm(item.y, key);
        if (dx < 0 || dy < 0 || dx > rw - w || dy > rd - d)
          return Err('Furniture #$key exceeds primary space #${room.id}');
        fx = rx + dx;
        fy = ry + dy;
      } else {
        if (item.x.amount != 0 || item.y.amount != 0)
          return Err('Furniture #$key cannot mix x/y with face or after');
        if (item.along != null && item.fromEnd != null)
          return Err('Furniture #$key cannot specify both along and fromEnd');
        final afterId = item.after;
        if (afterId != null) {
          if (item.fromEnd != null) return Err('Furniture #$key cannot use fromEnd together with after');
          final prev = try place(afterId);
          if (prev.face == "") return Err('Furniture #$key using after must follow a face-anchored item');
          if (item.face != "" && item.face != prev.face)
            return Err('Furniture #$key face "${item.face}" conflicts with #$afterId face "${prev.face}"');
          effFace = prev.face;
          backward = prev.backward;
          final gap = item.along == null ? 0 : try Plan.mm(item.along, key);
          if (effFace == "north" || effFace == "south") {
            fx = backward ? prev.bounds.x - gap - w : prev.bounds.east() + gap;
            final inset = wallInset(effFace, fx, fx + w);
            fy = effFace == "north" ? ry + rd - inset - clearance - d : ry + inset + clearance;
          } else {
            fy = backward ? prev.bounds.y - gap - d : prev.bounds.north() + gap;
            final inset = wallInset(effFace, fy, fy + d);
            fx = effFace == "east" ? rx + rw - inset - clearance - w : rx + inset + clearance;
          }
        } else {
          effFace = item.face;
          final endOffset = item.fromEnd;
          final startOffset = item.along;
          backward = endOffset != null;
          if (effFace == "north" || effFace == "south") {
            final startCorner = rx + cornerInset(effFace, "west");
            final endCorner = rx + rw - cornerInset(effFace, "east");
            fx = if (endOffset != null) endCorner - (try Plan.mm(endOffset, key)) - w else startCorner
              + (if (startOffset == null) 0 else try Plan.mm(startOffset, key));
            final inset = wallInset(effFace, fx, fx + w);
            fy = effFace == "north" ? ry + rd - inset - clearance - d : ry + inset + clearance;
          } else {
            final startCorner = ry + cornerInset(effFace, "south");
            final endCorner = ry + rd - cornerInset(effFace, "north");
            fy = if (endOffset != null) endCorner - (try Plan.mm(endOffset, key)) - d else startCorner
              + (if (startOffset == null) 0 else try Plan.mm(startOffset, key));
            final inset = wallInset(effFace, fy, fy + d);
            fx = effFace == "east" ? rx + rw - inset - clearance - w : rx + inset + clearance;
          }
        }
        if (fx < rx || fy < ry || fx + w > rx + rw || fy + d > ry + rd)
          return Err('Furniture #$key exceeds primary space #${room.id}');
      }

      _ = active.pop();
      final placed:PlacedFurniture = {
        label: item.header.labels[0],
        bounds: FootprintPart(key, fx, fy, w, d),
        role: item.role,
        face: effFace,
        backward: backward
      };
      resolved.set(key, placed);
      return Ok(placed);
    }

    for (key in order) {
      final item = try place(key);
      for (other in room.furniture) {
        if (item.bounds.overlaps(other.bounds))
          return Err('Furniture #$key overlaps #${other.bounds.id} in space #${room.id}');
      }
      room.furniture.push({label: item.label, bounds: item.bounds, role: item.role});
    }
    return Ok();
  }
}
