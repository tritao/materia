package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Storey;

internal class Skirting {
  public static function resolve(building:Building, input:BuildingInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (spec in input.level) {
      final found = building.storeys.find(l -> l.id == spec.header.id);
      if (found == null) return Err("Missing skirting level");
      final level:Storey = found;
      function add(id:String, key:Null<String>, mm:std.schema.Quantity):Result<Bool, String> {
        if (key == null) return Ok(true);
        final assembly = assemblies.get(key);
        if (assembly == null || assembly.layers.length != 1 || assembly.wallContribution != "")
          return Err('Choose a single-layer skirting assembly for room #$id');
        final height = try Plan.mm(mm, id + ".skirtingHeight", true);
        final floor = building.floorFinishes.get(id);
        final ceiling = building.roomCeilings.get(id);
        final base = floor == null ? 0.0 : floor[0].height;
        final limit = ceiling == null ? level.clearHeight : ceiling[0].bottom - level.elevation;
        if (base + height > limit) return Err('Skirting exceeds the clear height in room #$id');
        final runs = RoomFaces.collect(level, id, base + height);
        final polygon = level.polygons.find(p -> p.id == id);
        final room = level.spaces.find(s -> s.id == id);
        if (polygon == null && room == null) return Ok(true);
        final label = polygon?.label ?? room?.label ?? id;
        final depth = assembly.thickness;
        final board = assembly.layers[0];
        // Polygon solids stack vertically. Keep the actual board depth on
        // the part for the material takeoff.
        final solid = Assembly(key, assembly.label, height, [Layer(board.id, board.material, height,
          definition: board.definition, origin: board.origin)]);
        final parts:Array<PolygonPart> = [];
        for (r in runs) {
          final a = r.front(r.a, depth, runs);
          final b = r.front(r.b, depth, runs);
          if ((b.x - a.x) * (r.b.x - r.a.x) + (b.y - a.y) * (r.b.y - r.a.y) <= 0)
            return Err('Skirting is too thick for a wall return in room #$id');
          final path = [r.a, r.b, b, a];
          if (PolygonRoom.area(path) < 0) path.reverse();
          parts.push(PolygonPart(id + ":derived:skirting-" + parts.length, label + " / Skirting", true,
            path, level.elevation + base, height, r.a, r.b, depth, assembly: solid));
        }
        if (parts.length == 0) return Err('No wall faces for skirting in room #$id');
        building.skirtings.set(id, parts);
        return Ok(true);
      }
      for (r in spec.space) _ = try add(try Plan.identity(r.header), r.skirtingAssembly, r.skirtingHeight);
      for (r in spec.room) _ = try add(try Plan.identity(r.header), r.skirtingAssembly, r.skirtingHeight);
      for (r in spec.polygonRoom) _ = try add(try Plan.identity(r.header), r.skirtingAssembly, r.skirtingHeight);
    }
    return Ok(true);
  }
}
