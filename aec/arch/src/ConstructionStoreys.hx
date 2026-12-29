package materia.arch;

import materia.arch.ConstructionContext.BuildContext;
import materia.arch.ConstructionContext.MaterialLinks;
import materia.arch.FramingExtension.FramingDefaults;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Storeys assembled from resolved walls, polygon rooms and floor slabs. */
internal class ConstructionStoreys {
  public static function buildStorey(levels:Array<Layout>, i:Int, ctx:BuildContext, deferRooms:Null<String>,
      hosts:Map<String, Array<Wall>>):Result<Storey, String> {
    final input = ctx.input;
    final assemblies = ctx.assemblies;
    final links = ctx.links;
    final reuse = ctx.reuse;
    final solver = ctx.solver;
    final systems = ctx.systems;
    final framing = ctx.framing;
    final level = levels[i];
    final existing = reuse?.unchanged?.get(level.id);
    if (existing != null) return Ok(existing);
    final walls = hosts.get(level.id);
    if (walls == null) return Err("Missing wall layout");
    final simple = !level.spaces.exists(s -> s.parts.length > 1);
    var clear = level.height;
    if (i + 1 < levels.length) {
      final above = levels[i + 1];
      final underside = above.elevation - above.slab;
      if (underside <= level.elevation) return Err('Slab above #${level.id} leaves no clear height');
      if (underside < level.elevation + clear) clear = underside - level.elevation;
    }
    for (wall in walls) try ConstructionSteel.validateSteel(wall, systems.exists(wall.assembly.id), framing);
    final slabs:Array<Slab> = [];
    final sourceLevel = input.level.find(l -> l.header.id == level.id);
    final polygons = try buildPolygonRooms(level, sourceLevel, clear, links, solver);
    final storey = Storey(level.id, level.label, level.elevation, level.height, clear, level.spaces,
      level.boundaries, slabs,
      try PolygonClearance.butt(try Junctions.resolve(walls, simple && level.partitions.length == 0), polygons),
      polygons, []);
    if (sourceLevel != null) {
      for (fix in sourceLevel.frameFixing) {
        storey.frameFixings.push(materia.bim.core.Storey.FrameFixing(try Plan.identity(fix.header), fix.frame, fix.rim,
          fix.target, fix.mode));
      }
    }
    for (wall in storey.walls) {
      if (!wall.steelRoofHead
        && (wall.panelBreak != null || wall.backingStuds.length + wall.studOverrides.length > 0)) {
        if (wall.assembly.wallContribution != FramingDefaults.STEEL_CONTRIBUTION)
          return Err('Authored panels and studs on wall #${wall.id} need a steel framing assembly');
        if (framing != null) try framing.validateWallOverrides(wall, storey);
      }
    }
    if (level.id != deferRooms) try Enclosure.resolve(storey, level.rooms);
    try PolygonClearance.check(storey);
    if (sourceLevel != null) {
      try FurnitureLayout.resolve(storey, sourceLevel);
      _ = try FloorFinishes.placeDoors(storey, sourceLevel, assemblies);
      for (wall in storey.walls) {
        for (o in wall.openings) {
          if (o.installationGap > 0
            && (o.installationGap > o.cutBase() || o.installationGap > clear - o.sill - o.height)) {
            return Err('Installation gap exceeds wall height on #${o.id}');
          }
        }
      }
      if (framing != null) {
        for (wall in storey.walls) {
          for (o in wall.openings) {
            if (o.bracketPitch != 0) {
              final issue = framing.openingInstallationProblem(wall, o);
              if (issue != null) return Err('Installation #${o.id}: $issue');
            }
          }
        }
      }
      _ = try DeckLayout.add(storey, input, sourceLevel, assemblies);
    }
    try populateFloorSlabs(storey, level, sourceLevel, slabs, framing);
    if (sourceLevel != null) {
      for (spec in sourceLevel.ceiling) try CeilingLayout.add(storey, spec, framing);
    }
    return Ok(storey);
  }

  static function buildPolygonRooms(level:Layout, sourceLevel:Null<materia.arch.BuildingRoomInput.LevelInput>,
      clear:Int,
      links:MaterialLinks, solver:Null<OpeningConstraints>):Result<Array<materia.bim.core.PolygonRoom>, String> {
    final polygons:Array<materia.bim.core.PolygonRoom> = [];
    if (sourceLevel == null || sourceLevel.polygonRoom.length == 0) return Ok(polygons);
    if (level.floorProfile != "") return Err("Polygon rooms do not support framed floors");
    for (poly in sourceLevel.polygonRoom) {
      final corners:Array<materia.bim.core.PolygonRoom.Corner> = [];
      for (c in poly.corner) {
        final key = try Plan.identity(c.header);
        corners.push(materia.bim.core.PolygonRoom.Corner(key, c.header.labels[0], try Plan.mm(c.x, key),
          try Plan.mm(c.y, key), c.bearing, c.bearingSpans));
      }
      final room = try materia.bim.core.PolygonRoom.create(try Plan.identity(poly.header), poly.header.labels[0],
        corners, {
          thickness: poly.thickness.amount,
          z: level.elevation,
          height: clear,
          slab: level.slab,
          assembly: level.slabAssembly
        });
      for (ci in 0...poly.corner.length) {
        final c = poly.corner[ci];
        final part = room.parts[ci + 1];
        if (c.lengthLock.amount != 0) {
          final length = try Plan.mm(c.lengthLock, part.id + ".lengthLock", true);
          if (Math.round(part.length()) != length)
            return Err('Wall #${part.id} must keep its locked length of ${length} mm');
        }
        if (c.angleLock != 0 && (!c.angleLock.isFinite() || c.angleLock <= 0 || c.angleLock >= 360
          || c.angleLock == 180 || Math.abs(PolygonAngle(room, part).degrees - c.angleLock) > 0.050001)) {
          return Err('Corner #${part.id} must keep its locked angle of ${c.angleLock}°');
        }
        for (cut in try ConstructionOpenings.openings(c.door, c.window, Math.floor(part.length()), links, solver,
          materia.bim.core.PolygonRoom.area(corners) > 0 ? 1 : -1)) {
          part.openings.push(cut);
        }
      }
      polygons.push(room);
    }
    try materia.bim.core.PolygonNetwork.resolve(polygons);
    return Ok(polygons);
  }

  static function populateFloorSlabs(storey:Storey, level:Layout,
      sourceLevel:Null<materia.arch.BuildingRoomInput.LevelInput>, slabs:Array<Slab>,
      ?framing:FramingExtension):Result<Void, String> {
    if (level.slab > 0) {
      for (space in storey.spaces) {
        for (p in space.parts) {
          final panel = Slab("slab-" + p.id, space, level.slab, p, level.slabAssembly, {
            floorProfile: level.floorProfile,
            joistSpacing: level.joistSpacing,
            latticePattern: level.latticePattern,
            latticeDepth: level.latticeDepth,
            braceSpacing: level.braceSpacing,
            floorFoundation: level.floorFoundation,
            turned: sourceLevel?.joistAxis == "x"
          });
          final problem = framing?.floorFramingProblem(panel);
          if (problem != null) return Err(problem);
          slabs.push(panel);
        }
      }
    }
    if (sourceLevel != null) {
      for (hole in sourceLevel.floorVoid) {
        final cut = try HorizontalLayout.opening(hole);
        final target = slabs.find(p -> p.part.x <= cut.x && p.part.y <= cut.y
          && p.part.east() >= cut.east() && p.part.north() >= cut.north());
        if (target == null) return Err('Floor opening #${cut.id} must fit in one framed bay');
        final bays = target.part.subtract(cut, target.turned);
        if (bays.length == 0) return Err('Floor opening #${cut.id} removes its entire frame');
        final at = slabs.indexOf(target);
        slabs.splice(at, 1);
        for (bi in 0...bays.length) {
          final key = bi == 0 ? target.id : target.id + "-" + cut.id + "-" + bi;
          final bay = target.bay(key, bays[bi], target.frameCuts.concat([cut]));
          final problem = framing?.floorFramingProblem(bay);
          if (problem != null) return Err(problem);
          slabs.insert(at + bi, bay);
        }
      }
    }
    if (sourceLevel != null) {
      for (support in sourceLevel.floorSupport) {
        final key = try Plan.identity(support.header);
        final station = try HorizontalLayout.station(support, sourceLevel.joistAxis == "x");
        final count = slabs.length;
        for (target in slabs.copy()) {
          final parts = HorizontalLayout.split(target.part, target.turned, station);
          if (parts.length == 1) continue;
          final at = slabs.indexOf(target);
          slabs[at] = target.bay(target.id, parts[0], target.frameCuts);
          slabs.insert(at + 1, target.bay(target.id + "-" + key, parts[1], target.frameCuts));
          if (framing != null) {
            for (si in at...(at + 2)) {
              final problem = framing.floorFramingProblem(slabs[si]);
              if (problem != null) return Err(problem);
            }
          }
        }
        if (count == slabs.length) return Err('Support #$key must cross a floor bay');
      }
    }
    return Ok();
  }
}
