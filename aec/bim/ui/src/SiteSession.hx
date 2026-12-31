package materia.bim.ui;

import haxeon.ui.hxon.HxonCodeState;
import std.schema.HxonSourceLinks;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.WorkbenchRegistry;
import materia.bim.core.Site;
import materia.bim.core.Site.PlacedBuilding;
import materia.bim.geometry.FastPreviewModel.FastPreviewCache;
import materia.bim.geometry.FastPreviewModel.FastPreviewStats;
import materia.bim.geometry.LiveModel;
import materia.building.BuildingDomains;
import materia.building.BuildingState;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.scene.CadSceneGeometry;
import materia.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import std.Exception;
import std.Observable;
import std.document.DocumentVariant;
import std.fs.Files;
import std.fs.Path;

private typedef LineStripSegment = {
  final axMm:Float;
  final ayMm:Float;
  final bxMm:Float;
  final byMm:Float;
  final zMm:Float;
}

private typedef LineStripStyle = {
  final widthM:Float;
  final depthM:Float;
  final red:Float;
  final green:Float;
  final blue:Float;
}

typedef PreparedSiteScene = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
}

/**
 * Multi-building `Site` document session for Materia's desktop editor.
 *
 * Loads a root `Site` `.hxon` document via `materia.building.SiteDocument` (resolving each building with
 * `FramingAuthoring.extension()`), runs live `SiteCheck` (setbacks, clearances, coverage, truck
 * access corridors, earthworks, drainage) and `SiteBudget`, composes all placed buildings via
 * `FastPreviewModel` + `SiteSession`-owned `FastPreviewCache` instances (reused across repeated
 * placements and hot-reloads) into `SceneSurface` at their exact `(x, y, z, yaw)` world transforms,
 * and keeps exact OCCT `LiveModel` compilation opt-in/lazy via `liveModelFor(...)`.
 */
class SiteSession implements Observable implements std.Disposable {
  /** Document session extension slot key storing the active multi-building site session. */
  public static final DOC_KEY = ExtensionKey<SiteSession>("bim.site-session",
    raw -> raw as? SiteSession);

  public static inline final BUILDING_PREFIX = "site:building:";
  public static inline final GUIDE_PREFIX = "site:guide:";

  public private(set) var sourcePath:Null<String>;
  public private(set) var document:SiteDocument;
  public private(set) var check:SiteCheck;
  public private(set) var budget:Null<SiteBudget> = null;
  public private(set) var budgetError:Null<String> = null;
  public final buildingState = BuildingState();
  public private(set) var revision:Int = 0;
  public private(set) var closed:Bool = false;
  public private(set) var referencedBuildingPaths:Array<String> = [];
  public private(set) var modelWarnings:Map<String, String> = Map();
  public private(set) var lastPreviewStats:Null<FastPreviewStats> = null;

  @:unobservable var buildingFileSnapshots:Map<String, String> = Map();
  @:unobservable var liveModels:Map<String, LiveModel> = Map();
  @:unobservable var previewCaches:Map<String, FastPreviewCache> = Map();
  @:unobservable var previewGeometries:Map<String, ArchitectureGeometry> = Map();
  @:unobservable public final sharedBlueprintPreviews:FastPreviewCache = FastPreviewCache();
  @:unobservable public final blueprintCache:CompiledBlueprintCache;
  @:unobservable final ownsBlueprintCache:Bool;
  @:unobservable final workbenches:WorkbenchRegistry;

  public function new(public private(set) var source:String, ?sourcePath:String,
      ?blueprintCache:CompiledBlueprintCache, ?plugins:EditorPluginBundle) {
    this.sourcePath = sourcePath;
    this.ownsBlueprintCache = blueprintCache == null;
    this.blueprintCache = blueprintCache ?? CompiledBlueprintCache();
    this.workbenches = (plugins ?? EditorPluginBundle.empty()).createWorkbenches();
    buildingState.domains = BimCapabilities.domains(workbenches);
    final loaded = switch loadState(source, sourcePath, buildingState.domains) {
      case Ok(v): v;
      case Err(reason):
        if (this.ownsBlueprintCache) this.blueprintCache.dispose();
        throw Exception('Could not load the site: $reason');
    };
    document = loaded.document;
    referencedBuildingPaths = loaded.referencedPaths;
    buildingFileSnapshots = loaded.snapshots;
    _ = buildingState.installSiteDocument(document, sourcePath);
    check = buildingState.siteCheck ?? SiteCheck.forDocument(document);
    budget = buildingState.siteBudget;
    budgetError = buildingState.siteBudgetError;
  }

  /** Number of lazily compiled exact OCCT `LiveModel` handles currently owned by this session. */
  public function liveModelCount():Int {
    var count = 0;
    for (_ in liveModels.keys()) count++;
    return count;
  }

  /** Number of unique building `FastPreviewCache` instances retained by this session. */
  public function previewBuildingCount():Int {
    var count = 0;
    for (_ in previewCaches.keys()) count++;
    return count;
  }

  /** Total cached `PreviewMeshEntry` count across this session's `FastPreviewCache` instances. */
  public function previewCacheEntries():Int {
    var total = 0;
    for (cache in previewCaches) total += cache.size();
    return total;
  }

  /** Cumulative `FastPreviewCache` hits across all unique buildings in this session. */
  public function previewCacheHits():Int {
    var total = 0;
    for (cache in previewCaches) total += cache.hits;
    return total;
  }

  /** Resolves a site element `#id` (or `site:building:<id>:*` scene record key) to its HXON source location. */
  public function sourceLocation(id:String):Null<HxonSourceLocation> {
    var clean = id.trim();
    if (clean.startsWith(BUILDING_PREFIX)) {
      final parts = clean.split(":");
      if (parts.length >= 3) clean = parts[2];
    }
    return HxonSourceLinks.sourceLocationInText(source, clean, sourcePath);
  }

  /** Returns the innermost site block `#id` enclosing 1-based `line` in this site document. */
  public function blockIdAtLine(line:Int):Null<String>
    return HxonSourceLinks.blockIdAtLineInText(source, line);

  /** Focuses site element `#id` in `codeState` using shared `HxonSourceLinks` span resolution. */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final loc = sourceLocation(id);
    if (loc == null) return false;
    if (codeState != null) return codeState.focusLocation(source, loc);
    return true;
  }

  /**
   * Lazily compile (or return cached) exact OCCT `LiveModel` for placed building `buildingId`,
   * sharing one handle across placements that reference the same building source.
   */
  public function liveModelFor(buildingId:String):Result<LiveModel, String> {
    if (closed) return Err("Site session is closed");
    final buildings = document.site.buildings;
    for (i in 0...buildings.length) {
      final placed = buildings[i];
      if (placed.id != buildingId) continue;
      final key = uniquePlanKey(document, i, placed);
      final existing = liveModels.get(key);
      if (existing != null) return Ok(existing);
      final plan = document.plans.get(placed.id);
      if (plan == null) return Err('Missing plan for placed building #${placed.id}');
      try {
        final live = LiveModel(plan.building, blueprintCache);
        liveModels.set(key, live);
        pruneBlueprintCache(liveModels);
        return Ok(live);
      } catch (e:Exception) {
        modelWarnings.set(key, e.message);
        pruneBlueprintCache(liveModels);
        return Err(e.message);
      }
    }
    return Err('Unknown placed building #$buildingId');
  }

  /** Scene object ID prefix for all geometry belonging to placed building `buildingId`. */
  public static function buildingObjectPrefix(buildingId:String):String
    return BUILDING_PREFIX + buildingId + ":";

  /**
   * Whether the site file or any referenced building `.hxon` file (including variant base layers)
   * currently differs on disk from the loaded snapshot.
   */
  public function hasExternalDiskChanges(currentPath:String):Bool {
    switch Files.readText(currentPath) {
      case Ok(text) if (text != source): return true;
      default:
    }
    for (depPath => expected in buildingFileSnapshots) {
      switch Files.readText(depPath) {
        case Ok(text) if (text != expected): return true;
        default:
      }
    }
    return false;
  }

  /**
   * Atomically reload the site document and all referenced buildings from disk, reusing
   * `FastPreviewCache` entries for unchanged buildings and updating `BuildingState` in-place.
   * Leaves existing state untouched if the new site or any referenced building fails validation.
   */
  public function reloadExternal(diskSource:String, ?diskPath:String):Result<PreparedSiteScene, String> {
    if (closed) return Err("Site session is closed");
    final resolvedPath = diskPath ?? sourcePath;
    final loaded = loadState(diskSource, resolvedPath, buildingState.domains)?;
    final nextCheck = SiteCheck.forDocument(loaded.document);
    final composed = try composeScene(loaded.document, revision + 1, nextCheck, false)
      catch (e:Exception) {
        return Err(e.message);
      };
    final oldModels = liveModels;
    source = diskSource;
    sourcePath = resolvedPath;
    document = loaded.document;
    liveModels = Map();
    modelWarnings = composed.warnings;
    lastPreviewStats = composed.stats;
    referencedBuildingPaths = loaded.referencedPaths;
    buildingFileSnapshots = loaded.snapshots;
    revision++;
    prunePreviewCaches(composed.activeKeys);
    syncBuildingState();
    check = buildingState.siteCheck ?? nextCheck;
    budget = buildingState.siteBudget;
    budgetError = buildingState.siteBudgetError;
    disposeModels(oldModels);
    pruneBlueprintCache(liveModels);
    return Ok(composed.scene);
  }

  /** Build the combined 3D `SceneSurface` records and meshes for the current `SiteDocument`. */
  public function prepareScene():PreparedSiteScene {
    if (closed) throw Exception("Site session is closed");
    revision++;
    final composed = composeScene(document, revision, check, true);
    modelWarnings = composed.warnings;
    lastPreviewStats = composed.stats;
    prunePreviewCaches(composed.activeKeys);
    return composed.scene;
  }

  public function close():Void dispose();

  public function dispose():Void {
    if (closed) return;
    closed = true;
    disposeModels(liveModels);
    liveModels = Map();
    for (geom in previewGeometries) geom.clearFastPreviewCache();
    previewGeometries = Map();
    for (cache in previewCaches) cache.clear();
    previewCaches = Map();
    sharedBlueprintPreviews.clear();
    lastPreviewStats = null;
    if (ownsBlueprintCache) blueprintCache.dispose();
  }

  function prunePreviewCaches(activeKeys:Map<String, Bool>):Void {
    final stale:Array<String> = [];
    for (key in previewCaches.keys()) {
      if (!activeKeys.exists(key)) stale.push(key);
    }
    for (key in stale) {
      final geom = previewGeometries.get(key);
      geom?.clearFastPreviewCache();
      previewGeometries.remove(key);
      final cache = previewCaches.get(key);
      cache?.clear();
      previewCaches.remove(key);
    }
  }

  function pruneBlueprintCache(models:Map<String, LiveModel>):Void {
    if (!ownsBlueprintCache) return;
    final retained = Map<String, Bool>();
    for (live in models) {
      for (hash in live.activeBlueprintHashes()) retained.set(hash, true);
    }
    _ = blueprintCache.retainHashes(retained);
  }

  function syncBuildingState():Void {
    _ = buildingState.installSiteDocument(document, sourcePath);
  }

  static function loadState(source:String, sourcePath:Null<String>,
      domains:BuildingDomains):Result<{
        document:SiteDocument,
        referencedPaths:Array<String>,
        snapshots:Map<String, String>
      }, String> {
    final snapshots = Map<String, String>();
    final referencedPaths:Array<String> = [];
    function trackedRead(filePath:String):Result<String, String> {
      return switch Files.readText(filePath) {
        case Ok(content):
          final canon = canonicalOrRaw(filePath);
          if (!snapshots.exists(canon)) snapshots.set(canon, content);
          if (!referencedPaths.contains(canon)) referencedPaths.push(canon);
          Ok(content);
        case Err(error):
          Err('Cannot read $filePath: ${error.describe()}');
      };
    }

    final doc = try SiteDocument.loadText(source, trackedRead, sourcePath ?? "", domains);
    // Also record variant base layers if any placed building resolved via DocumentVariant.
    final baseDir = sourcePath == null || sourcePath == "" ? null : Path.of(sourcePath).parent();
    for (entry in doc.input.building) {
      final raw = entry.source.trim();
      if (raw == "") continue;
      final resolved = resolveRelative(baseDir, raw);
      switch DocumentVariant.load(resolved, trackedRead) {
        case Ok(variant) if (variant != null):
          for (layer in variant.layers) {
            final canon = canonicalOrRaw(layer.path);
            if (!snapshots.exists(canon)) snapshots.set(canon, layer.document.source);
            if (!referencedPaths.contains(canon)) referencedPaths.push(canon);
          }
        default:
      }
    }

    for (placed in doc.site.buildings) {
      if (doc.plans.get(placed.id) == null) {
        return Err('Missing plan for placed building #${placed.id}');
      }
    }
    return Ok({
      document: doc,
      referencedPaths: referencedPaths,
      snapshots: snapshots
    });
  }

  static function uniquePlanKey(doc:SiteDocument, index:Int, placed:PlacedBuilding):String {
    if (index < doc.input.building.length) {
      final raw = doc.input.building[index].source.trim();
      if (raw != "") return raw;
    }
    return placed.id;
  }

  function composeScene(doc:SiteDocument, rev:Int, siteCheck:SiteCheck, useExistingLiveFallback:Bool):{
    scene:PreparedSiteScene,
    warnings:Map<String, String>,
    activeKeys:Map<String, Bool>,
    stats:FastPreviewStats
  } {
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final warnings = Map<String, String>();
    final activeKeys = Map<String, Bool>();
    final site = doc.site;

    var totalEntries = 0;
    var manifoldEntries = 0;
    var analyticBoxEntries = 0;
    var occtFallbackEntries = 0;
    var cacheHits = 0;
    var totalTriangles = 0;

    // 1. Shared site terrain and staged earthworks (plus retaining walls if any).
    appendSiteTerrain(site, rev, records, meshes);

    // 2. Build local Manifold fast-preview geometry once per unique building source, reusing
    // per-building FastPreviewCache & GeometryData caches across placements and hot-reloads.
    final preparedByKey = Map<String, PreparedSiteScene>();
    for (i in 0...site.buildings.length) {
      final placed = site.buildings[i];
      final key = uniquePlanKey(doc, i, placed);
      activeKeys.set(key, true);
      final cachedLocal = preparedByKey.get(key);
      final local:PreparedSiteScene = if (cachedLocal != null) cachedLocal else {
        var cache = previewCaches.get(key);
        if (cache == null) {
          cache = sharedBlueprintPreviews.withSharedBlueprints();
          previewCaches.set(key, cache);
        }
        var geom = previewGeometries.get(key);
        if (geom == null) {
          geom = ArchitectureGeometry(workbenches, cache);
          previewGeometries.set(key, geom);
        }
        final plan = doc.plans.get(placed.id);
        final services = plan == null ? null : switch materia.arch.ServiceLayout.routes(plan) {
          case Ok(routes): routes.points.length == 0 ? null : routes;
          case Err(_): null;
        };
        final fallbackLive = useExistingLiveFallback ? liveModels.get(key) : null;
        final built:PreparedSiteScene = try {
          final res = geom.prepareFastPreview(placed.building, null, services, fallbackLive, 0, blueprintCache);
          totalEntries += res.stats.totalEntries;
          manifoldEntries += res.stats.manifoldEntries;
          analyticBoxEntries += res.stats.analyticBoxEntries;
          occtFallbackEntries += res.stats.occtFallbackEntries;
          cacheHits += res.stats.cacheHits;
          totalTriangles += res.stats.totalTriangles;
          {records: res.records, meshes: res.meshes};
        } catch (e:Exception) {
          warnings.set(key, e.message);
          {records: buildVolumetricBuildingRecords(placed.building), meshes: Map<String, GeometryData>()};
        };
        preparedByKey.set(key, built);
        for (meshKey => meshData in built.meshes) {
          meshes.set(siteMeshKey(key, meshKey), meshData);
        }
        built;
      };
      appendPlacedBuilding(placed, key, local.records, records);
    }

    // 3. Visual site overlay guides: parcel boundary, setback envelope, truck access corridors & building footprints.
    appendSiteGuides(doc, siteCheck, records);

    return {
      scene: {records: records, meshes: meshes},
      warnings: warnings,
      activeKeys: activeKeys,
      stats: FastPreviewStats(totalEntries, manifoldEntries, analyticBoxEntries, occtFallbackEntries,
        cacheHits, totalTriangles)
    };
  }

  /** Volumetric BIM massing fallback when fast-preview cannot materialize an individual building. */
  static function buildVolumetricBuildingRecords(building:materia.bim.core.Building):Array<SceneObjectData> {
    final out:Array<SceneObjectData> = [];
    function addBox(id:String, label:String, minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float,
        red:Float, green:Float, blue:Float):Void {
      final w = maxX - minX;
      final h = maxY - minY;
      final d = maxZ - minZ;
      if (w <= 1.0 || h <= 1.0 || d <= 1.0) return;
      out.push(CadSceneGeometry.staticRecordMm({
        id: "hxon:" + id,
        label: label,
        type: "rectangle",
        xMm: (minX + maxX) * 0.5,
        yMm: (minY + maxY) * 0.5,
        zMm: (minZ + maxZ) * 0.5,
        widthMm: w,
        heightMm: h,
        depthMm: d,
        red: red,
        green: green,
        blue: blue
      }));
    }
    final raft = building.raft;
    if (raft != null) {
      for (i in 0...raft.parts.length) {
        final b = raft.parts[i];
        addBox('${raft.id}:part-$i', "Raft foundation", b.west, b.south, b.bottom, b.east, b.north, b.top,
          0.58, 0.61, 0.64);
      }
    }
    final strip = building.foundation;
    if (strip != null) {
      for (i in 0...strip.boxes.length) {
        final b = strip.boxes[i];
        addBox('${strip.id}:box-$i', "Strip foundation", b.west, b.south, b.bottom, b.east, b.north, b.top,
          0.58, 0.61, 0.64);
      }
    }
    for (pad in building.pads) {
      for (i in 0...pad.parts.length) {
        final b = pad.parts[i];
        addBox('${pad.id}:part-$i', '${pad.column.label} pad footing', b.west, b.south, b.bottom, b.east, b.north,
          b.top, 0.58, 0.61, 0.64);
      }
    }
    for (c in building.columns) {
      addBox(c.id, c.label + " / column", c.x - c.width / 2.0, c.y - c.depth / 2.0, c.bottom, c.x + c.width / 2.0,
        c.y + c.depth / 2.0, c.bottom + c.height, 0.45, 0.52, 0.58);
    }
    for (b in building.beams) {
      addBox(b.spec.id, b.spec.label + " / beam", b.left, b.south, b.bottom, b.left + b.sizeX(), b.south + b.sizeY(),
        b.bottom + b.spec.depth, 0.36, 0.48, 0.56);
    }
    for (level in building.storeys) {
      for (space in level.spaces) {
        addBox(space.id, level.label + " / " + space.label + " floor", space.x, space.y, level.elevation - 150.0,
          space.x + space.width, space.y + space.depth, level.elevation, 0.72, 0.75, 0.77);
      }
      for (wall in level.walls) {
        final ext = wall.neighbor == "";
        addBox(wall.id, level.label + " / " + wall.label, wall.left(), wall.bottom(), level.elevation, wall.right(),
          wall.top(), level.elevation + level.height, ext ? 0.84 : 0.74, ext ? 0.83 : 0.78, ext ? 0.80 : 0.75);
        for (o in wall.openings) {
          final isWindow = o.kind == "window";
          final ox0 = wall.vertical ? wall.left() - 12.0 : wall.left() + o.along;
          final ox1 = wall.vertical ? wall.right() + 12.0 : wall.left() + o.along + o.width;
          final oy0 = wall.vertical ? wall.bottom() + o.along : wall.bottom() - 12.0;
          final oy1 = wall.vertical ? wall.bottom() + o.along + o.width : wall.top() + 12.0;
          addBox(o.id, level.label + " / " + o.label + " " + o.kind, ox0, oy0, level.elevation + o.sill, ox1, oy1,
            level.elevation + o.sill + o.height, isWindow ? 0.58 : 0.34, isWindow ? 0.78 : 0.39,
            isWindow ? 0.86 : 0.44);
        }
      }
    }
    for (r in building.roofs) {
      final thickness = Math.max(r.spec.thickness * 1.0, Math.max(120.0, r.rise * 0.5));
      addBox(r.spec.id, r.spec.label + " / roof", r.west, r.south, r.low, r.east, r.north, r.low + thickness,
        0.31, 0.35, 0.39);
    }
    return out;
  }

  static function appendSiteTerrain(site:Site, rev:Int, records:Array<SceneObjectData>,
      meshes:Map<String, GeometryData>):Void {
    final terrain = site.terrain;
    final work = site.earthworks;
    ArchitectureGeometry.appendTerrainRecords(terrain, work, {
      meshPrefix: 'site:$rev',
      terrainId: 'site:terrain:${terrain.id}',
      terrainLabel: work?.label() ?? "Site terrain",
      retainingId: 'site:terrain:${terrain.id}:retaining',
      retainingLabel: "Site retaining walls"
    }, records, meshes);
  }

  static function appendPlacedBuilding(placed:PlacedBuilding, key:String, localRecords:Array<SceneObjectData>,
      out:Array<SceneObjectData>):Void {
    final buildingTerrainId = placed.building.terrain?.id;
    final worldRot = Math.abs(placed.rotationDeg) > 1e-6 ? CadSceneGeometry.yawQuaternion(placed.rotationDeg) : null;
    final prefix = buildingObjectPrefix(placed.id);
    final labelPrefix = placed.displayLabel() + " · ";

    for (rec in localRecords) {
      if (buildingTerrainId != null
        && (rec.id == "hxon:" + buildingTerrainId || rec.id == "hxon:" + buildingTerrainId + ":derived:retaining")) {
        continue;
      }
      final worldPos = placed.toSite(rec.x / CadSceneGeometry.METRES_PER_MILLIMETRE,
        rec.y / CadSceneGeometry.METRES_PER_MILLIMETRE, rec.z / CadSceneGeometry.METRES_PER_MILLIMETRE);
      out.push(CadSceneGeometry.placedRecord(rec, {
        id: prefix + rec.id.removePrefix("hxon:"),
        label: labelPrefix + rec.label,
        worldXMm: worldPos.x,
        worldYMm: worldPos.y,
        worldZMm: worldPos.z,
        worldRotation: worldRot,
        meshSnapshot: rec.meshSnapshot == null ? null : siteMeshKey(key, rec.meshSnapshot)
      }));
    }
  }

  static function appendSiteGuides(doc:SiteDocument, check:SiteCheck, out:Array<SceneObjectData>):Void {
    final site = doc.site;
    final parcel = site.parcel;
    if (parcel != null) {
      // Lot boundary perimeter
      var edgeIdx = 0;
      for (edge in parcel.boundary.edges) {
        appendLineStrip(out, '${GUIDE_PREFIX}parcel:edge-$edgeIdx', 'Lot boundary ${edgeIdx + 1}', {
          axMm: edge.a.x,
          ayMm: edge.a.y,
          bxMm: edge.b.x,
          byMm: edge.b.y,
          zMm: surfaceElevationMm(site, edge.a.x, edge.a.y, edge.b.x, edge.b.y) + 80.0
        }, {
          widthM: 0.18,
          depthM: 0.08,
          red: 0.16,
          green: 0.24,
          blue: 0.34
        });
        edgeIdx++;
      }
      // Setback / buildable envelope perimeter
      final buildable = parcel.buildable;
      if (buildable != null) {
        var sbIdx = 0;
        for (edge in buildable.edges) {
          appendLineStrip(out, '${GUIDE_PREFIX}setback:edge-$sbIdx', 'Setback line ${sbIdx + 1}', {
            axMm: edge.a.x,
            ayMm: edge.a.y,
            bxMm: edge.b.x,
            byMm: edge.b.y,
            zMm: surfaceElevationMm(site, edge.a.x, edge.a.y, edge.b.x, edge.b.y) + 95.0
          }, {
            widthM: 0.12,
            depthM: 0.05,
            red: 0.14,
            green: 0.62,
            blue: 0.44
          });
          sbIdx++;
        }
      }
    }

    // Truck access corridors & turning aprons
    for (i in 0...doc.accessRoutes.length) {
      final route = doc.accessRoutes[i];
      final corridorCheck = i < check.accessChecks.length ? check.accessChecks[i] : null;
      final ok = corridorCheck == null || corridorCheck.compliant();
      final r = ok ? 0.34 : 0.82;
      final g = ok ? 0.44 : 0.26;
      final b = ok ? 0.54 : 0.22;
      for (j in 1...route.points.length) {
        final pa = route.points[j - 1];
        final pb = route.points[j];
        final zMm = surfaceElevationMm(site, pa.x, pa.y, pb.x, pb.y) + 60.0;
        appendLineStrip(out, '${GUIDE_PREFIX}access:${route.id}:seg-${j - 1}', '${route.label} segment $j',
          {axMm: pa.x, ayMm: pa.y, bxMm: pb.x, byMm: pb.y, zMm: zMm},
          {widthM: route.widthMm / 1000.0, depthM: 0.04, red: r, green: g, blue: b});
      }
      if (route.turningRadiusMm > 0) {
        final segments = 16;
        final radius = route.turningRadiusMm;
        for (s in 0...segments) {
          final a0 = (s / segments) * Math.PI * 2.0;
          final a1 = ((s + 1) / segments) * Math.PI * 2.0;
          final x0 = route.apronX + Math.cos(a0) * radius;
          final y0 = route.apronY + Math.sin(a0) * radius;
          final x1 = route.apronX + Math.cos(a1) * radius;
          final y1 = route.apronY + Math.sin(a1) * radius;
          final zMm = surfaceElevationMm(site, x0, y0, x1, y1) + 75.0;
          appendLineStrip(out, '${GUIDE_PREFIX}access:${route.id}:apron-$s', '${route.label} turning apron',
            {axMm: x0, ayMm: y0, bxMm: x1, byMm: y1, zMm: zMm},
            {widthM: 0.18, depthM: 0.05, red: r, green: g, blue: b});
        }
      }
    }

    // Building footprint outline guides (green when compliant & conflict-free, red on setback/conflict issue)
    for (placed in site.buildings) {
      final setback = site.setbackCheck(placed.id);
      final hasConflict = site.buildingConflicts.exists(c -> (c.buildingA == placed.id || c.buildingB == placed.id)
        && c.hasConflict());
      final ok = (setback == null || setback.compliant()) && !hasConflict;
      final r = ok ? 0.18 : 0.85;
      final g = ok ? 0.66 : 0.22;
      final b = ok ? 0.36 : 0.20;
      var ringIdx = 0;
      for (ring in placed.footprintPaths()) {
        if (ring.length < 3) continue;
        var prev = ring[ring.length - 1];
        var segIdx = 0;
        for (curr in ring) {
          appendLineStrip(out, '${GUIDE_PREFIX}footprint:${placed.id}:$ringIdx-$segIdx',
            '${placed.displayLabel()} footprint',
            {axMm: prev.x, ayMm: prev.y, bxMm: curr.x, byMm: curr.y, zMm: placed.elevation + 30.0},
            {widthM: 0.14, depthM: 0.05, red: r, green: g, blue: b});
          prev = curr;
          segIdx++;
        }
        ringIdx++;
      }
    }
  }

  static function appendLineStrip(out:Array<SceneObjectData>, id:String, label:String, segment:LineStripSegment,
      style:LineStripStyle):Void {
    final dx = segment.bxMm - segment.axMm;
    final dy = segment.byMm - segment.ayMm;
    final lenMm = Math.sqrt(dx * dx + dy * dy);
    if (lenMm < 1.0) return;
    final yawDeg = Math.atan2(dy, dx) * 180.0 / Math.PI;
    out.push(CadSceneGeometry.staticRecordMm({
      id: id,
      label: label,
      type: "rectangle",
      xMm: (segment.axMm + segment.bxMm) * 0.5,
      yMm: (segment.ayMm + segment.byMm) * 0.5,
      zMm: segment.zMm,
      widthMm: lenMm,
      heightMm: style.widthM / CadSceneGeometry.METRES_PER_MILLIMETRE,
      depthMm: style.depthM / CadSceneGeometry.METRES_PER_MILLIMETRE,
      red: style.red,
      green: style.green,
      blue: style.blue,
      rotation: Math.abs(yawDeg) > 1e-6 ? CadSceneGeometry.yawQuaternion(yawDeg) : null
    }));
  }

  static function surfaceElevationMm(site:Site, ax:Float, ay:Float, bx:Float, by:Float):Float {
    final midX = (ax + bx) / 2.0;
    final midY = (ay + by) / 2.0;
    final graded = site.earthworks?.sample(midX, midY)?.point?.z;
    if (graded != null) return graded;
    final zMid = site.terrain.elevationAt(midX, midY);
    if (zMid != null) return zMid;
    final za = site.terrain.elevationAt(ax, ay);
    final zb = site.terrain.elevationAt(bx, by);
    if (za != null && zb != null) return (za + zb) / 2.0;
    if (za != null) return za;
    if (zb != null) return zb;
    return site.terrain.low.z;
  }

  static function siteMeshKey(buildingKey:String, localKey:String):String
    return 'site:$buildingKey:$localKey';

  static function resolveRelative(baseDir:Null<Path>, raw:String):String {
    final target = Path.of(raw);
    if (baseDir == null || target.isAbsolute()) return target.toString();
    return baseDir.join(target).toString();
  }

  static function canonicalOrRaw(filePath:String):String {
    return switch Files.canonical(filePath) {
      case Ok(p): p.toString();
      case Err(_): filePath;
    };
  }

  static function disposeModels(models:Map<String, LiveModel>):Void {
    for (live in models) live.close();
  }
}
