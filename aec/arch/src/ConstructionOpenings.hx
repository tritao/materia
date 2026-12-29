package materia.arch;

import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingOpeningInput.WindowInput;
import materia.arch.ConstructionContext.HostedDoor;
import materia.arch.ConstructionContext.HostedWindow;
import materia.arch.ConstructionContext.MaterialLinks;
import materia.bim.core.Boundary;
import materia.bim.core.Opening;

private typedef SpaceOpeningSpec = {
  final id:String;
  final face:String;
  final width:Int;
  final along:Null<std.schema.Quantity>;
  final fromEnd:Null<std.schema.Quantity>;
}

/** Doors and windows on walls, including those that a space places on one of its faces. */
internal class ConstructionOpenings {
  public static function face(edge:Boundary):String return switch edge.face {
    case East: "east";
    case West: "west";
    case North: "north";
    case South: "south";
  }

  public static function openings(doors:Array<DoorInput>, windows:Array<WindowInput>, length:Int, links:MaterialLinks,
      solver:Null<OpeningConstraints>, inside:Int = 1):Result<Array<Opening>, String> {
    if (solver != null) _ = try solver.prepare(length, doors, windows);
    final result:Array<Opening>= [];
    for (d in doors) {
      final id = try Plan.identity(d.header);
      if (d.face != "") return Err('Opening #$id on a wall cannot specify a face');
      final width = try Plan.mm(d.width, id, true);
      final along = try openingAlong(id, length, width, d.along, d.fromEnd);
      result.push(try doorOpening(d, length, along, links, solver, inside));
    }
    for (w in windows) {
      final id = try Plan.identity(w.header);
      if (w.face != "") return Err('Opening #$id on a wall cannot specify a face');
      final width = try Plan.mm(w.width, id, true);
      final along = try openingAlong(id, length, width, w.along, w.fromEnd);
      result.push(try windowOpening(w, length, along, links, solver, inside));
    }
    return Ok(result);
  }

  static function openingAlong(id:String, length:Int, width:Int, along:Null<std.schema.Quantity>,
      fromEnd:Null<std.schema.Quantity>):Result<Int, String> {
    if (along != null && fromEnd != null) return Err('Opening #$id cannot specify both along and fromEnd');
    if (fromEnd != null) return Ok(length - width - (try Plan.mm(fromEnd, id)));
    if (along != null) return Plan.mm(along, id);
    return Err('Opening #$id requires along or fromEnd');
  }

  public static function doorOpening(d:DoorInput, length:Int, along:Int, links:MaterialLinks,
      solver:Null<OpeningConstraints>, inside:Int):Result<Opening, String> {
    final id = try Plan.identity(d.header);
    final trim = materia.bim.core.DoorTrim(d.interiorCasing, d.exteriorCasing, try Plan.mm(d.casingWidth, id, true),
      try Plan.mm(d.casingDepth, id, true), d.casingFinish, d.threshold, try Plan.mm(d.thresholdThickness, id, true),
      try Plan.mm(d.thresholdRecess, id), d.thresholdFinish);
    final width = try Plan.mm(d.width, id, true);
    final at = solver == null ? along : try solver.along(id, length, width, along);
    return Ok(Opening(id, d.header.labels[0], "door", at, width,
      try Plan.mm(d.height, id, true), 0, try Plan.mm(d.frameWidth, id), 0, 0, d.operation, d.openPercent,
      d.frameFinish, d.hinge, "turn", inside, d.handle,
      try Plan.mm(d.frameDepth, id), d.framePosition, try Plan.mm(d.setback, id),
      try Plan.mm(d.lintelHeight, id), try Plan.mm(d.lintelBearing, id), trim:, steelReinforced: d.steelReinforced,
      materials: MaterialLibrary.openingMaterials(links, d.frameMaterial, d.panelMaterial, d.trimMaterial,
      d.casingMaterial, d.thresholdMaterial),
      shadeProjection: try Plan.mm(d.shadeProjection, id), panelThickness: try Plan.mm(d.panelThickness, id),
      installationGap: try Plan.mm(d.installationGap, id),
      bracketPitch: try Plan.mm(d.bracketPitch, id), workshop: d.fitted == "workshop"));
  }

  public static function windowOpening(w:WindowInput, length:Int, along:Int, links:MaterialLinks,
      solver:Null<OpeningConstraints>, inside:Int):Result<Opening, String> {
    final id = try Plan.identity(w.header);
    final width = try Plan.mm(w.width, id, true);
    final at = solver == null ? along : try solver.along(id, length, width, along);
    return Ok(Opening(id, w.header.labels[0], "window", at, width,
      try Plan.mm(w.height, id, true), try Plan.mm(w.sill, id),
      try Plan.mm(w.frameWidth, id), w.mullions, w.transoms, w.operation, w.openPercent,
      w.frameFinish, w.hinge, w.openingMode, inside, "none",
      try Plan.mm(w.frameDepth, id), w.framePosition, try Plan.mm(w.setback, id),
      try Plan.mm(w.lintelHeight, id), try Plan.mm(w.lintelBearing, id), try Plan.mm(w.sillThickness, id),
      try Plan.mm(w.sillProjection, id), steelReinforced: w.steelReinforced,
      materials: MaterialLibrary.openingMaterials(links, w.frameMaterial, w.panelMaterial, w.trimMaterial),
      shadeProjection: try Plan.mm(w.shadeProjection, id), panelThickness: try Plan.mm(w.panelThickness, id),
      installationGap: try Plan.mm(w.installationGap, id),
      bracketPitch: try Plan.mm(w.bracketPitch, id), workshop: w.fitted == "workshop"));
  }

  public static function collectHostedOpenings(level:Layout, input:BuildingInput):Result<{
    doors:Map<Int, Array<HostedDoor>>,
    windows:Map<Int, Array<HostedWindow>>
  }, String> {
    final hostedDoors = Map<Int, Array<HostedDoor>>();
    final hostedWindows = Map<Int, Array<HostedWindow>>();
    final levelSpec = input.level.find(l -> l.header.id == level.id);
    if (levelSpec != null) {
      for (sInput in levelSpec.space) {
        if (sInput.door.length == 0 && sInput.window.length == 0) continue;
        final spaceId = try Plan.identity(sInput.header);
        final room = level.spaces.find(r -> r.id == spaceId);
        if (room == null) continue;
        final primary = room.parts[0];
        for (d in sInput.door) {
          final doorId = try Plan.identity(d.header);
          final assigned = try assignSpaceOpening(level, spaceId, primary, {
            id: doorId,
            face: d.face,
            width: try Plan.mm(d.width, doorId, true),
            along: d.along,
            fromEnd: d.fromEnd
          });
          var list = hostedDoors.get(assigned.index);
          if (list == null) {
            list = [];
            hostedDoors.set(assigned.index, list);
          }
          list.push({door: d, along: assigned.localAlong, inside: assigned.inside});
        }
        for (w in sInput.window) {
          final windowId = try Plan.identity(w.header);
          final assigned = try assignSpaceOpening(level, spaceId, primary, {
            id: windowId,
            face: w.face,
            width: try Plan.mm(w.width, windowId, true),
            along: w.along,
            fromEnd: w.fromEnd
          });
          var list = hostedWindows.get(assigned.index);
          if (list == null) {
            list = [];
            hostedWindows.set(assigned.index, list);
          }
          list.push({window: w, along: assigned.localAlong, inside: assigned.inside});
        }
      }
    }
    return Ok({doors: hostedDoors, windows: hostedWindows});
  }

  static function assignSpaceOpening(level:Layout, spaceId:String, primary:materia.bim.core.FootprintPart,
      spec:SpaceOpeningSpec):Result<{
        index:Int,
        localAlong:Int,
        inside:Int
      }, String> {
    final openingId = spec.id;
    final openingFace = spec.face;
    final width = spec.width;
    final along = spec.along;
    final fromEnd = spec.fromEnd;
    if (openingFace == "") return Err('Opening #$openingId inside space #$spaceId requires a face');
    if (along != null && fromEnd != null) return Err('Opening #$openingId cannot specify both along and fromEnd');
    if (along == null && fromEnd == null) return Err('Opening #$openingId requires along or fromEnd');
    final opp = WallFace.oppositeFace(openingFace);
    final vertical = openingFace == "east" || openingFace == "west";
    final faceStart = vertical ? primary.y : primary.x;
    final faceEnd = vertical ? primary.north() : primary.east();
    var pos = 0;
    if (fromEnd != null) pos = faceEnd - width - (try Plan.mm(fromEnd, openingId));
    else if (along != null) pos = faceStart + (try Plan.mm(along, openingId));
    else return Err('Opening #$openingId requires along or fromEnd');
    final matching:Array<Int> = [];
    for (ei in 0...level.boundaries.length) {
      final edge = level.boundaries[ei];
      final side = face(edge);
      if ((edge.owner == spaceId && side == openingFace)
        || ((edge.neighbor ?? "") == spaceId && side == opp)) {
        matching.push(ei);
      }
    }
    if (matching.length == 0)
      return Err('Space #$spaceId has no boundary on its $openingFace face for opening #$openingId');
    var target = -1;
    for (ei in matching) {
      final edge = level.boundaries[ei];
      final eStart = vertical ? edge.y1 : edge.x1;
      final eEnd = vertical ? edge.y2 : edge.x2;
      if (pos >= eStart && pos + width <= eEnd) {
        target = ei;
        break;
      }
    }
    if (target < 0) {
      if (matching.length == 1) target = matching[0];
      else return Err('Opening #$openingId on $openingFace face of space #$spaceId does not fit within any boundary wall segment');
    }
    final edge = level.boundaries[target];
    final eStart = vertical ? edge.y1 : edge.x1;
    return Ok({
      index: target,
      localAlong: pos - eStart,
      inside: openingFace == "north" || openingFace == "west" ? -1 : 1
    });
  }
}
