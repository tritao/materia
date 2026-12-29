package materia.arch;

import materia.arch.FramingExtension.FramingDefaults;
import materia.bim.core.Assembly;
import materia.bim.core.Wall;

private typedef FasteningSpec = {
  final rivet:String;
  final pitch:std.schema.Quantity;
  final end:std.schema.Quantity;
  final edge:std.schema.Quantity;
  final flange:String;
  final side:String;
}

/** Steel framing settings authored on walls and assemblies: fastening, bracing, studs and machining. */
internal class ConstructionSteel {
  public static function resolveSteelSystems(input:BuildingInput, document:std.document.Document,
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

  public static function inheritWall(wall:Wall, blockId:String, systems:Map<String, SteelSystem>,
      document:std.document.Document):Result<Wall, String> {
    final system = systems.get(wall.assembly.id);
    if (system == null) return Ok(wall);
    final resolved = system.inherit(wall, document.byId(blockId));
    if (resolved.bracing != null) _ = try checkBracing(wall.id, resolved.bracing);
    return Ok(resolved);
  }

  public static function validateSteel(wall:Wall, linked:Bool, ?framing:FramingExtension):Result<Void, String> {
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

  public static function fastening(id:String, spec:FasteningSpec,
      ?framing:FramingExtension):Result<Null<materia.bim.core.WallFastening>, String> {
    final rule = materia.bim.core.WallFastening(spec.rivet, try Plan.mm(spec.pitch, id), try Plan.mm(spec.end, id),
      try Plan.mm(spec.edge, id), spec.flange, spec.side);
    final problem = framing?.wallFasteningProblem(rule) ?? "";
    if (problem != "") return Err('Wall #$id: $problem');
    return Ok(rule.same(materia.bim.core.WallFastening.defaults) ? null : rule);
  }

  public static function bracing(id:String, pattern:String, width:std.schema.Quantity, gauge:std.schema.Quantity,
      bridge:std.schema.Quantity, block:std.schema.Quantity,
      spacing:std.schema.Quantity):Result<Null<materia.bim.core.WallBracing>, String> {
    final spec = materia.bim.core.WallBracing(pattern, try Plan.mm(width, id), gauge.amount, try Plan.mm(bridge, id),
      try Plan.mm(block, id), try Plan.mm(spacing, id));
    return checkBracing(id, spec);
  }

  static function checkBracing(id:String,
      spec:materia.bim.core.WallBracing):Result<Null<materia.bim.core.WallBracing>, String> {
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
    return Ok(spec.same(materia.bim.core.WallBracing.defaults) ? null : spec);
  }

  public static function studOverrides(moves:Array<materia.arch.BuildingStructureInput.MoveStudInput>,
      suppressions:Array<materia.arch.BuildingStructureInput.SuppressStudInput>):Result<Array<materia.bim.core.WallStudOverride>, String> {
    final changes:Array<materia.bim.core.WallStudOverride> = [];
    for (block in moves) {
      final id = try Plan.identity(block.header);
      changes.push(materia.bim.core.WallStudOverride(id, block.member, block.bayEnd, try Plan.mm(block.along, id),
        try studWitness(block.spacing, id)));
    }
    for (block in suppressions) {
      final id = try Plan.identity(block.header);
      changes.push(materia.bim.core.WallStudOverride(id, block.member, block.bayEnd, null,
        try studWitness(block.spacing, id)));
    }
    return Ok(changes);
  }

  static function studWitness(spacing:Null<std.schema.Quantity>, id:String):Result<Null<Int>, String>
    return Ok(spacing == null ? null : try Plan.mm(spacing, id, true));

  public static function backingStuds(blocks:Array<materia.arch.BuildingStructureInput.BackingStudInput>):Result<Array<materia.bim.core.WallBackingStud>, String> {
    final studs:Array<materia.bim.core.WallBackingStud> = [];
    for (block in blocks) {
      final id = try Plan.identity(block.header);
      studs.push(materia.bim.core.WallBackingStud(id, block.header.labels[0], try Plan.mm(block.along, id),
        block.facing == "start"));
    }
    return Ok(studs);
  }

  public static function panelBreak(blocks:Array<materia.arch.BuildingStructureInput.PanelBreakInput>,
      wallId:String):Result<Null<materia.bim.core.WallPanelBreak>, String> {
    if (blocks.length == 0) return Ok(null);
    if (blocks.length > 1) return Err('Wall #$wallId supports one panel break');
    final block = blocks[0];
    final id = try Plan.identity(block.header);
    return Ok(materia.bim.core.WallPanelBreak(id, try Plan.mm(block.along, id, true)));
  }

  public static function steelMachining(blocks:Array<materia.arch.BuildingStructureInput.SteelMachiningInput>,
      wallId:String):Result<Null<materia.bim.core.WallMachining>, String> {
    if (blocks.length == 0) return Ok(null);
    if (blocks.length > 1) return Err('Wall #$wallId supports one steel machining block');
    final block = blocks[0];
    final id = try Plan.identity(block.header);
    final studs:Array<materia.bim.core.WallMachining.StudServiceRun> = [];
    final tracks:Array<materia.bim.core.WallMachining.TrackServiceRun> = [];
    final chamfers:Array<materia.bim.core.WallMachining.MemberEndChamfer> = [];
    for (run in block.studServiceRun) {
      final key = try Plan.identity(run.header);
      final a = try Plan.mm(run.from, key);
      final b = try Plan.mm(run.to, key);
      studs.push(materia.bim.core.WallMachining.StudServiceRun(key, a.min(b), a.max(b),
        try Plan.mm(run.elevation, key)));
    }
    for (run in block.trackServiceRun) {
      final key = try Plan.identity(run.header);
      final a = try Plan.mm(run.from, key);
      final b = try Plan.mm(run.to, key);
      tracks.push(materia.bim.core.WallMachining.TrackServiceRun(key, try Plan.mm(run.along, key),
        a.min(b), a.max(b)));
    }
    for (chamfer in block.endChamfer) {
      final key = try Plan.identity(chamfer.header);
      if (chamfer.member.trim() == "") return Err('Chamfer #$key needs a member ID');
      if (chamfer.end != "start" && chamfer.end != "end" && chamfer.end != "both")
        return Err('Chamfer #$key end must be start, end or both');
      chamfers.push(materia.bim.core.WallMachining.MemberEndChamfer(key, chamfer.member,
        chamfer.end != "end", chamfer.end != "start"));
    }
    return Ok(materia.bim.core.WallMachining(id, studs, tracks, chamfers));
  }
}
