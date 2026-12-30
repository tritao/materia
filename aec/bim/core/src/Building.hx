package materia.bim.core;

/** Room-facing layers. Net coverage is measured once at the wall face, in mm². */
struct WallFinish {
  public final assembly:Assembly;
  public final parts:Array<PolygonRoom.PolygonPart>;
  public final area:Float;
}

/** Optional structural members, foundations, terrain, grading, and drainage inputs for `Building.create`. */
typedef BuildingOptions = {
  ?members:Array<Column>,
  ?spans:Array<Beam.BeamSpec>,
  ?covers:Array<Roof.RoofSpec>,
  ?flights:Array<Stair.StairSpec>,
  ?strip:StripFoundation.StripSpec,
  ?mat:RaftFoundation.RaftSpec,
  ?terrain:materia.terrain.Terrain,
  ?clearance:Float,
  ?grade:Float,
  ?grading:materia.terrain.Grading,
  ?platforms:Array<materia.terrain.Grading.Platform>,
  ?earthworkStage:String,
  ?drains:materia.terrain.Drainage.DrainSpec
}

private typedef BuildingStructure = {
  columns:Array<Column>,
  beams:Array<Beam>,
  roofs:Array<Roof>,
  stairs:Array<Stair>
}

private typedef BuildingSiteData = {
  foundation:Null<StripFoundation>,
  pads:Array<PadFooting>,
  raft:Null<RaftFoundation>,
  terrain:Null<materia.terrain.Terrain>,
  work:Null<materia.terrain.Earthworks>,
  drainage:Null<materia.terrain.Drainage>
}

/** Shared building snapshot. Lengths are millimetres. Treat the collections as read-only. */
class Building {
  public final drainageIssues:Array<DrainageReview.DrainageIssue>;
  public final earthworks:Null<materia.terrain.Earthworks>;
  // Clear floor patches keyed by room, independent of structural slab bays.
  public final floorFinishes:Map<String, Array<PolygonRoom.PolygonPart>> = [];

  /** Vertical courses on the outer face of the raft, innermost first. */
  public final raftEdge:Array<PolygonRoom.PolygonPart> = [];
  public final wallFinishes:Map<String, WallFinish> = [];
  public final skirtings:Map<String, Array<PolygonRoom.PolygonPart>> = [];
  public final roomCeilings:Map<String, Array<PolygonRoom.PolygonPart>> = [];
  public final serviceFrames:Array<ServiceFrame> = [];
  public final serviceBoxes:Array<ServiceBox> = [];

  public function polygonParts(level:Storey):Array<PolygonRoom.PolygonPart> {
    final parts = [for (room in level.polygons) for (part in room.parts) part];
    for (deck in level.decks) {
      for (part in deck.parts) parts.push(part);
    }
    if (raft != null && raft.spec.level == level.id) {
      for (part in raftEdge) parts.push(part);
    }
    if (wallFinishes.keys().hasNext() || floorFinishes.keys().hasNext() || roomCeilings.keys().hasNext()
      || skirtings.keys().hasNext()) {
      function append(id:String):Void {
        final finish = floorFinishes.get(id);
        if (finish != null) {
          for (part in finish) parts.push(part);
        }
        final lining = wallFinishes.get(id);
        if (lining != null) {
          for (part in lining.parts) parts.push(part);
        }
        final trim = skirtings.get(id);
        if (trim != null) {
          for (part in trim) parts.push(part);
        }
        final ceiling = roomCeilings.get(id);
        if (ceiling != null) {
          for (part in ceiling) parts.push(part);
        }
      }
      for (room in level.polygons) append(room.id);
      for (room in level.spaces) append(room.id);
    }
    return parts;
  }

  public final columns:Array<Column>;
  public final beams:Array<Beam>;
  public final roofs:Array<Roof>;
  public final stairs:Array<Stair>;
  public final foundation:Null<StripFoundation>;
  public final pads:Array<PadFooting>;
  public final raft:Null<RaftFoundation>;
  public final terrain:Null<materia.terrain.Terrain>;
  public final drainage:Null<materia.terrain.Drainage>;

  function new(public final id:String, public final label:String, public final storeys:Array<Storey>,
      structure:BuildingStructure, site:BuildingSiteData) {
    columns = structure.columns;
    beams = structure.beams;
    roofs = structure.roofs;
    stairs = structure.stairs;
    foundation = site.foundation;
    pads = site.pads;
    raft = site.raft;
    terrain = site.terrain;
    earthworks = site.work;
    drainage = site.drainage;
    drainageIssues = DrainageReview.check(this);
  }

  public static function create(id:String, label:String, storeys:Array<Storey>,
      ?options:BuildingOptions):Result<Building, String> {
    final members = options?.members;
    final spans = options?.spans;
    final covers = options?.covers;
    final flights = options?.flights;
    final strip = options?.strip;
    final mat = options?.mat;
    final terrain = options?.terrain;
    final clearance = options?.clearance;
    final grade = options?.grade;
    final grading = options?.grading;
    final platforms = options?.platforms;
    final earthworkStage = options?.earthworkStage ?? "excavation";
    final drains = options?.drains;
    final ids = Map<String, Bool>();
    function register(key:String):Result<Void, String> {
      if (key.trim() == "" || key.contains("|") || key.contains(":")) return Err('Invalid element ID "$key"');
      if (ids.exists(key)) return Err('Duplicate element ID #$key');
      ids.set(key, true);
      return Ok();
    }
    try register(id);
    if (terrain != null) {
      try register(terrain.id);
      for (p in terrain.points) try register(p.id);
    }
    if (storeys.length == 0) return Err('Building #$id needs at least one storey');
    final assemblies = Map<String, Assembly>();
    function registerAssembly(assembly:Assembly):Result<Void, String> {
      final known = assemblies.get(assembly.id);
      if (known == null) {
        try register(assembly.id);
        var thickness = 0.0;
        for (layer in assembly.layers) {
          try register(layer.id);
          if (layer.thickness <= 0) return Err('Invalid layer #${layer.id}');
          thickness += layer.thickness;
        }
        if (thickness <= 0 || thickness != assembly.thickness) return Err('Invalid assembly #${assembly.id}');
        assemblies.set(assembly.id, assembly);
      } else if (known != assembly) return Err('Conflicting assembly #${assembly.id}');
      return Ok();
    }
    for (level in storeys) {
      try register(level.id);
      for (polygon in level.polygons) {
        for (part in polygon.parts) {
          try register(part.id);
          if (part.assembly != null) {
            try registerAssembly(part.assembly);
            if (!part.floor
              || part.height != part.assembly.thickness) {
              return Err('Inconsistent polygon slab #${part.id}');
            }
          }
          for (o in part.openings) try register(o.id);
          try part.validate();
        }
      }
      if (level.clearHeight <= 0 || level.clearHeight > level.height) return Err('Invalid clearance #${level.id}');
      final spaces = Map<String, Space>();
      for (s in level.spaces) {
        try register(s.id);
        try s.validateFootprint();
        for (i in 1...s.parts.length) try register(s.parts[i].id);
        spaces.set(s.id, s);
      }
      for (edge in level.boundaries) {
        if (edge.levelId != level.id || !spaces.exists(edge.owner)
          || (edge.neighbor != null && !spaces.exists(edge.neighbor))) {
          return Err('Invalid boundary on #${level.id}');
        }
      }
      for (panel in level.ceilings) try register(panel.id);
      for (deck in level.decks) {
        try register(deck.id);
        for (part in deck.parts) {
          if (part.assembly != null) try registerAssembly(part.assembly);
        }
      }
      for (panel in level.slabs) {
        try register(panel.id);
        if (panel.assembly != null) {
          try registerAssembly(panel.assembly);
          if (panel.thickness != panel.assembly.thickness) return Err('Inconsistent slab thickness #${panel.id}');
        }
        final cutFrame = panel.floorProfile != "" && panel.subdivided;
        final validPart = cutFrame ? panel.space.parts.exists(p -> p.id == panel.part.id
          && p.x <= panel.part.x && p.y <= panel.part.y && p.east() >= panel.part.east()
          && p.north() >= panel.part.north())
          && !level.slabs.exists(other -> other != panel && other.part.overlaps(panel.part))
          && !panel.frameCuts.exists(cut -> cut.overlaps(panel.part)) : panel.space.parts.contains(panel.part);
        if (panel.thickness <= 0 || spaces.get(panel.space.id) != panel.space || !validPart)
          return Err('Invalid slab #${panel.id}');
      }
      for (wall in level.walls) {
        try register(wall.id);
        if ((switch wall.bearing {
          case "auto" | "yes" | "no": false;
          default: true;
        })) {
          return Err('Invalid bearing setting on #${wall.id}');
        }
        final panelBreak = wall.panelBreak;
        if (panelBreak != null) try register(panelBreak.id);
        for (stud in wall.backingStuds) try register(stud.id);
        for (change in wall.studOverrides) try register(change.id);
        final machining = wall.machining;
        if (machining != null) {
          if (wall.assembly.wallContribution == "") return Err('Machining #${machining.id} needs a framing assembly');
          try register(machining.id);
          for (run in machining.studRuns) {
            try register(run.id);
            if (run.start < 0 || run.finish < run.start || run.finish > wall.length || run.elevation < 0
              || run.elevation > level.clearHeight) {
              return Err('Stud service run #${run.id} lies outside wall #${wall.id}');
            }
          }
          for (run in machining.trackRuns) {
            try register(run.id);
            if (run.along < 0 || run.along > wall.length || run.bottom < 0 || run.top < run.bottom
              || run.top > level.clearHeight) {
              return Err('Track service run #${run.id} lies outside wall #${wall.id}');
            }
          }
          for (chamfer in machining.chamfers) {
            try register(chamfer.id);
            if (chamfer.member.trim() == "" || (!chamfer.start && !chamfer.end))
              return Err('Chamfer #${chamfer.id} needs a member and an end');
          }
        }
        for (run in wall.allCabinetRuns()) {
          try register(run.id);
          for (slot in run.slots) try register(slot.id);
        }
        if (!wall.independent()
          && (!spaces.exists(wall.owner) || (wall.neighbor != "" && !spaces.exists(wall.neighbor)))) {
          return Err('Unknown space on wall #${wall.id}');
        }
        if (wall.length <= 0 || !wall.span().isFinite() || wall.span() <= 0) return Err('Invalid wall #${wall.id}');
        try registerAssembly(wall.assembly);
        for (i in 0...wall.openings.length) {
          final a = wall.openings[i];
          try register(a.id);
          if (a.kind != "door" && a.kind != "window") return Err('Unknown opening kind #${a.id}');
          if ((a.hinge != "start" && a.hinge != "end") || (a.openingMode != "turn" && a.openingMode != "tilt"))
            return Err('Invalid hinge or opening mode #${a.id}');
          if (a.openPercent < 0 || a.openPercent > 100) return Err('Opening percentage must be 0 to 100 #${a.id}');
          if (a.trim != null && a.trim.cased()) {
            final overhang = a.trim.overhang(a);
            if (a.along - overhang < wall.startTrim || a.along + a.width + overhang > wall.length - wall.endTrim
              || a.sill + 1.0 * a.height + overhang > level.clearHeight) {
              return Err('Casing outside wall #${a.id}');
            }
          }
          if (a.shadeProjection > 0
            && (wall.neighbor != "" || wall.independent())) {
            return Err('Shade requires an exterior wall #${a.id}');
          }
          final detailError = a.detailProblem(wall.assembly.thickness);
          if (detailError != null) return Err('$detailError #${a.id}');
          if (!a.fits(wall, level.clearHeight)) return Err('Opening #${a.id} outside wall');
          for (j in 0...i) {
            final b = wall.openings[j];
            if (a.overlaps(b)) return Err('Openings #${a.id} and #${b.id} overlap');
          }
        }
      }
    }
    final columns = members ?? [];
    final supports = Map<String, Column>();
    for (column in columns) {
      supports.set(column.id, column);
      try register(column.id);
      try column.validate(storeys);
    }
    final beams:Array<Beam> = [];
    final pairs = Map<String, Bool>();
    if (spans != null) {
      for (s in spans) {
        try register(s.id);
        final beam = try Beam.resolve(s, storeys, supports);
        final pair = s.level + ":" + (s.start < s.end ? s.start + ":" + s.end : s.end + ":" + s.start);
        if (pairs.exists(pair)) return Err('Duplicate beam between #${s.start} and #${s.end}');
        pairs.set(pair, true);
        beams.push(beam);
      }
    }
    // Resolve against the finished grade before cutting trenches. Switching
    // excavation display stages must not feed back into the footing depths.
    final hasDrops = covers != null
      && covers.exists(s -> s.trim?.drainage != null && s.trim?.drainage?.position != "none");
    final surface = (hasDrops || drains != null || (strip != null && strip.axis != "off")) && terrain != null
      ? try materia.terrain.Earthworks.create(terrain, [], grade, grading, platforms) : null;
    final flow = drains != null && terrain != null && surface != null
      ? try materia.terrain.Drainage.create(terrain, surface, drains) : null;
    final channelCut = flow?.cut;
    final drainage = drains != null && drains.visible ? flow : null;
    final roofs:Array<Roof> = [];
    if (covers != null) {
      for (s in covers) {
        try register(s.id);
        final assembly = s.assembly;
        if (assembly != null) {
          try registerAssembly(assembly);
          if (assembly.thickness != s.thickness) return Err('Roof #${s.id} thickness must match its assembly');
        }
        if (roofs.exists(r -> r.spec.level == s.level)) return Err('Level #${s.level} already has a roof');
        roofs.push(try Roof.resolve(s, storeys, columns, surface, drainage, mat?.exposure ?? 0));
      }
    }
    final stairs:Array<Stair> = [];
    final levels = storeys.copy();
    if (flights != null) {
      for (spec in flights) {
        try register(spec.id);
        final stair = try Stair.resolve(spec, storeys, columns, beams, stairs);
        stairs.push(stair);
        for (i in 0...levels.length) {
          if (levels[i].id == spec.top) {
            final cut = stair.cut(levels[i]);
            for (panel in cut.slabs) {
              if (!levels[i].slabs.exists(p -> p.id == panel.id)) try register(panel.id);
            }
            levels[i] = cut;
          }
        }
      }
    }
    for (i in 0...levels.length) {
      final level = levels[i];
      if (!level.walls.exists(w -> w.openings.exists(o -> o.slabPocket() > 0))
        && !level.slabs.exists(p -> p.pockets.length > 0)) {
        continue;
      }
      final panels:Array<Slab> = [];
      for (panel in level.slabs) panels.push(try panel.withThresholds(level.walls));
      levels[i] = Storey(level.id, level.label, level.elevation, level.height, level.clearHeight,
        level.spaces, level.boundaries, panels, level.walls, level.polygons, level.ceilings, level.frameFixings,
        level.decks);
    }
    if (mat != null && (strip != null || columns.exists(c -> c.pad != null)))
      return Err("Turn off strip and pad footings before using a raft");
    final raft = mat == null ? null : try RaftFoundation.resolve(levels[0], mat);
    final foundation = strip == null ? null : try StripFoundation.resolve(levels[0], strip, surface);
    final pads = try PadFooting.resolve(levels[0], columns, foundation);
    var work:Null<materia.terrain.Earthworks> = null;
    if (terrain != null && (clearance != null || grade != null || channelCut != null)) {
      var trench:Null<materia.terrain.Earthworks.PolygonTrench> = null;
      final pits:Array<materia.terrain.Earthworks.Excavation> = [];
      final solids:Array<materia.terrain.Earthworks.FoundationSolid> = [];
      function concrete(box:PadFooting.ConcreteBox):Void {
        solids.push(materia.terrain.Earthworks.FoundationSolid(box.west, box.south, box.bottom, box.east, box.north,
          box.top,
          box.path == null
          ? null
          : materia.terrain.GradeFootprint([[for (p in box.path) materia.terrain.Terrain.Vertex(p.x, p.y, 0)]])));
      }
      if (clearance != null) {
        final w:Float = clearance;
        if (w < 0 || !w.isFinite()) return Err("Working clearance cannot be negative");
        function pit(r:StripFoundation.StripRect, z:Float):Void {
          pits.push(materia.terrain.Earthworks.Excavation(r.west - w, r.south - w, r.east + w, r.north + w, z));
        }
        if (foundation != null && foundation.profiles.length > 0) trench = try foundation.trench(levels[0], w);
        if (foundation != null) {
          for (r in foundation.boxes) {
            pits.push(materia.terrain.Earthworks.Excavation(r.west - w, r.south - w, r.east + w, r.north + w,
              r.bottom));
            concrete(r);
          }
        }
        for (pad in pads) {
          pit(pad.footprint, pad.bottom);
          for (box in pad.parts) concrete(box);
        }
        if (raft != null) {
          if (raft.polygon != null) trench = try raft.polygon.trench(raft.spec, raft.top, w);
          for (box in raft.parts) {
            if (raft.polygon == null || box.top < raft.top) concrete(box);
          }
          for (r in raft.footprint) pit(r, raft.top - raft.spec.thickness);
          for (r in raft.edges) pit(r, raft.bottom);
        }
      }
      if (grade != null || pits.length > 0 || trench != null || channelCut != null) {
        work = try materia.terrain.Earthworks.staged(terrain, pits, {
          grade: grade,
          settings: grading,
          additional: platforms
        }, solids, earthworkStage, {
          trench: trench,
          channels: channelCut
        });
      }
    }
    return Ok(Building(id, label, levels, {
      columns: columns,
      beams: beams,
      roofs: roofs,
      stairs: stairs
    }, {
      foundation: foundation,
      pads: pads,
      raft: raft,
      terrain: terrain,
      work: work,
      drainage: drainage
    }));
  }

  public function areaM2():Float {
    var area = 0.0;
    for (level in storeys) area += level.areaM2();
    return area;
  }
}
