package materia.bim.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.WorkbenchRegistry;
import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneStyle;
import materia.arch.BuildingSceneStyle.BuildingAppearanceKind;
import materia.arch.BuildingSceneStyle.BuildingOpeningPartSpec;
import materia.bim.core.Building;
import materia.bim.core.WallContribution;
import materia.bim.geometry.FastPreviewModel;
import materia.bim.geometry.FastPreviewModel.FastPreviewCache;
import materia.bim.geometry.FastPreviewModel.FastPreviewStats;
import materia.bim.geometry.FastPreviewModel.PreviewMeshEntry;
import materia.bim.geometry.GeometryIndex;
import materia.bim.geometry.LiveModel;
import materia.bim.ui.BimCapabilities.ArchitectureSceneContributor;
import materia.bim.ui.BimCapabilities.ArchitectureSceneProjection;
import materia.bim.ui.BimCapabilities.ArchitectureSceneTarget;
import materia.bim.ui.BimCapabilities.WallContributionCapability;
import materia.bim.ui.ArchitectureWorkbenchHooks.ArchitectureProjector;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.CadSceneGeometry.CenteredSceneMesh;
import materia.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import std.collections.ReadonlyArray;

typedef TerrainRecordSpec = {
  final meshPrefix:String;
  final terrainId:String;
  final terrainLabel:String;
  final retainingId:String;
  final retainingLabel:String;
}

private typedef BuildingMeshSink = {
  final meshPrefix:String;
  final add:(id:String, label:String, color:Int, visible:Bool) -> Bool;
  final addOpeningPart:(opening:materia.bim.core.Opening, spec:BuildingOpeningPartSpec) -> Bool;
  final detailedFraming:Bool;
}

class ArchitectureGeometry {
  var cache = Map<String, CenteredSceneMesh>();
  final previewCache:FastPreviewCache;
  var previewMeshes = new Map<String, {final contentKey:String;
  final cached:CenteredSceneMesh;
  }>();
  var previewRevision = 0;
  public private(set) var lastPreviewStats:Null<FastPreviewStats> = null;
  public var detailedWall:Null<String>;
  /** What the scene contributors resolved for the building shown, under keys of their own. */
  public private(set) var extensions = ExtensionMap();
  var sectionCache = Map<String, GeometryData>();
  var previous:Null<GeometryIndex>;
  var revision = 0;
  public private(set) var tessellations:Int = 0;

  public function new(final workbenches:WorkbenchRegistry, ?previewCache:FastPreviewCache) {
    this.previewCache = previewCache ?? FastPreviewCache();
  }

  public static function sourceId(sceneId:String):String return BuildingSceneStyle.sourceId(sceneId);

  /** The part of the scene id `id` that follows its host element's id. */
  public static function afterHost(id:String, host:String):String {
    final rest = id.removePrefix(host);
    return rest == "" ? "" : rest.slice(rest.indexAfter(rest.startIndex()));
  }

  function placed(live:LiveModel, id:String, shared:Null<CenteredSceneMesh>, opening:Null<materia.bim.core.Opening>,
      casingCount:Int):CenteredSceneMesh {
    if (opening == null) return meshOf(live.element(id).shape(), id, shared);
    // OpeningDefinition orders BlueprintCompiler solids as [frame..., casing..., threshold..., trim..., infill...].
    final element = live.element(opening.id);
    final whole = element.shape();
    final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
    final inst = element as? materia.cad.parametric.InstanceElement;
    final def = inst == null ? null : live.cad.definition(inst.definitionId);
    function countProp(key:String, fallback:Int):Int {
      final p = def?.property(key);
      return p == null ? fallback : p.value.asInt();
    }
    final infillCount = countProp("ifc.ArchKit.InfillCount", opening.paneCount());
    final trimCount = countProp("ifc.ArchKit.TrimCount",
      (opening.lintelHeight > 0 ? 1 : 0) + (opening.sillThickness > 0 ? 1 : 0));
    final thresholdCount = countProp("ifc.ArchKit.ThresholdCount",
      opening.trim != null && opening.trim.threshold != "none" ? 1 : 0);
    final actualCasingCount = countProp("ifc.ArchKit.CasingCount", casingCount);
    final split = Math.max(0, count - infillCount).toInt();
    final trim = Math.max(0, split - trimCount).toInt();
    final threshold = Math.max(0, trim - thresholdCount).toInt();
    final casing = Math.max(0, threshold - actualCasingCount).toInt();
    var first = 0;
    var last = casing;
    if (id == opening.id) {
      first = split;
      last = count;
    } else if (id.endsWith(":derived:trim")) {
      first = trim;
      last = split;
    } else if (id.endsWith(":derived:threshold")) {
      first = threshold;
      last = trim;
    } else if (id.endsWith(":derived:casing")) {
      first = casing;
      last = threshold;
    }
    if (last <= first) return meshOf(whole, id, shared);
    final solids:Array<materia.cad.Shape> = [];
    defer {
      for (solid in solids) solid.close();
    }
    for (i in first...last)
      solids.push(whole.subshape(CadKit.ShapeKind.Solid, i));
    final group = materia.cad.Shape.compound(solids);
    defer group.close();
    return meshOf(group, id, shared);
  }

  function meshOf(shape:materia.cad.Shape, id:String, shared:Null<CenteredSceneMesh>):CenteredSceneMesh {
    // Geometry is centered in local coordinates. Each instance retains its own world placement.
    if (shared != null) {
      return {
        key: shared.key,
        mesh: shared.mesh,
        center: CadSceneGeometry.boundsFrame(shape.bounds()).center,
        size: shared.size
      };
    }
    return CadSceneGeometry.centeredShape(shape, "archkit:" + revision + ":" + id, 0.5, 0.75);
  }

  // The scene has one tint per selectable host. Use its outermost finish.
  static function finish(assembly:Null<materia.bim.core.Assembly>, top:Bool, fallback:Int):Int
    return BuildingSceneStyle.assemblyFinishRgb(assembly, top, fallback);

  static function applyAppearance(record:SceneObjectData, kind:BuildingAppearanceKind):Void {
    switch kind {
      case None:
      case WindowGlass:
        record.appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
      case Aluminium:
        record.appearance = materia.project.Appearance.Appearances.preset("aluminium");
      case Painted:
        record.appearance = materia.project.Appearance.Appearances.preset("painted");
      case MachinedSteel:
        record.appearance = materia.project.Appearance.Appearances.preset("machined-steel");
    }
  }

  public static function buildTerrainMesh(key:String, site:materia.terrain.Terrain,
      work:Null<materia.terrain.Earthworks>,
      walls:Bool = false):CenteredSceneMesh {
    final tri = BuildingSceneMesh.terrain(site, work, walls);
    return {
      key: key,
      mesh: ServiceRouteGeometry.toGeometryData(tri),
      center: tri.center,
      size: [tri.size[0] / 1000.0, tri.size[1] / 1000.0, (tri.size[2] / 1000.0).max(0.001)]
    };
  }

  /** Project terrain soil and optional retaining walls into `records` and `meshes`. */
  public static function appendTerrainRecords(site:materia.terrain.Terrain, work:Null<materia.terrain.Earthworks>,
      spec:TerrainRecordSpec, records:Array<SceneObjectData>, meshes:Map<String, GeometryData>):Void {
    final soil = work?.soil;
    if (soil == null || soil.faces.length > 0) {
      final item = buildTerrainMesh(spec.meshPrefix + ":site", site, work, false);
      meshes.set(item.key, item.mesh);
      records.push(CadSceneGeometry.meshRecord(spec.terrainId, spec.terrainLabel, item, {
        red: 0.51,
        green: 0.64,
        blue: 0.39
      }));
    }
    if (work != null && work.wallFaces.length > 0) {
      final wall = buildTerrainMesh(spec.meshPrefix + ":retaining", site, work, true);
      meshes.set(wall.key, wall.mesh);
      records.push(CadSceneGeometry.meshRecord(spec.retainingId, spec.retainingLabel, wall, {
        red: 0.41,
        green: 0.46,
        blue: 0.53
      }));
    }
  }

  /**
   * Shared `Building` -> `(records, meshes)` scene projection used by both exact OCCT `prepare(...)`
   * and Manifold `prepareFastPreview(...)`.
   */
  function projectBuilding(building:Building, sink:BuildingMeshSink,
      projections:ReadonlyArray<ArchitectureSceneProjection>, target:ArchitectureSceneTarget,
      services:Null<materia.arch.ServiceLayout.ServiceRoutes>):Void {
    final namedContributions = Map<String, WallContribution>();
    final additiveContributions:Array<WallContribution> = [];
    for (capability in BimCapabilities.of(workbenches, cap -> cap as? WallContributionCapability)) {
      for (id => provider in capability.namedWallContributions()) namedContributions.set(id, provider);
      for (provider in capability.additiveWallContributions()) additiveContributions.push(provider);
    }
    final records = target.records;
    final meshes = target.meshes;
    final nextSections = target.nextSections;

    final site = building.terrain;
    if (site != null) {
      appendTerrainRecords(site, building.earthworks, {
        meshPrefix: sink.meshPrefix,
        terrainId: "hxon:" + site.id,
        terrainLabel: building.earthworks?.label() ?? "Existing terrain",
        retainingId: "hxon:" + site.id + ":derived:retaining",
        retainingLabel: "Retaining walls"
      }, records, meshes);
    }
    for (s in building.stairs) {
      for (group in s.groups) {
        final spec = BuildingSceneStyle.stairGroupSpec(s, group);
        if (sink.add(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
      }
    }
    for (r in building.roofs) {
      _ = sink.add(r.spec.id, r.spec.label + " / roof", finish(r.spec.assembly, true, 0x526b80), !r.spec.framed());
      for (part in r.trim) {
        final spec = BuildingSceneStyle.roofTrimSpec(r, part);
        if (sink.add(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
      }
      for (projection in projections) projection.appendRoof(r);
    }
    for (projection in projections) projection.appendRoofStructure();

    for (pad in building.pads) {
      _ = sink.add(pad.id, pad.column.label + " / pad footing", 0x969da4,
        !projections.exists(p -> p.replacesPad(pad.id)));
    }
    final raft = building.raft;
    if (raft != null) _ = sink.add(raft.id, "Raft foundation", 0x969da4, true);
    final strip = building.foundation;
    if (strip != null) _ = sink.add(strip.id, "Strip foundation", 0x969da4, true);
    for (projection in projections) projection.appendFoundation();

    for (b in building.beams) {
      _ = sink.add(b.spec.id, b.spec.label + " / beam", 0x55798b,
        !projections.exists(p -> p.replacesBeam(b.spec.id)));
    }
    for (c in building.columns) {
      _ = sink.add(c.id, c.label + " / column", 0xb47c50,
        !projections.exists(p -> p.replacesColumn(c.id)));
    }

    for (l in building.storeys) {
      function addOpenings(openings:Array<materia.bim.core.Opening>, depth:Float):Void {
        for (o in openings) {
          for (spec in BuildingSceneStyle.openingPartSpecs(l.label, o, depth)) {
            if (sink.addOpeningPart(o, spec)) applyAppearance(records[records.length - 1], spec.appearance);
          }
        }
      }
      for (part in building.polygonParts(l)) {
        final spec = BuildingSceneStyle.polygonPartSpec(l, part);
        if (sink.add(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
        if (!l.decks.exists(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"))) {
          addOpenings(part.openings, part.depth);
        }
      }
      final names = materia.arch.RoomNames(l);
      if (sink.detailedFraming) {
        appendServiceBoxes(building, l, target);
        for (projection in projections) projection.appendStorey(l);
      }
      for (panel in l.horizontalPanels()) {
        final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
        final replaced = projections.exists(p -> p.replacesSlab(panel.id));
        if (panel.ceiling == null) {
          _ = sink.add(panel.id, l.label + " / " + names.label(panel.space) + " floor" + suffix,
            finish(panel.assembly, true, 0x91a7ac), panel.floorProfile == "" && !replaced);
        }
        if (sink.detailedFraming) {
          for (projection in projections) projection.appendFloor(l, panel);
        }
      }
      for (w in l.walls) {
        final contribution = sink.detailedFraming ? namedContributions.get(w.assembly.wallContribution) : null;
        _ = sink.add(w.id, l.label + " / " + w.label, finish(w.assembly, false,
          w.neighbor == "" ? 0xeadcc5 : 0xb9cbbb), contribution == null || projections.length == 0);
        if (sink.detailedFraming) {
          for (projection in projections) projection.appendWall(l, w, contribution, detailedWall);
        }
        for (provider in additiveContributions) {
          for (item in provider.resolve(w, l)) {
            final box = BuildingSceneStyle.wallComponentPlacement(l.elevation, w, item);
            records.push(CadSceneGeometry.staticRecordMm({
              id: "hxon:" + w.id + ":derived:" + item.id,
              label: w.label + " / " + item.label,
              type: "rectangle",
              xMm: box.cx,
              yMm: box.cy,
              zMm: box.cz,
              widthMm: box.sx,
              heightMm: box.sy,
              depthMm: box.sz,
              red: 0.78,
              green: 0.66,
              blue: 0.50
            }));
          }
        }
        addOpenings(w.openings, w.assembly.thickness);
      }
    }

    if (services != null) {
      ServiceRouteGeometry.add(services, records, (key, build) -> {
        final mesh = nextSections.get(key) ?? sectionCache.get(key) ?? build();
        nextSections.set(key, mesh);
        meshes.set(key, mesh);
      });
    }
  }

  /** The boxes that services reach, which are there with or without any structural kit. */
  static function appendServiceBoxes(building:Building, storey:materia.bim.core.Storey,
      target:ArchitectureSceneTarget):Void {
    for (box in building.serviceBoxes) {
      if (box.level != storey.id) continue;
      final key = "service-box/" + [box.width, box.depth, box.height].join("/");
      if (!target.nextSections.exists(key)) {
        var mesh = target.sectionCache.get(key);
        if (mesh == null) {
          final block = materia.cad.modeling.Part.box(box.width, box.depth, box.height, Min, Min, Min);
          defer block.close();
          final stock = block.refined();
          defer stock.close();
          final shape = stock.shape;
          mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.25, 0.5), shape, [0.0, 0.0, 0.0]);
        }
        target.nextSections.set(key, mesh);
        target.meshes.set(key, mesh);
      }
      target.records.push(CadSceneGeometry.staticRecordMm({
        id: "hxon:" + box.id,
        label: box.label,
        type: "cad-preview",
        xMm: box.x,
        yMm: box.y,
        zMm: box.z,
        widthMm: box.width,
        heightMm: box.depth,
        depthMm: box.height,
        red: 0.54,
        green: 0.62,
        blue: 0.67,
        meshSnapshot: key
      }));
    }
  }

  /** `services` are the routes to show with the building, if any. */
  public function prepare(live:LiveModel, building:Building, ?scene:SceneSurface,
      ?services:materia.arch.ServiceLayout.ServiceRoutes):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>
      } {
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final nextSections = Map<String, GeometryData>();
    final keys = GeometryIndex(building);
    final next = Map<String, CenteredSceneMesh>();
    final prototypes = Map<String, CenteredSceneMesh>();
    // Seed from surviving instances so source order and deletion of the first
    // occurrence cannot change the resource used by the rest of the group.
    final prior = previous;
    if (prior != null) {
      for (id => old in cache) {
        final key = keys.prototype(id);
        if (key != null && keys.same(prior, id)) prototypes.set(key, old);
      }
    }
    var rebuilt = 0;
    revision++;

    function add(id:String, label:String, color:Int, visible:Bool = true, ?opening:materia.bim.core.Opening,
        casingCount:Int = 0):Bool {
      final old = cache.get(id);
      final item = if (old != null && previous != null && keys.same(previous, id)) old else {
        final key = keys.prototype(id);
        final shared = key == null ? null : prototypes.get(key);
        final instance = placed(live, id, shared, opening, casingCount);
        if (shared == null) {
          rebuilt++;
          if (key != null) prototypes.set(key, instance);
        }
        instance;
      };
      next.set(id, item);
      meshes.set(item.key, item.mesh);
      records.push(CadSceneGeometry.tintedMeshRecord("hxon:" + id, label, item, color, visible));
      return true;
    }

    final target:ArchitectureSceneTarget = {
      records: records,
      meshes: meshes,
      sectionCache: sectionCache,
      nextSections: nextSections
    };
    final projections = [for (contributor in BimCapabilities.of(workbenches,
      cap -> cap as? ArchitectureSceneContributor)) contributor.project(building, target)];
    projectBuilding(building, {
      meshPrefix: 'archkit:$revision',
      add: (id, label, color, visible) -> add(id, label, color, visible),
      addOpeningPart: (opening, spec) -> add(spec.id, spec.label, spec.color, true, opening, spec.casingCount),
      detailedFraming: true
    }, projections, target, services);

    // Publish the cache only after the scene transaction has succeeded.
    final resolved = ExtensionMap();
    for (projection in projections) projection.publish(resolved);
    final priorExtensions = extensions;
    extensions = resolved;
    try {
      for (bench in workbenches.all()) {
        if (bench is ArchitectureProjector) bench.projectArchitecture(this, records);
      }
      scene?.replaceGeneratedGeometry(records, meshes);
    } catch (error:Exception) {
      extensions = priorExtensions;
      throw error;
    }
    previous = keys;
    cache = next;
    sectionCache = nextSections;
    tessellations = rebuilt;
    return {records: records, meshes: meshes};
  }

  /** Clear retained Manifold fast-preview caches (e.g. on document reload or close). */
  public function clearFastPreviewCache():Void {
    previewCache.clear();
    previewMeshes.clear();
    lastPreviewStats = null;
  }

  function fastPreviewMeshOf(entry:PreviewMeshEntry, id:String):CenteredSceneMesh {
    final existing = previewMeshes.get(id);
    if (existing != null && existing.contentKey == entry.contentKey) return existing.cached;
    final cached = CadSceneGeometry.centeredFastPreviewMesh(entry.mesh, entry.bounds, entry.watertight,
      'archkit:preview:$previewRevision:$id');
    previewMeshes.set(id, {contentKey: entry.contentKey, cached: cached});
    return cached;
  }

  /**
   * Project a candidate `Building` directly into `SceneSurface` using Manifold fast-preview meshes
   * (zero OCCT `LiveModel.apply` or OCCT tessellation during interactive drags). Call `prepare(...)`
   * on drag release or commit to swap back to authoritative exact OCCT B-Rep geometry.
   */
  public function prepareFastPreview(building:Building, ?scene:SceneSurface,
      ?services:materia.arch.ServiceLayout.ServiceRoutes, ?fallbackLive:LiveModel,
      circularSegments:Int = 0, ?blueprintCache:CompiledBlueprintCache):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>,
        stats:FastPreviewStats
      } {
    final model = FastPreviewModel.build(building, previewCache, fallbackLive, circularSegments, true,
      blueprintCache);
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final nextSections = Map<String, GeometryData>();
    final usedPreviewIds = Map<String, Bool>();
    previewRevision++;

    function pushEntry(id:String, label:String, color:Int, entry:Null<PreviewMeshEntry>,
        visible:Bool = true):Bool {
      if (entry == null) return false;
      final item = fastPreviewMeshOf(entry, id);
      usedPreviewIds.set(id, true);
      meshes.set(item.key, item.mesh);
      records.push(CadSceneGeometry.tintedMeshRecord("hxon:" + id, label, item, color, visible));
      return true;
    }

    projectBuilding(building, {meshPrefix: 'archkit:preview:$previewRevision',
      add: (id, label, color, visible) -> pushEntry(id, label, color, model.get(id), visible),
      addOpeningPart: (opening, spec) -> {
        final entry = spec.bucket == BuildingSceneStyle.BUCKET_INFILL
          ? (model.openingPart(opening.id, FastPreviewModel.PART_INFILL) ?? model.get(opening.id))
          : model.openingPart(opening.id, spec.bucket);
        return pushEntry(spec.id, spec.label, spec.color, entry, true);
      },
        detailedFraming: false}, [], {
          records: records,
          meshes: meshes,
          sectionCache: sectionCache,
          nextSections: nextSections
        }, services);

    for (k => v in nextSections) sectionCache.set(k, v);

    final staleIds:Array<String> = [];
    for (id in previewMeshes.keys()) {
      if (!usedPreviewIds.exists(id)) staleIds.push(id);
    }
    for (id in staleIds) previewMeshes.remove(id);

    for (bench in workbenches.all()) {
      if (bench is ArchitectureProjector) bench.projectArchitecture(this, records);
    }
    scene?.replaceGeneratedGeometry(records, meshes);
    lastPreviewStats = model.stats;
    return {records: records, meshes: meshes, stats: model.stats};
  }
}
