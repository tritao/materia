package materia.arch;

import materia.arch.ConstructionContext.BuildContext;
import materia.arch.ConstructionContext.LevelWallContext;
import materia.arch.ConstructionContext.MaterialLinks;
import materia.bim.core.Assembly;
import materia.bim.core.Boundary;
import materia.bim.core.CabinetRun.CabinetSlot;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.Opening;
import materia.bim.core.Wall;

/** Boundary walls and independent partitions of one level. */
internal class ConstructionWalls {
  public static function resolveLevelWalls(level:Layout, ctx:BuildContext,
      used:Array<String>):Result<Array<Wall>, String> {
    final input = ctx.input;
    final reuse = ctx.reuse;
    final existing = reuse?.unchanged?.get(level.id);
    if (existing != null) {
      for (w in input.wall) {
        if (existing.spaces.exists(s -> s.id == w.owner)) used.push(try Plan.identity(w.header));
      }
      return Ok(existing.walls);
    }
    final walls:Array<Wall> = [];
    final labels = Map<String, String>();
    for (space in level.spaces) labels.set(space.id, space.label);
    final simple = !level.spaces.exists(s -> s.parts.length > 1);
    final hosted = try ConstructionOpenings.collectHostedOpenings(level, input);
    final levelCtx:LevelWallContext = {
      level: level,
      labels: labels,
      simple: simple,
      hostedDoors: hosted.doors,
      hostedWindows: hosted.windows,
      used: used
    };
    var retainedOwner = "";
    for (ei in 0...level.boundaries.length) {
      final edge = level.boundaries[ei];
      final kept = reuse?.walls?.get(edge.owner);
      if (kept != null) {
        // Topology emits each owner's boundaries contiguously, in source order.
        if (retainedOwner != edge.owner) {
          for (w in kept) walls.push(w);
          for (w in input.wall) {
            if (w.owner == edge.owner) used.push(try Plan.identity(w.header));
          }
          retainedOwner = edge.owner;
        }
        continue;
      }
      final wall = try buildBoundaryWall(edge, ei, ctx, levelCtx);
      if (wall != null) walls.push(wall);
    }
    // Normalize only the physical baseline. HXON retains the authored direction.
    for (p in level.partitions) {
      walls.push(try buildPartitionWall(p, ctx.assemblies, ctx.links, ctx.solver, ctx.systems, ctx.document,
        ctx.framing));
    }
    return Ok(walls);
  }

  static function buildBoundaryWall(edge:Boundary, ei:Int, ctx:BuildContext,
      levelCtx:LevelWallContext):Result<Null<Wall>, String> {
    final level = levelCtx.level;
    final input = ctx.input;
    final labels = levelCtx.labels;
    final simple = levelCtx.simple;
    final assemblies = ctx.assemblies;
    final links = ctx.links;
    final solver = ctx.solver;
    final systems = ctx.systems;
    final document = ctx.document;
    final hostedDoors = levelCtx.hostedDoors;
    final hostedWindows = levelCtx.hostedWindows;
    final used = levelCtx.used;
    final framing = ctx.framing;
    final side = ConstructionOpenings.face(edge);
    final other = edge.neighbor ?? "";
    var key = (other == "" ? input.exterior : input.partition) ?? "";
    final span = simple && edge.neighbor != null ? "shared" : WallIdentity.span(edge, level.spaces);
    var wallId = WallIdentity.generated(edge.owner, side, other, span);
    var label = labels.get(edge.owner) + " " + side;
    var cuts:Array<Opening> = [];
    var machining:Null<materia.bim.core.WallMachining> = null;
    var steelPreset = "";
    var studSpacing = 400;
    var steelTrack = "";
    var steelRoofHead = false;
    var bearing = "auto";
    var steelBase = "none";
    var straps:Null<materia.bim.core.WallBracing> = null;
    var rules:Null<materia.bim.core.WallFastening> = null;
    var seam:Null<materia.bim.core.WallPanelBreak> = null;
    var backing:Array<materia.bim.core.WallBackingStud> = [];
    var overrides:Array<materia.bim.core.WallStudOverride> = [];
    var exteriorPositive = side == "north" || side == "west";
    var definition = "";
    var matched = false;
    for (w in input.wall) {
      if (w.owner != edge.owner || w.face != side || (w.neighbor ?? "") != other) continue;
      if (w.span != "" && w.span != span) continue;
      final blockId = try Plan.identity(w.header);
      if (matched || used.contains(blockId)) return Err('Ambiguous or duplicate wall #$blockId');
      definition = blockId;
      matched = true;
      used.push(blockId);
      if (w.span == "") wallId = blockId;
      label = w.header.labels[0];
      straps = try ConstructionSteel.bracing(wallId, w.steelBrace, w.steelBraceWidth, w.steelBraceGauge,
        w.steelBridgeHeight,
        w.steelBlockHeight, w.steelBlockSpacing);
      rules = try ConstructionSteel.fastening(wallId, {
        rivet: w.steelRivet,
        pitch: w.steelPitch,
        end: w.steelEndDistance,
        edge: w.steelEdgeDistance,
        flange: w.steelFlangeSide,
        side: w.steelRowSide
      }, framing);
      bearing = w.bearing;
      if (w.open) {
        if (bearing == "yes") return Err("An open boundary cannot be load-bearing");
        if (w.assembly != null || w.window.length + w.door.length + w.deck.length > 0)
          return Err('Open boundary #$wallId cannot have an assembly or openings');
        if (w.steelMachining.length + w.panelBreak.length + w.backingStud.length + w.moveStud.length
          + w.suppressStud.length > 0 || w.steelPreset != "" || w.steelTrack != "" || w.steelExterior != ""
          || w.steelRoofHead || w.steelBase != "none" || rules != null || straps != null) {
          return Err('Open boundary #$wallId cannot have steel framing settings');
        }
        key = "";
      } else {
        key = w.assembly ?? key;
        if (key == "") return Err('Wall #$wallId needs an assembly');
        cuts = try ConstructionOpenings.openings(w.door, w.window, edge.lengthMm(), links, solver,
          side == "north" || side == "west" ? -1 : 1);
        machining = try ConstructionSteel.steelMachining(w.steelMachining, wallId);
        steelPreset = w.steelPreset;
        studSpacing = try Plan.mm(w.studSpacing, wallId, true);
        steelTrack = w.steelTrack;
        steelRoofHead = w.steelRoofHead;
        steelBase = w.steelBase;
        seam = try ConstructionSteel.panelBreak(w.panelBreak, wallId);
        backing = try ConstructionSteel.backingStuds(w.backingStud);
        overrides = try ConstructionSteel.studOverrides(w.moveStud, w.suppressStud);
        exteriorPositive = exteriorSide(w.steelExterior, exteriorPositive);
      }
    }
    final extraDoors = hostedDoors.get(ei);
    final extraWindows = hostedWindows.get(ei);
    if (key == "") {
      if (extraDoors != null || extraWindows != null)
        return Err('Open boundary #$wallId cannot have space-hosted openings');
      return Ok(null);
    }
    if (extraDoors != null || extraWindows != null) {
      final allDoors = extraDoors == null ? [] : [for (item in extraDoors) item.door];
      final allWindows = extraWindows == null ? [] : [for (item in extraWindows) item.window];
      if (solver != null) _ = try solver.prepare(edge.lengthMm(), allDoors, allWindows);
      if (extraDoors != null) {
        for (item in extraDoors) {
          cuts.push(try ConstructionOpenings.doorOpening(item.door, edge.lengthMm(), item.along, links, solver,
            item.inside));
        }
      }
      if (extraWindows != null) {
        for (item in extraWindows) {
          cuts.push(try ConstructionOpenings.windowOpening(item.window, edge.lengthMm(), item.along, links, solver,
            item.inside));
        }
      }
    }
    final assembly = assemblies.get(key);
    if (assembly == null) return Err('Unknown assembly #$key');
    return Ok(try ConstructionSteel.inheritWall(Wall(wallId, label, edge.owner, side, other, assembly, edge.x1, edge.y1,
      edge.x1 == edge.x2, edge.lengthMm(), cuts, 0, 0, machining:, steelPreset:, exteriorPositive:,
      panelBreak: seam, backingStuds: backing, studOverrides: overrides, steelRoofHead:,
      steelBase:, fastening: rules, bracing: straps, bearing:, steelTrack:, studSpacing:), definition, systems,
      document));
  }

  static function buildPartitionWall(p:materia.arch.BuildingRoomInput.PartitionInput, assemblies:Map<String, Assembly>,
      links:MaterialLinks, solver:Null<OpeningConstraints>, systems:Map<String, SteelSystem>,
      document:std.document.Document, ?framing:FramingExtension):Result<Wall, String> {
    final key = try Plan.identity(p.header);
    final assembly = assemblies.get(p.assembly);
    if (assembly == null) return Err('Wall #$key needs a known assembly');
    final x = try Plan.mm(p.startX, key);
    final y = try Plan.mm(p.startY, key);
    final ex = try Plan.mm(p.endX, key);
    final ey = try Plan.mm(p.endY, key);
    if (x == ex && y == ey) return Err('Wall #$key needs two different endpoints');
    if (x != ex && y != ey) return Err('Wall #$key must be horizontal or vertical');
    final length = (x == ex ? ey * 1.0 - y : ex * 1.0 - x).abs();
    if (length > 2147483647) return Err('Wall #$key exceeds the coordinate range');
    if (p.baseRun.length > 1) return Err('Wall #$key supports one base run');
    final cabinetRun = if (p.baseRun.length == 0) null else {
      final baseRun = p.baseRun[0];
      try parseCabinetRun({
        header: baseRun.header,
        along: baseRun.along,
        count: baseRun.count,
        side: baseRun.side,
        units: baseRun.unit,
        elevationMm: 0,
        isWall: false
      }, document);
    };
    final wallCabinetRuns:Array<materia.bim.core.CabinetRun> = [];
    for (wr in p.wallRun) {
      final runId = try Plan.identity(wr.header);
      final elevationMm = try Plan.mm(wr.elevation, runId);
      wallCabinetRuns.push(try parseCabinetRun({
        header: wr.header,
        along: wr.along,
        count: wr.count,
        side: wr.side,
        units: wr.unit,
        elevationMm: elevationMm,
        isWall: true
      }, document));
    }
    return ConstructionSteel.inheritWall(Wall(key, p.header.labels[0], "", "", "", assembly, x.min(ex), y.min(ey),
      x == ex,
      length.toInt(), try ConstructionOpenings.openings(p.door, p.window, length.toInt(), links, solver), 0, 0,
      cabinetRun,
      try ConstructionSteel.steelMachining(p.steelMachining, key), p.steelPreset, exteriorSide(p.steelExterior, true),
      try ConstructionSteel.panelBreak(p.panelBreak, key), try ConstructionSteel.backingStuds(p.backingStud),
      try ConstructionSteel.studOverrides(p.moveStud, p.suppressStud), p.steelRoofHead, p.steelBase,
      try ConstructionSteel.fastening(key, {
        rivet: p.steelRivet,
        pitch: p.steelPitch,
        end: p.steelEndDistance,
        edge: p.steelEdgeDistance,
        flange: p.steelFlangeSide,
        side: p.steelRowSide
      }, framing),
      try ConstructionSteel.bracing(key, p.steelBrace, p.steelBraceWidth, p.steelBraceGauge, p.steelBridgeHeight,
      p.steelBlockHeight,
      p.steelBlockSpacing), p.bearing, p.steelTrack, try Plan.mm(p.studSpacing, key, true), wallCabinetRuns), key,
      systems, document);
  }

  static function parseCabinetRun(spec:{
    header:std.schema.BlockHeader,
    along:std.schema.Quantity,
    count:Int,
    side:String,
    units:Array<materia.arch.BuildingRoomInput.CabinetUnitInput>,
    elevationMm:Int,
    isWall:Bool
  }, document:std.document.Document):Result<materia.bim.core.CabinetRun, String> {
    final runId = try Plan.identity(spec.header);
    final prefix = spec.isWall ? "Wall run" : "Base run";
    if (spec.side != "positive" && spec.side != "negative")
      return Err('$prefix #$runId side must be positive or negative');
    if (spec.isWall && spec.elevationMm <= 0) return Err('Wall run #$runId needs a positive elevation');
    if (spec.units.length == 0 && spec.count < 1) return Err('$prefix #$runId needs at least one cabinet');
    final slots:Array<CabinetSlot> = [];
    for (u in spec.units) {
      final unitId = try Plan.identity(u.header);
      final widthMm = try Plan.mm(u.width, unitId, true);
      if (widthMm < 200 || widthMm > 1200)
        return Err('Cabinet unit #$unitId width must be between 200mm and 1200mm');
      if (u.drawers < 0 || u.shelves < 0)
        return Err('Cabinet unit #$unitId drawers and shelves cannot be negative');
      final block = document.byId(unitId);
      final explicitKind = block != null && (block.field("kind") != null || block.inherited("kind") != null);
      final kind:CabinetSlotKind = if (spec.isWall && !explicitKind) {
        CabinetSlotKind.Wall;
      } else {
        final parsed = CabinetSlotKind.fromRaw(u.kind);
        if (parsed == null) return Err('Cabinet unit #$unitId has unknown kind "${u.kind}"');
        parsed;
      };
      if (spec.isWall && kind != CabinetSlotKind.Wall)
        return Err('Wall run #$runId unit #$unitId must have kind "wall"');
      if (!spec.isWall && kind == CabinetSlotKind.Wall)
        return Err('Base run #$runId unit #$unitId cannot have kind "wall"');
      slots.push(CabinetSlot(unitId, u.header.labels[0], kind, widthMm, u.drawers, u.shelves));
    }
    final resolvedCount = slots.length > 0 ? slots.length : spec.count;
    return Ok(materia.bim.core.CabinetRun(runId, spec.header.labels[0], try Plan.mm(spec.along, runId), resolvedCount,
      spec.side == "positive", slots, spec.elevationMm));
  }

  static function exteriorSide(value:String, defaultPositive:Bool):Bool
    return value == "" ? defaultPositive : value == "positive";
}
