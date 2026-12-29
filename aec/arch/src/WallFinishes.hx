package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Building.WallFinish;
import materia.bim.core.Layer;
import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Storey;

/** Layers run from the supporting face towards the room. Keep coverage independent of the mitres. */
internal class WallFinishes {
  public static function resolve(building:Building, input:BuildingInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (spec in input.level) {
      final found = building.storeys.find(l -> l.id == spec.header.id);
      if (found == null) return Err("Missing wall finish level");
      final level:Storey = found;
      function add(id:String, key:Null<String>, label:String):Result<Bool, String> {
        if (key == null) return Ok(true);
        final assembly = assemblies.get(key);
        if (assembly == null || assembly.layers.length == 0 || assembly.wallContribution != "")
          return Err('Choose a layered wall finish assembly for room #$id');
        if (!level.spaces.exists(s -> s.id == id) && !level.polygons.exists(p -> p.id == id)) return Ok(true);
        final floor = building.floorFinishes.get(id);
        final trim = building.skirtings.get(id);
        final ceiling = building.roomCeilings.get(id);
        final bottom = (floor == null ? 0.0 : floor[0].height) + (trim == null ? 0.0 : trim[0].height);
        final top = ceiling == null ? level.clearHeight : ceiling[0].bottom - level.elevation;
        if (top <= bottom) return Err('No clear wall height in room #$id');
        final runs = RoomFaces.collect(level, id, top, bottom);
        if (runs.length == 0) return Err('No wall faces for room #$id');
        final parts:Array<PolygonPart> = [];
        var area = 0.0;
        for (r in runs) {
          final height = r.top - r.bottom;
          final dx = r.b.x - r.a.x;
          final dy = r.b.y - r.a.y;
          area += Math.sqrt(dx * dx + dy * dy) * height;
          var a = r.a;
          var b = r.b;
          var depth = 0.0;
          for (layer in assembly.layers) {
            depth += layer.thickness;
            final c = r.front(r.b, depth, runs);
            final d = r.front(r.a, depth, runs);
            if ((c.x - d.x) * dx + (c.y - d.y) * dy <= 0)
              return Err('Wall finish is too thick for a return in room #$id');
            final path = [a, b, c, d];
            if (PolygonRoom.area(path) < 0) path.reverse();
            // The polygon carries the layer depth in plan and extrudes vertically.
            final solid = Assembly(key, assembly.label, height, [Layer(layer.id, layer.material, height,
              definition: layer.definition, origin: layer.origin)]);
            parts.push(PolygonPart(id + ":derived:lining-" + parts.length, label + " / " + layer.material, true,
              path, level.elevation + r.bottom, height, a, b, layer.thickness, assembly: solid));
            a = d;
            b = c;
          }
        }
        building.wallFinishes.set(id, WallFinish(assembly, parts, area));
        return Ok(true);
      }
      for (r in spec.space) _ = try add(try Plan.identity(r.header), r.wallFinish, r.header.labels[0]);
      for (r in spec.room) _ = try add(try Plan.identity(r.header), r.wallFinish, r.header.labels[0]);
      for (r in spec.polygonRoom) _ = try add(try Plan.identity(r.header), r.wallFinish, r.header.labels[0]);
    }
    return Ok(true);
  }
}
