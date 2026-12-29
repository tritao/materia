package materia.arch;

import materia.bim.core.Building;

/** Service boxes and service frames placed against the walls of a building. */
internal class ConstructionServices {
  public static function serviceFrames(building:Building, input:BuildingInput,
      ?framing:FramingExtension):Result<Void, String> {
    for (f in input.serviceFrame) {
      final id = try Plan.identity(f.header);
      final at = try WallFace.footprint(building.storeys, id, f.wall, f.space, {
        along: try Plan.mm(f.along, id),
        width: try Plan.mm(f.width, id, true),
        near: 0,
        far: try Plan.mm(f.depth, id, true)
      });
      final level = at.level;
      final height = try Plan.mm(f.height, id, true);
      if (height > level.clearHeight) return Err('Service frame #$id is taller than its storey');
      final rails = [for (z in f.rails) try Plan.mm(z, id, true)];
      building.serviceFrames.push(materia.bim.core.ServiceFrame(id, f.header.labels[0], level.id, at.x, at.y,
        at.width, at.depth, height, level.elevation, at.face, f.profile, try Plan.mm(f.spacing, id, true), rails));
    }
    return framing?.validateServiceFrames(building) ?? Ok();
  }

  public static function serviceBoxes(building:Building, input:BuildingInput,
      wallIds:Map<String, String>):Result<Void, String> {
    function add(b:materia.arch.BuildingMepInput.ServiceBoxInput, parentWall:Null<String>,
        parentSpace:Null<String>):Result<Void, String> {
      final id = try Plan.identity(b.header);
      if (parentWall != null && b.wall != null && (wallIds.get(b.wall) ?? b.wall) != parentWall)
        return Err('Service box #$id wall conflicts with its parent wall #$parentWall');
      if (parentSpace != null && b.space != null && b.space != parentSpace)
        return Err('Service box #$id space conflicts with its parent space #$parentSpace');
      final effSpace = b.space ?? parentSpace;
      var effWall = b.wall != null ? (wallIds.get(b.wall) ?? b.wall) : parentWall;
      var effAlong = try Plan.mm(b.along, id);
      final boxWidth = try Plan.mm(b.width, id, true);
      if (b.face != "") {
        if (effWall != null) return Err('Service box #$id cannot specify both wall and face');
        if (effSpace == null) return Err('Service box #$id with face "${b.face}" needs a space');
        final hosted = try WallFace.onSpaceFace(building.storeys, effSpace, b.face, effAlong, null, boxWidth, id);
        effWall = hosted.wall.id;
        effAlong = hosted.along;
      }
      if (effWall == null) return Err('Service box #$id requires a wall or face');
      // The front is flush with the face, so the box fills the wall behind it.
      final at = try WallFace.footprint(building.storeys, id, effWall, effSpace, {
        along: effAlong,
        width: boxWidth,
        near: -(try Plan.mm(b.depth, id, true)),
        far: 0
      });
      if (b.spaces < 0) return Err('Service box #$id has negative spaces');
      building.serviceBoxes.push(materia.bim.core.ServiceBox(id, b.header.labels[0], at.level.id, at.x, at.y,
        at.level.elevation + (try Plan.mm(b.z, id)), at.width, at.depth, try Plan.mm(b.height, id, true), b.spaces));
      return Ok();
    }
    for (b in input.serviceBox) try add(b, null, null);
    for (w in input.wall) {
      final wId = try Plan.identity(w.header);
      final physical = wallIds.get(wId) ?? wId;
      for (b in w.serviceBox) try add(b, physical, null);
    }
    for (l in input.level) {
      for (s in l.space) {
        final sId = try Plan.identity(s.header);
        for (b in s.serviceBox) try add(b, null, sId);
      }
    }
    return Ok();
  }
}
