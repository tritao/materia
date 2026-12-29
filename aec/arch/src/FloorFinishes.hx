package materia.arch;

import materia.arch.BuildingRoomInput.LevelInput;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Opening;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.PolygonRoom;
import materia.bim.core.Storey;

/** Non-structural layers run upwards from the storey datum. The same
    clear polygons feed the solid model, section and material takeoff. */
internal class FloorFinishes {
  static function finishes(spec:LevelInput):Result<Map<String, String>, String> {
    final assignments:Map<String, String> = [];
    function assign(room:String, finish:Null<String>):Void if (finish != null) assignments.set(room, finish);
    for (r in spec.space) assign(try Plan.identity(r.header), r.floorFinish);
    for (r in spec.room) assign(try Plan.identity(r.header), r.floorFinish);
    for (r in spec.polygonRoom) assign(try Plan.identity(r.header), r.floorFinish);
    return Ok(assignments);
  }

  static function roomAt(level:Storey, x:Float, y:Float):String
    return PlanDrawing.room(level, x, y)?.id
      ?? level.polygons.find(p -> PolygonRoom.contains(p.corners, x, y))?.id ?? "";

  /** Resolve the opening base after room enclosure and horizontal constraints,
      before wall validation, section cuts and threshold pockets. */
  public static function placeDoors(level:Storey, spec:LevelInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    final ids = try finishes(spec);
    if (!ids.keys().hasNext()) return Ok(true);
    function height(room:String):Int {
      final assembly = assemblies.get(ids.get(room) ?? "");
      return assembly == null ? 0 : Math.round(assembly.thickness);
    }
    function place(cuts:Array<Opening>, i:Int, a:String, b:String):Void {
      final left = height(a);
      final right = height(b);
      final base = left > right ? left : right;
      final step = if (a == "" || b == "") 0 else if (left > right) left - right else right - left;
      final door = cuts[i];
      if (door.sill != base || door.floorStep != step) cuts[i] = door.onFloor(base, step);
    }
    for (wall in level.walls) {
      for (i in 0...wall.openings.length) {
        final door = wall.openings[i];
        if (door.kind != "door") continue;
        if (!wall.independent()) {
          place(wall.openings, i, wall.owner, wall.neighbor);
          continue;
        }
        final u = door.along + door.width / 2;
        final x = wall.x + (wall.vertical ? 0 : u);
        final y = wall.y + (wall.vertical ? u : 0);
        final dx = wall.vertical ? 0.5 : 0.0;
        final dy = wall.vertical ? 0.0 : 0.5;
        place(wall.openings, i, roomAt(level, x - dx, y - dy), roomAt(level, x + dx, y + dy));
      }
    }
    for (room in level.polygons) {
      for (part in room.parts) {
        for (i in 0...part.openings.length) {
          final door = part.openings[i];
          if (door.kind != "door") continue;
          final u = door.along + door.width / 2;
          final a = part.point(u, 0.5);
          final b = part.point(u, -0.5);
          final peer = level.polygons.find(p -> p.id != room.id
            && (PolygonRoom.contains(p.corners, a.x, a.y) || PolygonRoom.contains(p.corners, b.x, b.y)));
          place(part.openings, i, room.id, peer?.id ?? "");
        }
      }
    }
    return Ok(true);
  }

  public static function resolve(building:Building, input:BuildingInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (spec in input.level) {
      final found = building.storeys.find(l -> l.id == spec.header.id);
      if (found == null) return Err("Missing room level");
      final level:Storey = found;
      function surfaces(id:String, floor:Null<String>, ceiling:Null<String>,
          height:std.schema.Quantity):Result<Bool, String> {
        final polygon = level.polygons.find(p -> p.id == id);
        final room = level.spaces.find(s -> s.id == id);
        if (polygon == null && room == null) return Ok(true); // Deferred enclosure during a wall edit.
        var base = 0.0;
        for (upper in [false, true]) {
          final key = upper ? ceiling : floor;
          if (key == null) continue;
          final kind = upper ? "ceiling" : "floor finish";
          final selected = assemblies.get(key);
          if (selected == null) return Err('Unknown $kind #$key for room #$id');
          final assembly:Assembly = selected;
          if (assembly.wallContribution != "") return Err('Choose a layered $kind without wall framing');
          final available = level.clearHeight - base - assembly.thickness;
          if (available <= 0) return Err('The $kind leaves no clear height in room #$id');
          if (upper) {
            final requested = try Plan.mm(height, id + ".ceilingHeight");
            if (requested < 0 || requested > available)
              return Err('Ceiling in room #$id must fit within $available mm above the finished floor');
            base += requested == 0 ? Math.min(2400, available) : requested;
          }
          final parts:Array<PolygonPart> = [];
          function add(label:String, path:Array<Corner>):Void {
            final tag = upper ? ":derived:ceiling-" : ":derived:finish-";
            final title = label + (upper ? " / Ceiling / " : " / ") + assembly.label;
            parts.push(PolygonPart(id + tag + parts.length, title, true, path, level.elevation + base,
              assembly.thickness, path[0], path[1], 0, assembly:));
          }
          if (polygon != null) add(polygon.label, polygon.inner);
          else if (room != null) {
            // The ceiling above a stairwell belongs to its upper room.
            final cuts = [for (s in building.stairs) if (s.bottomRoom == id || (!upper && s.topRoom == id))
              for (p in s.parts(level.id)) p];
            if (!upper) {
              for (hole in spec.floorVoid) cuts.push(try HorizontalLayout.opening(hole));
            }
            final measure = FloorMeasure.fromWalls(room, level.walls, cuts);
            for (p in measure.parts) {
              if (upper) {
                for (panel in level.ceilings) {
                  final q = panel.part;
                  final z = panel.base(0);
                  if (p.west < q.east() && p.east > q.x && p.south < q.north() && p.north > q.y
                    && base < z + panel.thickness && base + assembly.thickness > z - (panel.ceiling?.board() ?? 0)) {
                    return Err('Room #$id ceiling overlaps framed ceiling #${panel.id}');
                  }
                }
              }
              add(room.label, [
                Corner("", "", p.west, p.south),
                Corner("", "", p.east, p.south),
                Corner("", "", p.east, p.north),
                Corner("", "", p.west, p.north)
              ]);
            }
          }
          if (parts.length == 0) return Err('Room #$id has no clear area for its $kind');
          if (upper) building.roomCeilings.set(id, parts);
          else building.floorFinishes.set(id, parts);
          base += assembly.thickness;
        }
        return Ok(true);
      }
      for (r in spec.space) {
        if (r.floorFinish != null || r.ceilingAssembly != null)
          _ = try surfaces(try Plan.identity(r.header), r.floorFinish, r.ceilingAssembly, r.ceilingHeight);
      }
      for (r in spec.room) {
        if (r.floorFinish != null || r.ceilingAssembly != null)
          _ = try surfaces(try Plan.identity(r.header), r.floorFinish, r.ceilingAssembly, r.ceilingHeight);
      }
      for (r in spec.polygonRoom) {
        if (r.floorFinish != null || r.ceilingAssembly != null)
          _ = try surfaces(try Plan.identity(r.header), r.floorFinish, r.ceilingAssembly, r.ceilingHeight);
      }
    }
    return Ok(true);
  }
}
