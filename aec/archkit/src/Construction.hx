package archkit;

import archkit.BuildingInput.DoorInput;
import archkit.BuildingInput.WindowInput;
import archkit.FramingExtension.FramingDefaults;
import bimkit.core.Assembly;
import bimkit.core.Boundary;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Slab;
import bimkit.core.Storey;
import bimkit.core.Wall;

private typedef MaterialLinks = Map<String, {definition:materialkit.MaterialDef, ref:materialkit.MaterialRef}>;

private typedef FasteningSpec = {
  final rivet:String;
  final pitch:std.schema.Quantity;
  final end:std.schema.Quantity;
  final edge:std.schema.Quantity;
  final flange:String;
  final side:String;
}

private typedef SpaceOpeningSpec = {
  final id:String;
  final face:String;
  final width:Int;
  final along:Null<std.schema.Quantity>;
  final fromEnd:Null<std.schema.Quantity>;
}

private typedef BuildContext = {
  final input:BuildingInput;
  final document:std.document.Document;
  final assemblies:Map<String, Assembly>;
  final links:MaterialLinks;
  final reuse:Null<SpaceProjection>;
  final solver:Null<OpeningConstraints>;
  final systems:Map<String, SteelSystem>;
  final framing:Null<FramingExtension>;
}

private typedef LevelWallContext = {
  final level:Layout;
  final labels:Map<String, String>;
  final simple:Bool;
  final hostedDoors:Map<Int, Array<{door:DoorInput, along:Int, inside:Int}>>;
  final hostedWindows:Map<Int, Array<{window:WindowInput, along:Int, inside:Int}>>;
  final used:Array<String>;
}

private typedef BuildingParts = {
  final storeys:Array<Storey>;
  final columns:Array<bimkit.core.Column>;
  final beams:Array<bimkit.core.Beam.BeamSpec>;
  final roofs:Array<bimkit.core.Roof.RoofSpec>;
  final stairs:Array<bimkit.core.Stair.StairSpec>;
  final strip:Null<bimkit.core.StripFoundation.StripSpec>;
  final mat:Null<bimkit.core.RaftFoundation.RaftSpec>;
}

internal typedef BuildOptions = {
  ?deferRooms:String,
  ?reuse:SpaceProjection,
  ?solver:OpeningConstraints,
  ?framing:FramingExtension
}

/** Architectural rules for turning a spatial layout into a physical building. */
internal class Construction {
  static function face(edge:Boundary):String return switch edge.face {
    case East: "east";
    case West: "west";
    case North: "north";
    case South: "south";
  }

  static function exteriorSide(value:String, defaultPositive:Bool):Bool
    return value == "" ? defaultPositive : value == "positive";

  static function fastening(id:String, spec:FasteningSpec,
      ?framing:FramingExtension):Result<Null<bimkit.core.WallFastening>, String> {
    final rule = bimkit.core.WallFastening(spec.rivet, try Plan.mm(spec.pitch, id), try Plan.mm(spec.end, id),
      try Plan.mm(spec.edge, id), spec.flange, spec.side);
    final problem = framing?.wallFasteningProblem(rule) ?? "";
    if (problem != "") return Err('Wall #$id: $problem');
    return Ok(rule.same(bimkit.core.WallFastening.defaults) ? null : rule);
  }

  static function bracing(id:String, pattern:String, width:std.schema.Quantity, gauge:std.schema.Quantity,
      bridge:std.schema.Quantity, block:std.schema.Quantity,
      spacing:std.schema.Quantity):Result<Null<bimkit.core.WallBracing>, String> {
    final spec = bimkit.core.WallBracing(pattern, try Plan.mm(width, id), gauge.amount, try Plan.mm(bridge, id),
      try Plan.mm(block, id), try Plan.mm(spacing, id));
    return checkBracing(id, spec);
  }

  static function checkBracing(id:String, spec:bimkit.core.WallBracing):Result<Null<bimkit.core.WallBracing>, String> {
    final pattern = spec.pattern;
    if (spec.blockHeight < 0 || (spec.blockSpacing != 0 && spec.blockSpacing < 100))
      return Err('Wall #$id needs nonnegative blocking height and either zero or at least 100 mm spacing');
    if ((switch pattern {
      case "none" | "rising" | "falling" | "cross": false;
      default: true;
    })) {
      return Err('Invalid brace pattern on #$id');
    }
    if (spec.width < 20 || spec.width > 40 || !Math.isFinite(spec.gauge) || spec.gauge < 0.8 || spec.gauge > 2)
      return Err('Wall #$id needs a 20–40 mm strap with 0.8–2 mm gauge');
    if (spec.bridge < 0 || (pattern == "cross" && spec.bridge > 0))
      return Err('Wall #$id needs a nonnegative bridge height and a free face for bridging');
    return Ok(spec.same(bimkit.core.WallBracing.defaults) ? null : spec);
  }

  static function validateSteel(wall:Wall, linked:Bool, ?framing:FramingExtension):Result<Void, String> {
    for (o in wall.openings) {
      if (o.installationGap != 0) {
        final gap = o.installationGap;
        if (wall.assembly.wallContribution != FramingDefaults.STEEL_CONTRIBUTION || o.lintelHeight > 0 || gap < 0
          || gap > o.along || gap > wall.length - o.along - o.width) {
          return Err('Invalid steel installation gap on #${o.id}');
        }
      }
    }
    if (wall.openings.exists(o -> o.steelReinforced)
      && wall.assembly.wallContribution != FramingDefaults.STEEL_CONTRIBUTION) {
      return Err('Wall #${wall.id} needs steel framing for reinforced openings');
    }
    if ((wall.fastening != null || wall.bracing != null)
      && wall.assembly.wallContribution != FramingDefaults.STEEL_CONTRIBUTION) {
      return Err('Wall #${wall.id} needs steel framing for fastening settings');
    }
    if (wall.studSpacing != 400 && wall.assembly.wallContribution != FramingDefaults.STEEL_CONTRIBUTION)
      return Err('Stud spacing requires steel framing on #${wall.id}');
    if (framing == null) return Ok();
    if (wall.fastening != null) {
      final problem = framing.wallFasteningProblem(wall.fastening);
      if (problem != "") return Err('Wall #${wall.id}: $problem');
    }
    if (linked || wall.assembly.coreThickness > 0 || wall.steelTrack != "" || wall.studSpacing != 400)
      try framing.validateWallSteel(wall, linked);
    return Ok();
  }

  static function studOverrides(moves:Array<archkit.BuildingInput.MoveStudInput>,
      suppressions:Array<archkit.BuildingInput.SuppressStudInput>):Result<Array<bimkit.core.WallStudOverride>, String> {
    final changes:Array<bimkit.core.WallStudOverride> = [];
    for (block in moves) {
      final id = try Plan.identity(block.header);
      changes.push(bimkit.core.WallStudOverride(id, block.member, block.bayEnd, try Plan.mm(block.along, id),
        try studWitness(block.spacing, id)));
    }
    for (block in suppressions) {
      final id = try Plan.identity(block.header);
      changes.push(bimkit.core.WallStudOverride(id, block.member, block.bayEnd, null,
        try studWitness(block.spacing, id)));
    }
    return Ok(changes);
  }

  static function studWitness(spacing:Null<std.schema.Quantity>, id:String):Result<Null<Int>, String>
    return Ok(spacing == null ? null : try Plan.mm(spacing, id, true));

  static function backingStuds(blocks:Array<archkit.BuildingInput.BackingStudInput>):Result<Array<bimkit.core.WallBackingStud>, String> {
    final studs:Array<bimkit.core.WallBackingStud> = [];
    for (block in blocks) {
      final id = try Plan.identity(block.header);
      studs.push(bimkit.core.WallBackingStud(id, block.header.labels[0], try Plan.mm(block.along, id),
        block.facing == "start"));
    }
    return Ok(studs);
  }

  static function panelBreak(blocks:Array<archkit.BuildingInput.PanelBreakInput>,
      wallId:String):Result<Null<bimkit.core.WallPanelBreak>, String> {
    if (blocks.length == 0) return Ok(null);
    if (blocks.length > 1) return Err('Wall #$wallId supports one panel break');
    final block = blocks[0];
    final id = try Plan.identity(block.header);
    return Ok(bimkit.core.WallPanelBreak(id, try Plan.mm(block.along, id, true)));
  }

  static function steelMachining(blocks:Array<archkit.BuildingInput.SteelMachiningInput>,
      wallId:String):Result<Null<bimkit.core.WallMachining>, String> {
    if (blocks.length == 0) return Ok(null);
    if (blocks.length > 1) return Err('Wall #$wallId supports one steel machining block');
    final block = blocks[0];
    final id = try Plan.identity(block.header);
    final studs:Array<bimkit.core.WallMachining.StudServiceRun> = [];
    final tracks:Array<bimkit.core.WallMachining.TrackServiceRun> = [];
    final chamfers:Array<bimkit.core.WallMachining.MemberEndChamfer> = [];
    for (run in block.studServiceRun) {
      final key = try Plan.identity(run.header);
      final a = try Plan.mm(run.from, key);
      final b = try Plan.mm(run.to, key);
      studs.push(bimkit.core.WallMachining.StudServiceRun(key, a.min(b), a.max(b),
        try Plan.mm(run.elevation, key)));
    }
    for (run in block.trackServiceRun) {
      final key = try Plan.identity(run.header);
      final a = try Plan.mm(run.from, key);
      final b = try Plan.mm(run.to, key);
      tracks.push(bimkit.core.WallMachining.TrackServiceRun(key, try Plan.mm(run.along, key),
        a.min(b), a.max(b)));
    }
    for (chamfer in block.endChamfer) {
      final key = try Plan.identity(chamfer.header);
      if (chamfer.member.trim() == "") return Err('Chamfer #$key needs a member ID');
      if (chamfer.end != "start" && chamfer.end != "end" && chamfer.end != "both")
        return Err('Chamfer #$key end must be start, end or both');
      chamfers.push(bimkit.core.WallMachining.MemberEndChamfer(key, chamfer.member,
        chamfer.end != "end", chamfer.end != "start"));
    }
    return Ok(bimkit.core.WallMachining(id, studs, tracks, chamfers));
  }

  static function serviceBoxes(building:Building, input:BuildingInput,
      wallIds:Map<String, String>):Result<Void, String> {
    function add(b:archkit.BuildingInput.ServiceBoxInput, parentWall:Null<String>,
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
      building.serviceBoxes.push(bimkit.core.ServiceBox(id, b.header.labels[0], at.level.id, at.x, at.y,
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

  static function serviceFrames(building:Building, input:BuildingInput,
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
      building.serviceFrames.push(bimkit.core.ServiceFrame(id, f.header.labels[0], level.id, at.x, at.y,
        at.width, at.depth, height, level.elevation, at.face, f.profile, try Plan.mm(f.spacing, id, true), rails));
    }
    return framing?.validateServiceFrames(building) ?? Ok();
  }

  static function openingAlong(id:String, length:Int, width:Int, along:Null<std.schema.Quantity>,
      fromEnd:Null<std.schema.Quantity>):Result<Int, String> {
    if (along != null && fromEnd != null) return Err('Opening #$id cannot specify both along and fromEnd');
    if (fromEnd != null) return Ok(length - width - (try Plan.mm(fromEnd, id)));
    if (along != null) return Plan.mm(along, id);
    return Err('Opening #$id requires along or fromEnd');
  }

  static function doorOpening(d:DoorInput, length:Int, along:Int, links:MaterialLinks,
      solver:Null<OpeningConstraints>, inside:Int):Result<Opening, String> {
    final id = try Plan.identity(d.header);
    final trim = bimkit.core.DoorTrim(d.interiorCasing, d.exteriorCasing, try Plan.mm(d.casingWidth, id, true),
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

  static function windowOpening(w:WindowInput, length:Int, along:Int, links:MaterialLinks,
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

  static function openings(doors:Array<DoorInput>, windows:Array<WindowInput>, length:Int, links:MaterialLinks,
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

  public static function resolveAssemblies(input:BuildingInput, materials:MaterialLinks,
      ?reuse:SpaceProjection, ?framing:FramingExtension):Result<Map<String, Assembly>, String> {
    final assemblies:Map<String, Assembly>= [];
    for (a in input.assembly) {
      final key = try Plan.identity(a.header);
      final custom = a.steelAssembly == FramingDefaults.CUSTOM_STEEL_ASSEMBLY;
      if (custom && a.wallContribution != "" && a.wallContribution != FramingDefaults.STEEL_CONTRIBUTION)
        return Err('Custom steel assembly #$key has a conflicting contribution');
      if (a.steelAssembly != "" && !custom) {
        if (a.layer.length != 0
          || (a.wallContribution != "" && a.wallContribution != FramingDefaults.STEEL_CONTRIBUTION)) {
          return Err('Catalog steel assembly #$key supplies its own layers and framing contribution');
        }
        final core = try Plan.mm(a.steelCore, key, true);
        if (framing == null)
          return Err('Steel assembly preset "${a.steelAssembly}" requires a structural framing extension');
        assemblies.set(key, try framing.resolveSteelAssembly(key, a.header.labels[0], a.steelAssembly, core));
        continue;
      }
      final layers:Array<Layer>= [];
      var total = 0;
      for (l in a.layer) {
        final layerId = try Plan.identity(l.header);
        if (!custom && l.face != "") return Err('Layer #$layerId needs a Custom steel assembly to specify a face');
        final t:Float = custom ? l.thickness.amount : try Plan.mm(l.thickness, layerId, true);
        if (!custom) {
          if (total > 2147483647 - t) return Err('Assembly #$key exceeds thickness range');
          total += (t).toInt();
        }
        final link = materials.get(l.material);
        final workshop = l.fitted == "workshop";
        if (workshop && l.face == "") return Err('Workshop layer #$layerId needs a face of a Custom steel assembly');
        final setback:Float = try Plan.mm(l.jointSetback, layerId);
        final base:Float = try Plan.mm(l.workshopBase, layerId);
        final top:Float = try Plan.mm(l.workshopTop, layerId);
        if ((setback != 0 || base != 0 || top != 0) && (!workshop || l.face == "opening"))
          return Err('Open strips on layer #$layerId need a workshop layer that is not an opening return');
        if (top != 0 && top <= base) return Err('Layer #$layerId has no height left for the workshop');
        final definition = link?.definition;
        layers.push(Layer(layerId, definition?.name ?? l.header.labels[0], t, l.face, definition,
          link?.ref?.origin ?? Project, workshop, setback, base, top));
      }
      if (custom) {
        final core = try Plan.mm(a.steelCore, key, true);
        assemblies.set(key, framing != null ? try framing.customSteelAssembly(key, a.header.labels[0], core, layers)
          : try Assembly.framed(key, a.header.labels[0], FramingDefaults.STEEL_CONTRIBUTION,
          Layer(key + "/core", "Steel framing", core), layers));
        continue;
      }
      if (total == 0) return Err('Assembly #$key needs layers');
      assemblies.set(key, Assembly(key, a.header.labels[0], total, layers, a.wallContribution));
    }
    // Shared assembly IDs must retain one instance across reused and rebuilt storeys.
    if (reuse != null) {
      for (a in reuse.assemblies) assemblies.set(a.id, a);
    }
    return Ok(assemblies);
  }

  static function resolveSteelSystems(input:BuildingInput, document:std.document.Document,
      assemblies:Map<String, Assembly>, ?framing:FramingExtension):Result<Map<String, SteelSystem>, String> {
    final systems = Map<String, SteelSystem>();
    for (a in input.assembly) {
      final assemblyId = try Plan.identity(a.header);
      final source = document.byId(assemblyId);
      if (a.steelPreset == "") {
        if (source != null && SteelSystem.fields.exists(name -> source.field(name) != null))
          return Err('Set steelPreset for framing system #$assemblyId');
        continue;
      }
      final assembly = assemblies.get(assemblyId);
      if (assembly == null) return Err('Missing framing assembly #$assemblyId');
      final system = SteelSystem(a.steelPreset, a.steelTrack, try Plan.mm(a.studSpacing, assemblyId, true),
        try fastening(assemblyId, {
          rivet: a.steelRivet,
          pitch: a.steelPitch,
          end: a.steelEndDistance,
          edge: a.steelEdgeDistance,
          flange: a.steelFlangeSide,
          side: a.steelRowSide
        }, framing),
        try bracing(assemblyId, a.steelBrace, a.steelBraceWidth, a.steelBraceGauge, a.steelBridgeHeight,
        a.steelBlockHeight, a.steelBlockSpacing));
      try system.validate(assembly, framing);
      systems.set(assemblyId, system);
    }
    return Ok(systems);
  }

  static function inheritWall(wall:Wall, blockId:String, systems:Map<String, SteelSystem>,
      document:std.document.Document):Result<Wall, String> {
    final system = systems.get(wall.assembly.id);
    if (system == null) return Ok(wall);
    final resolved = system.inherit(wall, document.byId(blockId));
    if (resolved.bracing != null) _ = try checkBracing(wall.id, resolved.bracing);
    return Ok(resolved);
  }

  static function assignSpaceOpening(level:Layout, spaceId:String, primary:bimkit.core.FootprintPart,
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

  static function collectHostedOpenings(level:Layout, input:BuildingInput):Result<{
    doors:Map<Int, Array<{door:DoorInput, along:Int, inside:Int}>>,
    windows:Map<Int, Array<{window:WindowInput, along:Int, inside:Int}>>
  }, String> {
    final hostedDoors = Map<Int, Array<{door:DoorInput, along:Int, inside:Int}>>();
    final hostedWindows = Map<Int, Array<{window:WindowInput, along:Int, inside:Int}>>();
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
    final side = face(edge);
    final other = edge.neighbor ?? "";
    var key = (other == "" ? input.exterior : input.partition) ?? "";
    final span = simple && edge.neighbor != null ? "shared" : WallIdentity.span(edge, level.spaces);
    var wallId = WallIdentity.generated(edge.owner, side, other, span);
    var label = labels.get(edge.owner) + " " + side;
    var cuts:Array<Opening> = [];
    var machining:Null<bimkit.core.WallMachining> = null;
    var steelPreset = "";
    var studSpacing = 400;
    var steelTrack = "";
    var steelRoofHead = false;
    var bearing = "auto";
    var steelBase = "none";
    var straps:Null<bimkit.core.WallBracing> = null;
    var rules:Null<bimkit.core.WallFastening> = null;
    var seam:Null<bimkit.core.WallPanelBreak> = null;
    var backing:Array<bimkit.core.WallBackingStud> = [];
    var overrides:Array<bimkit.core.WallStudOverride> = [];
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
      straps = try bracing(wallId, w.steelBrace, w.steelBraceWidth, w.steelBraceGauge, w.steelBridgeHeight,
        w.steelBlockHeight, w.steelBlockSpacing);
      rules = try fastening(wallId, {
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
        cuts = try openings(w.door, w.window, edge.lengthMm(), links, solver,
          side == "north" || side == "west" ? -1 : 1);
        machining = try steelMachining(w.steelMachining, wallId);
        steelPreset = w.steelPreset;
        studSpacing = try Plan.mm(w.studSpacing, wallId, true);
        steelTrack = w.steelTrack;
        steelRoofHead = w.steelRoofHead;
        steelBase = w.steelBase;
        seam = try panelBreak(w.panelBreak, wallId);
        backing = try backingStuds(w.backingStud);
        overrides = try studOverrides(w.moveStud, w.suppressStud);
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
        for (item in extraDoors)
          cuts.push(try doorOpening(item.door, edge.lengthMm(), item.along, links, solver, item.inside));
      }
      if (extraWindows != null) {
        for (item in extraWindows)
          cuts.push(try windowOpening(item.window, edge.lengthMm(), item.along, links, solver, item.inside));
      }
    }
    final assembly = assemblies.get(key);
    if (assembly == null) return Err('Unknown assembly #$key');
    return Ok(try inheritWall(Wall(wallId, label, edge.owner, side, other, assembly, edge.x1, edge.y1,
      edge.x1 == edge.x2, edge.lengthMm(), cuts, 0, 0, machining:, steelPreset:, exteriorPositive:,
      panelBreak: seam, backingStuds: backing, studOverrides: overrides, steelRoofHead:,
      steelBase:, fastening: rules, bracing: straps, bearing:, steelTrack:, studSpacing:), definition, systems,
      document));
  }

  static function buildPartitionWall(p:archkit.BuildingInput.PartitionInput, assemblies:Map<String, Assembly>,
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
      final runId = try Plan.identity(baseRun.header);
      if (baseRun.count < 1) return Err('Base run #$runId needs at least one cabinet');
      if (baseRun.side != "positive" && baseRun.side != "negative")
        return Err('Base run #$runId side must be positive or negative');
      bimkit.core.CabinetRun(runId, baseRun.header.labels[0], try Plan.mm(baseRun.along, runId),
        baseRun.count, baseRun.side == "positive");
    };
    return inheritWall(Wall(key, p.header.labels[0], "", "", "", assembly, x.min(ex), y.min(ey), x == ex,
      length.toInt(), try openings(p.door, p.window, length.toInt(), links, solver), 0, 0, cabinetRun,
      try steelMachining(p.steelMachining, key), p.steelPreset, exteriorSide(p.steelExterior, true),
      try panelBreak(p.panelBreak, key), try backingStuds(p.backingStud),
      try studOverrides(p.moveStud, p.suppressStud), p.steelRoofHead, p.steelBase,
      try fastening(key, {
        rivet: p.steelRivet,
        pitch: p.steelPitch,
        end: p.steelEndDistance,
        edge: p.steelEdgeDistance,
        flange: p.steelFlangeSide,
        side: p.steelRowSide
      }, framing),
      try bracing(key, p.steelBrace, p.steelBraceWidth, p.steelBraceGauge, p.steelBridgeHeight, p.steelBlockHeight,
      p.steelBlockSpacing), p.bearing, p.steelTrack, try Plan.mm(p.studSpacing, key, true)), key, systems, document);
  }

  static function resolveLevelWalls(level:Layout, ctx:BuildContext, used:Array<String>):Result<Array<Wall>, String> {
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
    final hosted = try collectHostedOpenings(level, input);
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

  static function buildPolygonRooms(level:Layout, sourceLevel:Null<archkit.BuildingInput.LevelInput>, clear:Int,
      links:MaterialLinks, solver:Null<OpeningConstraints>):Result<Array<bimkit.core.PolygonRoom>, String> {
    final polygons:Array<bimkit.core.PolygonRoom> = [];
    if (sourceLevel == null || sourceLevel.polygonRoom.length == 0) return Ok(polygons);
    if (level.floorProfile != "") return Err("Polygon rooms do not support framed floors");
    for (poly in sourceLevel.polygonRoom) {
      final corners:Array<bimkit.core.PolygonRoom.Corner> = [];
      for (c in poly.corner) {
        final key = try Plan.identity(c.header);
        corners.push(bimkit.core.PolygonRoom.Corner(key, c.header.labels[0], try Plan.mm(c.x, key),
          try Plan.mm(c.y, key), c.bearing, c.bearingSpans));
      }
      final room = try bimkit.core.PolygonRoom.create(try Plan.identity(poly.header), poly.header.labels[0],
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
        for (cut in try openings(c.door, c.window, Math.floor(part.length()), links, solver,
          bimkit.core.PolygonRoom.area(corners) > 0 ? 1 : -1)) {
          part.openings.push(cut);
        }
      }
      polygons.push(room);
    }
    try bimkit.core.PolygonNetwork.resolve(polygons);
    return Ok(polygons);
  }

  static function populateFloorSlabs(storey:Storey, level:Layout,
      sourceLevel:Null<archkit.BuildingInput.LevelInput>, slabs:Array<Slab>,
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

  static function buildStorey(levels:Array<Layout>, i:Int, ctx:BuildContext, deferRooms:Null<String>,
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
    for (wall in walls) try validateSteel(wall, systems.exists(wall.assembly.id), framing);
    final slabs:Array<Slab> = [];
    final sourceLevel = input.level.find(l -> l.header.id == level.id);
    final polygons = try buildPolygonRooms(level, sourceLevel, clear, links, solver);
    final storey = Storey(level.id, level.label, level.elevation, level.height, clear, level.spaces,
      level.boundaries, slabs,
      try PolygonClearance.butt(try Junctions.resolve(walls, simple && level.partitions.length == 0), polygons),
      polygons, []);
    if (sourceLevel != null) {
      for (fix in sourceLevel.frameFixing) {
        storey.frameFixings.push(bimkit.core.Storey.FrameFixing(try Plan.identity(fix.header), fix.frame, fix.rim,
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

  static function buildColumns(input:BuildingInput, storeys:Array<Storey>,
      ground:Layout):Result<Array<bimkit.core.Column>, String> {
    final automaticPads = input.level.exists(l -> l.header.id == ground.id && l.padFootings);
    if (input.level.exists(l -> l.header.id != ground.id && l.padFootings))
      return Err("Enable pad footings only on the lowest level");
    final columns:Array<bimkit.core.Column> = [];
    for (c in input.column) {
      final key = try Plan.identity(c.header);
      final base = storeys.find(l -> l.id == c.base);
      final top = storeys.find(l -> l.id == c.top);
      if (base == null
        || top == null) {
        return Err('Missing level for column #$key. Reassign or remove the column first');
      }
      final enabled = c.pad == "yes" || (c.pad == "auto" && automaticPads && c.base == ground.id);
      if (enabled && ground.floorFoundation != 0) return Err("Pad footings overlap the steel floor concrete base");
      final pad = enabled ? bimkit.core.PadFooting.PadSpec(try Plan.mm(c.padWidth, key),
        try Plan.mm(c.padDepth, key), try Plan.mm(c.padThickness, key, true),
        try Plan.mm(c.pedestalHeight, key), ground.slab) : null;
      columns.push(bimkit.core.Column(key, c.header.labels[0], base, top, {
        x: try Plan.mm(c.x, key),
        y: try Plan.mm(c.y, key),
        width: try Plan.mm(c.width, key, true),
        depth: try Plan.mm(c.depth, key, true)
      }, pad));
    }
    return Ok(columns);
  }

  static function buildBeams(input:BuildingInput):Result<Array<bimkit.core.Beam.BeamSpec>, String> {
    final beams:Array<bimkit.core.Beam.BeamSpec> = [];
    for (b in input.beam) {
      final key = try Plan.identity(b.header);
      beams.push(bimkit.core.Beam.BeamSpec(key, b.header.labels[0], b.level, b.start, b.end,
        try Plan.mm(b.width, key, true), try Plan.mm(b.depth, key, true)));
    }
    return Ok(beams);
  }

  static function roofLayer(links:MaterialLinks, layerId:String, label:String, t:Int, value:String):Layer {
    final link = links.get(value);
    return link == null ? Layer(layerId, label, t) : Layer(layerId, link.definition.name, t,
      definition: link.definition, origin: link.ref.origin);
  }

  static function buildRoofTrim(r:archkit.BuildingInput.RoofInput, key:String, assemblies:Map<String, Assembly>,
      links:MaterialLinks):Result<Null<bimkit.core.RoofTrim.TrimSpec>, String> {
    final drop = try Plan.mm(r.fasciaDrop, key + ".fasciaDrop");
    final ft = try Plan.mm(r.fasciaThickness, key + ".fasciaThickness", true);
    final st = try Plan.mm(r.soffitThickness, key + ".soffitThickness", true);
    if (drop < 0) return Err("Fascia drop cannot be negative");
    if (!r.parapet && !r.fascia && r.soffit == "none" && r.gutter == "none" && r.rimAssembly == null)
      return Ok(null);
    final rim = assemblies.get(r.rimAssembly ?? "");
    if (rim != null && rim.wallContribution != "")
      return Err('Choose a layered assembly for the rim of roof #$key');
    function board(label:String, t:Int, value:String):Layer
      return roofLayer(links, key + "-" + label.toLowerCase(), label, t, value);
    if (r.gutter == "scupper" && r.scupperEdge == "") return Err("Choose a scupper edge or auto");
    final drainage = r.gutter == "none" ? null : bimkit.core.RoofDrainage(board("Gutter", 2, r.gutterMaterial),
      board("Downpipe", 2, r.downpipeMaterial), r.gutter == "half-round",
      try Plan.mm(r.gutterWidth, key + ".gutterWidth", true),
      try Plan.mm(r.gutterDepth, key + ".gutterDepth", true),
      r.downpipe, try Plan.mm(r.downpipeSize, key + ".downpipeSize", true),
      try Plan.mm(r.downpipeInset, key + ".downpipeInset"),
      r.gutter == "scupper" ? r.scupperEdge : "", try Plan.mm(r.downpipeGap, key + ".downpipeGap"));
    final parapet = !r.parapet ? null : bimkit.core.Parapet(board("Parapet",
      try Plan.mm(r.parapetThickness, key + ".parapetThickness", true), r.parapetMaterial),
      try Plan.mm(r.parapetHeight, key + ".parapetHeight", true),
      r.parapetOpen.split(" ").filter(name -> name != ""));
    return Ok(bimkit.core.RoofTrim.TrimSpec(r.fascia ? board("Fascia", ft, r.fasciaMaterial) : null, drop,
      r.soffit == "none" ? null : board("Soffit", st, r.soffitMaterial), r.soffit == "horizontal", drainage,
      parapet, rim?.layers ?? [], try Plan.mm(r.rimInset, key + ".rimInset")));
  }

  static function buildRoofSpec(r:archkit.BuildingInput.RoofInput, assemblies:Map<String, Assembly>,
      links:MaterialLinks, wallIds:Map<String, String>,
      ?framing:FramingExtension):Result<bimkit.core.Roof.RoofSpec, String> {
    final key = try Plan.identity(r.header);
    final gables:Array<bimkit.core.RoofEnd.GableSpec> = [];
    for (g in r.gable) gables.push(bimkit.core.RoofEnd.GableSpec(try Plan.identity(g.header), g.owner, g.face));
    final slopes:Array<bimkit.core.RoofEnd.SlopeSpec> = [];
    for (s in r.slope) {
      slopes.push(bimkit.core.RoofEnd.SlopeSpec(try Plan.identity(s.header), s.owner, s.face,
        s.pitch));
    }
    final eaves:Array<bimkit.core.RoofEnd.EaveSpec> = [];
    for (e in r.eave) {
      final eaveId = try Plan.identity(e.header);
      eaves.push(bimkit.core.RoofEnd.EaveSpec(eaveId, e.owner, e.face, try Plan.mm(e.overhang, eaveId)));
    }
    final cover = assemblies.get(r.cassetteCover ?? "");
    final assembly = assemblies.get(r.assembly ?? "");
    final thickness = assembly?.thickness?.toInt() ?? try Plan.mm(r.thickness, key, true);
    final trim = try buildRoofTrim(r, key, assemblies, links);
    function component(partId:String, name:String, value:String, t:Int):Layer
      return roofLayer(links, partId + "-" + name, name, t, value);
    final penetrations:Array<bimkit.core.RoofPenetration> = [];
    for (p in r.penetration) {
      final penId = try Plan.identity(p.header);
      penetrations.push(bimkit.core.RoofPenetration(penId, p.header.labels[0], p.kind, p.profile,
        try Plan.mm(p.x, penId), try Plan.mm(p.y, penId), try Plan.mm(p.width, penId, true),
        try Plan.mm(p.depth, penId, true), try Plan.mm(p.height, penId, true),
        component(penId, p.kind, p.bodyMaterial, try Plan.mm(p.thickness, penId, true)),
        component(penId, "Flashing", p.flashingMaterial, 2)));
    }
    final dormers:Array<bimkit.core.Dormer> = [];
    for (d in r.dormer) {
      final dormerId = try Plan.identity(d.header);
      dormers.push(bimkit.core.Dormer(dormerId, d.header.labels[0], try Plan.mm(d.x, dormerId),
        try Plan.mm(d.y, dormerId), try Plan.mm(d.width, dormerId, true), try Plan.mm(d.depth, dormerId, true),
        try Plan.mm(d.height, dormerId, true), d.form, d.pitch,
        component(dormerId, "Walls", d.wallMaterial, 120), component(dormerId, "Roof", d.roofMaterial, 120),
        component(dormerId, "Frame", d.frameMaterial, 60), component(dormerId, "Glass", d.glassMaterial, 24),
        d.junction, try Plan.mm(d.overhang, dormerId + ".overhang")));
    }
    final lights:Array<bimkit.core.Skylight> = [];
    for (s in r.skylight) {
      final lightId = try Plan.identity(s.header);
      lights.push(bimkit.core.Skylight(lightId, s.header.labels[0], try Plan.mm(s.x, lightId),
        try Plan.mm(s.y, lightId), try Plan.mm(s.width, lightId, true), try Plan.mm(s.depth, lightId, true),
        component(lightId, "Frame", s.frameMaterial, try Plan.mm(s.frameWidth, lightId, true)),
        component(lightId, "Glass", s.glassMaterial, 24)));
    }
    if (r.purlins.length > 1) return Err('Roof #$key needs one purlins block');
    var purlins:Null<bimkit.core.PurlinSpec> = null;
    for (p in r.purlins) {
      function wall(reference:String):String return wallIds.get(reference) ?? reference;
      final girders:Array<bimkit.core.PurlinSpec.RoofGirder> = [];
      for (g in p.girder) {
        final girderId = try Plan.identity(g.header);
        girders.push(bimkit.core.PurlinSpec.RoofGirder(girderId, g.header.labels[0], g.profile,
          wall(g.line), wall(g.start), wall(g.end), try Plan.mm(g.startOverhang, girderId),
          try Plan.mm(g.endOverhang, girderId)));
      }
      final purlinId = try Plan.identity(p.header);
      purlins = bimkit.core.PurlinSpec(purlinId, p.header.labels[0], p.profile, p.lines,
        p.walls.map(wall), girders,
        try Plan.mm(p.carrierSpacing, purlinId, true), try Plan.mm(p.carrierRise, purlinId));
    }
    return Ok(bimkit.core.Roof.RoofSpec(key, r.header.labels[0], r.level, r.form, r.ridge, r.pitch,
      thickness, try Plan.mm(r.overhang, key), gables, slopes, eaves, assembly, r.cassettePattern,
      try Plan.mm(r.cassetteSpacing, key + ".cassetteSpacing", true), trim, lights, dormers, penetrations,
      cover, try Plan.mm(r.ventGap, key + ".ventGap"),
      cover == null || purlins != null ? 0 : FramingDefaults.eaveBearingClearance(framing), purlins:));
  }

  static function buildStairs(input:BuildingInput):Result<Array<bimkit.core.Stair.StairSpec>, String> {
    final stairs:Array<bimkit.core.Stair.StairSpec> = [];
    for (s in input.stair) {
      final key = try Plan.identity(s.header);
      stairs.push(bimkit.core.Stair.StairSpec(key, s.header.labels[0], s.base, s.top, try Plan.mm(s.x, key),
        try Plan.mm(s.y, key), s.direction, try Plan.mm(s.run, key, true), try Plan.mm(s.width, key, true),
        s.risers, try Plan.mm(s.headroom, key, true), s.layout, s.winders,
        try Plan.mm(s.stringerWidth, key), try Plan.mm(s.treadThickness, key, true),
        try Plan.mm(s.railHeight, key), try Plan.mm(s.postSpacing, key, true), try Plan.mm(s.landingDepth, key),
        s.balanced,
        bimkit.core.Stair.RailingSpec(s.railSides, s.railMaterial, try Plan.mm(s.railThickness, key, true),
        s.infill,
        try Plan.mm(s.infillSpacing, key, true), try Plan.mm(s.infillThickness, key, true), s.autoGuard,
        try Plan.mm(s.guardHeight, key, true))));
    }
    return Ok(stairs);
  }

  static function buildFoundations(input:BuildingInput, ground:Layout):Result<{
    mat:Null<bimkit.core.RaftFoundation.RaftSpec>,
    strip:Null<bimkit.core.StripFoundation.StripSpec>
  }, String> {
    var mat:Null<bimkit.core.RaftFoundation.RaftSpec> = null;
    var strip:Null<bimkit.core.StripFoundation.StripSpec> = null;
    for (source in input.level) {
      final thickness = try Plan.mm(source.raftThickness, "raftThickness");
      if (thickness != 0) {
        if (source.header.id != ground.id) return Err("Enable a raft only on the lowest level");
        if (ground.floorFoundation != 0) return Err("A raft overlaps the steel floor concrete base");
        mat = bimkit.core.RaftFoundation.RaftSpec(ground.id, thickness,
          try Plan.mm(source.raftProjection, "raftProjection"), try Plan.mm(source.raftEdgeWidth, "raftEdgeWidth"),
          try Plan.mm(source.raftEdgeDrop, "raftEdgeDrop"), ground.slab,
          try Plan.mm(source.raftExposure, "raftExposure"));
      }
      final width = try Plan.mm(source.stripWidth, "stripWidth");
      final depth = try Plan.mm(source.stripDepth, "stripDepth", true);
      if (width == 0) continue;
      if (source.header.id != ground.id) return Err("Enable strip foundations only on the lowest level");
      if (ground.floorFoundation != 0) return Err("Strip foundations overlap the steel floor concrete base");
      strip = bimkit.core.StripFoundation.StripSpec(ground.id, width, depth, ground.slab,
        source.stripStepAxis, try Plan.mm(source.stripStepRun, "stripStepRun", true),
        try Plan.mm(source.stripStepRise, "stripStepRise", true), try Plan.mm(source.stripEmbedment, "stripEmbedment"));
    }
    return Ok({mat: mat, strip: strip});
  }

  static function createBuildingWithSite(id:String, input:BuildingInput,
      parts:BuildingParts):Result<Building, String> {
    final survey = try Survey.resolve(input);
    final site = input.terrain.length > 0 ? input.terrain[0] : null;
    final platforms:Array<terrainkit.Grading.Platform> = [];
    if (site != null) {
      for (p in site.platform) {
        final shape = try Survey.footprint(p.platformRings);
        if (shape == null) return Err("Draw an outline for " + p.header.labels[0]);
        final spec = terrainkit.Grading(true, 0, 0, 0, 0, p.slopeX, p.slopeY, p.platformEdge, p.platformBatter,
          p.wallThickness.amount, 0, shape,
          p.wallBase ? terrainkit.Grading.WallBaseSpec(p.wallBaseThickness.amount, p.wallToe.amount,
          p.wallHeel.amount) : null);
        final platformId = try Plan.identity(p.header);
        if (site.gradeSite
          && site.boundedGrade) {
          platforms.push(terrainkit.Grading.Platform(platformId, p.gradeLevel.amount, spec));
        }
      }
    }
    return Building.create(id, input.header.labels[0], parts.storeys, {
      members: parts.columns,
      spans: parts.beams,
      covers: parts.roofs,
      flights: parts.stairs,
      strip: parts.strip,
      mat: parts.mat,
      terrain: survey,
      clearance: site != null && site.excavate ? site.clearance.amount : null,
      grade: site != null && site.gradeSite ? site.gradeLevel.amount : null,
      grading: site == null ? null : terrainkit.Grading(site.gradeSite && site.boundedGrade, site.platformX.amount,
        site.platformY.amount, site.platformWidth.amount, site.platformDepth.amount, site.slopeX, site.slopeY,
        site.platformEdge, site.platformBatter, site.wallThickness.amount, site.excavate ? site.pitBatter : 0,
        try Survey.footprint(site.platformRings),
        site.wallBase ? terrainkit.Grading.WallBaseSpec(site.wallBaseThickness.amount, site.wallToe.amount,
        site.wallHeel.amount) : null),
      platforms: platforms,
      earthworkStage: site?.earthworkStage ?? "excavation",
      drains: site != null && (site.showRunoff || site.cutChannels) ? terrainkit.Drainage.DrainSpec(site.drainOutlets,
        site.drainChannels,
        site.cutChannels ? terrainkit.ChannelCut.ChannelProfile(site.channelWidth.amount, site.channelDepth.amount,
        site.channelBatter) : null,
        site.showRunoff) : null
    });
  }

  public static function build(id:String, input:BuildingInput, document:std.document.Document, levels:Array<Layout>,
      assemblies:Map<String, Assembly>, links:MaterialLinks, ?options:BuildOptions):Result<Building, String> {
    final deferRooms = options?.deferRooms;
    final reuse = options?.reuse;
    final solver = options?.solver;
    final framing = options?.framing;
    final systems = try resolveSteelSystems(input, document, assemblies, framing);
    final ctx:BuildContext = {
      input: input,
      document: document,
      assemblies: assemblies,
      links: links,
      reuse: reuse,
      solver: solver,
      systems: systems,
      framing: framing
    };
    final used:Array<String> = [];
    final storeys:Array<Storey> = [];
    // Resolve every baseline before following links. A driver may be above
    // its follower, and the previous offset may no longer fit the new wall.
    final hosts = Map<String, Array<Wall>>();
    for (level in levels) {
      hosts.set(level.id, try resolveLevelWalls(level, ctx, used));
    }
    if (OpeningAlignment.active(input)) _ = try OpeningAlignment.resolve(input, hosts, solver);
    for (i in 0...levels.length) {
      storeys.push(try buildStorey(levels, i, ctx, deferRooms, hosts));
    }
    for (w in input.wall) {
      final key = try Plan.identity(w.header);
      if (!used.contains(key)) return Err('Wall #$key has no matching boundary');
    }
    final ground = levels[0];
    final columns = try buildColumns(input, storeys, ground);
    final beams = try buildBeams(input);
    // A block for part of an edge describes a wall that keeps its generated ID.
    final wallIds = [for (w in input.wall) if (w.span != "") w.header.id ?? "" => WallIdentity.generated(w.owner,
      w.face, w.neighbor ?? "", w.span)];
    final roofs:Array<bimkit.core.Roof.RoofSpec> = [];
    for (r in input.roof) roofs.push(try buildRoofSpec(r, assemblies, links, wallIds, framing));
    final stairs = try buildStairs(input);
    final foundations = try buildFoundations(input, ground);
    final building = try createBuildingWithSite(id, input, {
      storeys: storeys,
      columns: columns,
      beams: beams,
      roofs: roofs,
      stairs: stairs,
      strip: foundations.strip,
      mat: foundations.mat
    });
    _ = try FloorFinishes.resolve(building, input, assemblies);
    _ = try Skirting.resolve(building, input, assemblies);
    _ = try WallFinishes.resolve(building, input, assemblies);
    try serviceFrames(building, input, framing);
    try serviceBoxes(building, input, wallIds);
    _ = try RaftEdging.resolve(building, input, assemblies);
    if (framing != null) try framing.validateBuilding(building);
    return Ok(building);
  }
}
