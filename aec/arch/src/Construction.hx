package materia.arch;

import materia.arch.ConstructionContext.BuildContext;
import materia.arch.ConstructionContext.MaterialLinks;
import materia.arch.FramingExtension.FramingDefaults;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

internal typedef BuildOptions = {
  ?deferRooms:String,
  ?reuse:SpaceProjection,
  ?solver:OpeningConstraints,
  ?framing:FramingExtension
}

/** Architectural rules for turning a spatial layout into a physical building. */
internal class Construction {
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

  public static function build(id:String, input:BuildingInput, document:std.document.Document, levels:Array<Layout>,
      assemblies:Map<String, Assembly>, links:MaterialLinks, ?options:BuildOptions):Result<Building, String> {
    final deferRooms = options?.deferRooms;
    final reuse = options?.reuse;
    final solver = options?.solver;
    final framing = options?.framing;
    final systems = try ConstructionSteel.resolveSteelSystems(input, document, assemblies, framing);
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
      hosts.set(level.id, try ConstructionWalls.resolveLevelWalls(level, ctx, used));
    }
    if (OpeningAlignment.active(input)) _ = try OpeningAlignment.resolve(input, hosts, solver);
    for (i in 0...levels.length) {
      storeys.push(try ConstructionStoreys.buildStorey(levels, i, ctx, deferRooms, hosts));
    }
    for (w in input.wall) {
      final key = try Plan.identity(w.header);
      if (!used.contains(key)) return Err('Wall #$key has no matching boundary');
    }
    final ground = levels[0];
    final columns = try ConstructionStructure.buildColumns(input, storeys, ground);
    final beams = try ConstructionStructure.buildBeams(input);
    // A block for part of an edge describes a wall that keeps its generated ID.
    final wallIds = [for (w in input.wall) if (w.span != "") w.header.id ?? "" => WallIdentity.generated(w.owner,
      w.face, w.neighbor ?? "", w.span)];
    final roofs:Array<materia.bim.core.Roof.RoofSpec> = [];
    for (r in input.roof) roofs.push(try ConstructionRoofs.buildRoofSpec(r, assemblies, links, wallIds, framing));
    final stairs = try ConstructionStructure.buildStairs(input);
    final foundations = try ConstructionStructure.buildFoundations(input, ground);
    final building = try ConstructionSite.createBuildingWithSite(id, input, {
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
    try ConstructionServices.serviceFrames(building, input, framing);
    try ConstructionServices.serviceBoxes(building, input, wallIds);
    _ = try RaftEdging.resolve(building, input, assemblies);
    if (framing != null) try framing.validateBuilding(building);
    return Ok(building);
  }
}
