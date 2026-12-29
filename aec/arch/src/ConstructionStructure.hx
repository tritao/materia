package materia.arch;

import materia.bim.core.Storey;

/** Columns, beams, stairs and foundations. */
internal class ConstructionStructure {
  public static function buildColumns(input:BuildingInput, storeys:Array<Storey>,
      ground:Layout):Result<Array<materia.bim.core.Column>, String> {
    final automaticPads = input.level.exists(l -> l.header.id == ground.id && l.padFootings);
    if (input.level.exists(l -> l.header.id != ground.id && l.padFootings))
      return Err("Enable pad footings only on the lowest level");
    final columns:Array<materia.bim.core.Column> = [];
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
      final pad = enabled ? materia.bim.core.PadFooting.PadSpec(try Plan.mm(c.padWidth, key),
        try Plan.mm(c.padDepth, key), try Plan.mm(c.padThickness, key, true),
        try Plan.mm(c.pedestalHeight, key), ground.slab) : null;
      columns.push(materia.bim.core.Column(key, c.header.labels[0], base, top, {
        x: try Plan.mm(c.x, key),
        y: try Plan.mm(c.y, key),
        width: try Plan.mm(c.width, key, true),
        depth: try Plan.mm(c.depth, key, true)
      }, pad));
    }
    return Ok(columns);
  }

  public static function buildBeams(input:BuildingInput):Result<Array<materia.bim.core.Beam.BeamSpec>, String> {
    final beams:Array<materia.bim.core.Beam.BeamSpec> = [];
    for (b in input.beam) {
      final key = try Plan.identity(b.header);
      beams.push(materia.bim.core.Beam.BeamSpec(key, b.header.labels[0], b.level, b.start, b.end,
        try Plan.mm(b.width, key, true), try Plan.mm(b.depth, key, true)));
    }
    return Ok(beams);
  }

  public static function buildStairs(input:BuildingInput):Result<Array<materia.bim.core.Stair.StairSpec>, String> {
    final stairs:Array<materia.bim.core.Stair.StairSpec> = [];
    for (s in input.stair) {
      final key = try Plan.identity(s.header);
      stairs.push(materia.bim.core.Stair.StairSpec(key, s.header.labels[0], s.base, s.top, try Plan.mm(s.x, key),
        try Plan.mm(s.y, key), s.direction, try Plan.mm(s.run, key, true), try Plan.mm(s.width, key, true),
        s.risers, try Plan.mm(s.headroom, key, true), s.layout, s.winders,
        try Plan.mm(s.stringerWidth, key), try Plan.mm(s.treadThickness, key, true),
        try Plan.mm(s.railHeight, key), try Plan.mm(s.postSpacing, key, true), try Plan.mm(s.landingDepth, key),
        s.balanced,
        materia.bim.core.Stair.RailingSpec(s.railSides, s.railMaterial, try Plan.mm(s.railThickness, key, true),
        s.infill,
        try Plan.mm(s.infillSpacing, key, true), try Plan.mm(s.infillThickness, key, true), s.autoGuard,
        try Plan.mm(s.guardHeight, key, true))));
    }
    return Ok(stairs);
  }

  public static function buildFoundations(input:BuildingInput, ground:Layout):Result<{
    mat:Null<materia.bim.core.RaftFoundation.RaftSpec>,
    strip:Null<materia.bim.core.StripFoundation.StripSpec>
  }, String> {
    var mat:Null<materia.bim.core.RaftFoundation.RaftSpec> = null;
    var strip:Null<materia.bim.core.StripFoundation.StripSpec> = null;
    for (source in input.level) {
      final thickness = try Plan.mm(source.raftThickness, "raftThickness");
      if (thickness != 0) {
        if (source.header.id != ground.id) return Err("Enable a raft only on the lowest level");
        if (ground.floorFoundation != 0) return Err("A raft overlaps the steel floor concrete base");
        mat = materia.bim.core.RaftFoundation.RaftSpec(ground.id, thickness,
          try Plan.mm(source.raftProjection, "raftProjection"), try Plan.mm(source.raftEdgeWidth, "raftEdgeWidth"),
          try Plan.mm(source.raftEdgeDrop, "raftEdgeDrop"), ground.slab,
          try Plan.mm(source.raftExposure, "raftExposure"));
      }
      final width = try Plan.mm(source.stripWidth, "stripWidth");
      final depth = try Plan.mm(source.stripDepth, "stripDepth", true);
      if (width == 0) continue;
      if (source.header.id != ground.id) return Err("Enable strip foundations only on the lowest level");
      if (ground.floorFoundation != 0) return Err("Strip foundations overlap the steel floor concrete base");
      strip = materia.bim.core.StripFoundation.StripSpec(ground.id, width, depth, ground.slab,
        source.stripStepAxis, try Plan.mm(source.stripStepRun, "stripStepRun", true),
        try Plan.mm(source.stripStepRise, "stripStepRise", true), try Plan.mm(source.stripEmbedment, "stripEmbedment"));
    }
    return Ok({mat: mat, strip: strip});
  }
}
