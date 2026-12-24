package archkit;

import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.PolygonMat;
import bimkit.core.PolygonRoom;
import bimkit.core.PolygonRoom.Corner;
import bimkit.core.PolygonRoom.PolygonPart;

/** Waterproofing, insulation and coatings applied to the outer raft face.
    Courses run the full height of the edge and mitre at every corner. */
internal class RaftEdging {
  public static function resolve(building:Building, input:BuildingInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (source in input.level) if (source.raftEdgeAssembly != "") {
      final raft = building.raft;
      if (raft == null
        || raft.spec.level != source.header.id) return Err("A raft edge assembly needs a raft on its level");
      final assembly = assemblies.get(source.raftEdgeAssembly);
      if (assembly == null || assembly.wallContribution != "")
        return Err('Choose a layered assembly for the raft edge, not "${source.raftEdgeAssembly}"');
      final level = building.storeys.find(l -> l.id == raft.spec.level) ?? throw new Exception("Missing raft level");
      final loops = level.polygons.length > 0 ? (try PolygonMat.outline(level.polygons))
        : [for (loop in try level.perimeters())[for (p in loop.points) new Corner("", "", p.x, p.y)]];
      final height = raft.top - raft.bottom;
      var reach = raft.spec.projection * 1.0;
      for (layer in assembly.layers) {
        final inner = try PolygonMat.offset(loops, reach);
        reach += layer.thickness;
        final outer = try PolygonMat.offset(loops, reach);
        // Polygon solids stack vertically. The part keeps the course thickness for the takeoff.
        final solid = new Assembly(assembly.id, assembly.label, height, [new Layer(layer.id, layer.material, height,
          definition: layer.definition, origin: layer.origin)]);
        for (i in 0...inner.length) for (j in 0...inner[i].length) {
          final next = (j + 1) % inner[i].length;
          final a = inner[i][j], b = inner[i][next];
          final path = [a, b, outer[i][next], outer[i][j]];
          if (PolygonRoom.area(path) < 0) path.reverse();
          building.raftEdge.push(new PolygonPart(level.id + ":derived:plinth-" + building.raftEdge.length,
            "Raft edge / " + layer.material, true, path, raft.bottom, height, a, b, layer.thickness, assembly: solid));
        }
      }
    }
    return Ok(true);
  }
}
