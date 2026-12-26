package app;

import app.workbench.BuiltinWorkbenches;
import app.workbench.WorkbenchRegistry;
import bimkit.core.Site;
import bimkit.core.Site.PlacedBuilding;
import bimkit.geometry.LiveModel;
import cadkit.parametric.CompiledBlueprintCache;
import deliverykit.SiteBudget;
import deliverykit.SiteCheck;
import deliverykit.SiteDocument;
import nativekit.scene.GeometryData;
import projectkit.authoring.DocumentVariant;
import std.Exception;
import std.Observable;
import std.fs.Files;
import std.fs.Path;

typedef PreparedSiteScene = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
}

/**
 * Multi-building `Site` document session for Materia's desktop editor.
 *
 * Loads a root `Site` `.hxon` document via `deliverykit.SiteDocument` (resolving each building with
 * `FramingAuthoring.extension()`), runs live `SiteCheck` (setbacks, clearances, coverage, truck
 * access corridors, earthworks, drainage) and `SiteBudget`, composes all placed buildings and site
 * overlay guides into `EditorScene` at their exact `(x, y, z, yaw)` world transforms, and owns all
 * `LiveModel` OCCT handles so they dispose cleanly on reload and session close.
 */
class SiteSession implements Observable implements std.Disposable {
  public static inline final BUILDING_PREFIX = "site:building:";
  public static inline final GUIDE_PREFIX = "site:guide:";

  public private(set) var source:String;
  public private(set) var sourcePath:Null<String>;
  public private(set) var document:SiteDocument;
  public private(set) var check:SiteCheck;
  public private(set) var budget:Null<SiteBudget> = null;
  public private(set) var budgetError:Null<String> = null;
  public final delivery = new AecDeliveryState();
  public private(set) var revision:Int = 0;
  public private(set) var closed:Bool = false;
  public private(set) var referencedBuildingPaths:Array<String> = [];
  public private(set) var modelWarnings:Map<String, String> = new Map();

  @:unobservable var buildingFileSnapshots:Map<String, String> = new Map();
  @:unobservable var liveModels:Map<String, LiveModel> = new Map();
  @:unobservable public final blueprintCache:CompiledBlueprintCache = new CompiledBlueprintCache();
  @:unobservable final workbenches:WorkbenchRegistry = BuiltinWorkbenches.standard();

  public function new(source:String, ?sourcePath:String) {
    this.source = source;
    this.sourcePath = sourcePath;
    final loaded = switch loadState(source, sourcePath, blueprintCache) {
      case Ok(v): v;
      case Err(reason):
        blueprintCache.dispose();
        throw new Exception('Could not load the site: $reason');
    };
    document = loaded.document;
    liveModels = loaded.models;
    modelWarnings = loaded.warnings;
    referencedBuildingPaths = loaded.referencedPaths;
    buildingFileSnapshots = loaded.snapshots;
    _ = delivery.installSiteDocument(document, sourcePath);
    check = delivery.siteCheck ?? SiteCheck.forDocument(document);
    budget = delivery.siteBudget;
    budgetError = delivery.siteBudgetError;
    pruneBlueprintCache(liveModels);
  }

  /** Number of unique compiled building `LiveModel` handles owned by this session. */
  public function liveModelCount():Int {
    var count = 0;
    for (_ in liveModels.keys()) count++;
    return count;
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
   * Atomically reload the site document and all referenced buildings from disk, swapping OCCT
   * `LiveModel` handles and updating `AecDeliveryState` in-place. Leaves existing state untouched
   * if the new site or any referenced building fails validation.
   */
  public function reloadExternal(diskSource:String, ?diskPath:String):Result<PreparedSiteScene, String> {
    if (closed) return Err("Site session is closed");
    final resolvedPath = diskPath ?? sourcePath;
    final loaded = switch loadState(diskSource, resolvedPath, blueprintCache) {
      case Ok(v): v;
      case Err(reason):
        pruneBlueprintCache(liveModels);
        return Err(reason);
    };
    final prepared = try composeScene(loaded.document, loaded.models, revision + 1, workbenches)
      catch (e:Exception) {
        disposeModels(loaded.models);
        pruneBlueprintCache(liveModels);
        return Err(e.message);
      };
    final oldModels = liveModels;
    source = diskSource;
    sourcePath = resolvedPath;
    document = loaded.document;
    liveModels = loaded.models;
    modelWarnings = loaded.warnings;
    referencedBuildingPaths = loaded.referencedPaths;
    buildingFileSnapshots = loaded.snapshots;
    revision++;
    syncDelivery();
    check = delivery.siteCheck ?? SiteCheck.forDocument(document);
    budget = delivery.siteBudget;
    budgetError = delivery.siteBudgetError;
    disposeModels(oldModels);
    pruneBlueprintCache(liveModels);
    return Ok(prepared);
  }

  /** Build the combined 3D `EditorScene` records and meshes for the current `SiteDocument`. */
  public function prepareScene():PreparedSiteScene {
    revision++;
    return composeScene(document, liveModels, revision, workbenches);
  }

  public function close():Void dispose();

  public function dispose():Void {
    if (closed) return;
    closed = true;
    disposeModels(liveModels);
    liveModels = new Map();
    blueprintCache.dispose();
  }

  function pruneBlueprintCache(models:Map<String, LiveModel>):Void {
    final retained = new Map<String, Bool>();
    for (live in models) {
      for (hash in live.activeBlueprintHashes()) retained.set(hash, true);
    }
    _ = blueprintCache.retainHashes(retained);
  }

  function syncDelivery():Void {
    _ = delivery.installSiteDocument(document, sourcePath);
  }

  static function loadState(source:String, sourcePath:Null<String>,
      blueprintCache:CompiledBlueprintCache):Result<{
        document:SiteDocument,
        models:Map<String, LiveModel>,
        warnings:Map<String, String>,
        referencedPaths:Array<String>,
        snapshots:Map<String, String>
      }, String> {
    final snapshots = new Map<String, String>();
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

    final doc = try SiteDocument.loadText(source, trackedRead, sourcePath ?? "");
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

    final models = new Map<String, LiveModel>();
    final warnings = new Map<String, String>();
    for (i in 0...doc.site.buildings.length) {
      final placed = doc.site.buildings[i];
      final plan = doc.plans.get(placed.id);
      if (plan == null) {
        disposeModels(models);
        return Err('Missing plan for placed building #${placed.id}');
      }
      final key = uniquePlanKey(doc, i, placed);
      if (!models.exists(key) && !warnings.exists(key)) {
        try {
          models.set(key, new LiveModel(plan.building, blueprintCache));
        } catch (e:Exception) {
          // If an individual building exceeds an OCCT blueprint input bound (e.g. high-bay clerestory
          // windows), keep the site open and render its validated volumetric BIM geometry instead.
          warnings.set(key, e.message);
        }
      }
    }
    return Ok({
      document: doc,
      models: models,
      warnings: warnings,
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

  static function composeScene(doc:SiteDocument, models:Map<String, LiveModel>, rev:Int,
      workbenches:WorkbenchRegistry):PreparedSiteScene {
    final records:Array<SceneObjectData> = [];
    final meshes = new Map<String, GeometryData>();
    final site = doc.site;

    // 1. Shared site terrain and staged earthworks (plus retaining walls if any).
    appendSiteTerrain(site, rev, records, meshes);

    // 2. Build local geometry once per unique building source, then instance at each placement's (x, y, z, yaw).
    final preparedByKey = new Map<String, {records:Array<SceneObjectData>, meshes:Map<String, GeometryData>}>();
    for (i in 0...site.buildings.length) {
      final placed = site.buildings[i];
      final key = uniquePlanKey(doc, i, placed);
      var local = preparedByKey.get(key);
      if (local == null) {
        final live = models.get(key);
        if (live != null) {
          final geom = new ArchitectureGeometry(workbenches);
          final plan = doc.plans.get(placed.id);
          final services = plan == null ? null : switch archkit.ServiceLayout.routes(plan) {
            case Ok(routes): routes.points.length == 0 ? null : routes;
            case Err(_): null;
          };
          local = geom.prepare(live, placed.building, null, services);
        } else {
          local = {records: buildVolumetricBuildingRecords(placed.building), meshes: new Map<String, GeometryData>()};
        }
        preparedByKey.set(key, local);
        for (meshKey => meshData in local.meshes) {
          meshes.set(siteMeshKey(rev, key, meshKey), meshData);
        }
      }
      appendPlacedBuilding(placed, key, local.records, rev, records);
    }

    // 3. Visual site overlay guides: parcel boundary, setback envelope, truck access corridors & building footprints.
    final check = SiteCheck.forDocument(doc);
    appendSiteGuides(doc, check, records);

    return {records: records, meshes: meshes};
  }

  /** Volumetric BIM massing fallback when OCCT `LiveModel` cannot materialize an individual building. */
  static function buildVolumetricBuildingRecords(building:bimkit.core.Building):Array<SceneObjectData> {
    final out:Array<SceneObjectData> = [];
    function addBox(id:String, label:String, minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float,
        red:Float, green:Float, blue:Float):Void {
      final w = maxX - minX, h = maxY - minY, d = maxZ - minZ;
      if (w <= 1.0 || h <= 1.0 || d <= 1.0) return;
      out.push(new SceneObjectData {
        id = "hxon:" + id,
        label,
        type = "rectangle",
        x = (minX + maxX) / 2000.0,
        y = (minY + maxY) / 2000.0,
        z = (minZ + maxZ) / 2000.0,
        width = w / 1000.0,
        height = h / 1000.0,
        depth = d / 1000.0,
        red,
        green,
        blue,
        visible = true,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      });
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
    final soil = work?.soil;
    if (soil == null || soil.faces.length > 0) {
      final item = ArchitectureGeometry.buildTerrainMesh('site:$rev:terrain', terrain, work, false);
      meshes.set(item.key, item.mesh);
      records.push(new SceneObjectData {
        id = 'site:terrain:${terrain.id}',
        label = work?.label() ?? "Site terrain",
        type = "cad-preview",
        meshSnapshot = item.key,
        x = item.center[0] / 1000.0,
        y = item.center[1] / 1000.0,
        z = item.center[2] / 1000.0,
        width = item.size[0],
        height = item.size[1],
        depth = item.size[2],
        red = 0.51,
        green = 0.64,
        blue = 0.39,
        visible = true,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      });
    }
    if (work != null && work.wallFaces.length > 0) {
      final wall = ArchitectureGeometry.buildTerrainMesh('site:$rev:retaining', terrain, work, true);
      meshes.set(wall.key, wall.mesh);
      records.push(new SceneObjectData {
        id = 'site:terrain:${terrain.id}:retaining',
        label = "Site retaining walls",
        type = "cad-preview",
        meshSnapshot = wall.key,
        x = wall.center[0] / 1000.0,
        y = wall.center[1] / 1000.0,
        z = wall.center[2] / 1000.0,
        width = wall.size[0],
        height = wall.size[1],
        depth = wall.size[2],
        red = 0.41,
        green = 0.46,
        blue = 0.53,
        visible = true,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      });
    }
  }

  static function appendPlacedBuilding(placed:PlacedBuilding, key:String, localRecords:Array<SceneObjectData>, rev:Int,
      out:Array<SceneObjectData>):Void {
    final buildingTerrainId = placed.building.terrain?.id;
    final yaw = yawQuaternion(placed.rotationDeg);
    final hasYaw = Math.abs(placed.rotationDeg) > 1e-6;
    final prefix = buildingObjectPrefix(placed.id);
    final labelPrefix = placed.displayLabel() + " · ";

    for (rec in localRecords) {
      if (buildingTerrainId != null
        && (rec.id == "hxon:" + buildingTerrainId || rec.id == "hxon:" + buildingTerrainId + ":derived:retaining")) {
        continue;
      }
      final worldPos = placed.toSite(rec.x * 1000.0, rec.y * 1000.0, rec.z * 1000.0);
      final combinedRotation = if (rec.rotation != null && hasYaw) multiplyQuat(yaw, rec.rotation)
        else if (rec.rotation != null) rec.rotation.copy()
        else if (hasYaw) yaw.copy()
        else null;
      final copy = new SceneObjectData {
        id = prefix + rec.id.removePrefix("hxon:"),
        label = labelPrefix + rec.label,
        type = rec.type,
        x = worldPos.x / 1000.0,
        y = worldPos.y / 1000.0,
        z = worldPos.z / 1000.0,
        width = rec.width,
        height = rec.height,
        depth = rec.depth,
        collisionEnabled = false,
        dynamicBody = false,
        mass = 0.0,
        red = rec.red,
        green = rec.green,
        blue = rec.blue,
        appearance = rec.appearance,
        materialId = rec.materialId,
        visible = rec.visible,
        rotation = combinedRotation,
        meshSnapshot = rec.meshSnapshot == null ? null : siteMeshKey(rev, key, rec.meshSnapshot)
      };
      out.push(copy);
    }
  }

  static function appendSiteGuides(doc:SiteDocument, check:SiteCheck, out:Array<SceneObjectData>):Void {
    final site = doc.site;
    final parcel = site.parcel;
    if (parcel != null) {
      // Lot boundary perimeter
      var edgeIdx = 0;
      for (edge in parcel.boundary.edges) {
        appendLineStrip(out, '${GUIDE_PREFIX}parcel:edge-$edgeIdx', 'Lot boundary ${edgeIdx + 1}',
          edge.a.x, edge.a.y, edge.b.x, edge.b.y,
          surfaceElevationMm(site, edge.a.x, edge.a.y, edge.b.x, edge.b.y) + 80.0,
          0.18, 0.08, 0.16, 0.24, 0.34);
        edgeIdx++;
      }
      // Setback / buildable envelope perimeter
      final buildable = parcel.buildable;
      if (buildable != null) {
        var sbIdx = 0;
        for (edge in buildable.edges) {
          appendLineStrip(out, '${GUIDE_PREFIX}setback:edge-$sbIdx', 'Setback line ${sbIdx + 1}',
            edge.a.x, edge.a.y, edge.b.x, edge.b.y,
            surfaceElevationMm(site, edge.a.x, edge.a.y, edge.b.x, edge.b.y) + 95.0,
            0.12, 0.05, 0.14, 0.62, 0.44);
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
        final pa = route.points[j - 1], pb = route.points[j];
        final zMm = surfaceElevationMm(site, pa.x, pa.y, pb.x, pb.y) + 60.0;
        appendLineStrip(out, '${GUIDE_PREFIX}access:${route.id}:seg-${j - 1}', '${route.label} segment $j',
          pa.x, pa.y, pb.x, pb.y, zMm, route.widthMm / 1000.0, 0.04, r, g, b);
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
            x0, y0, x1, y1, zMm, 0.18, 0.05, r, g, b);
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
            '${placed.displayLabel()} footprint', prev.x, prev.y, curr.x, curr.y, placed.elevation + 30.0,
            0.14, 0.05, r, g, b);
          prev = curr;
          segIdx++;
        }
        ringIdx++;
      }
    }
  }

  static function appendLineStrip(out:Array<SceneObjectData>, id:String, label:String, axMm:Float, ayMm:Float,
      bxMm:Float, byMm:Float, zMm:Float, stripWidthM:Float, stripDepthM:Float, red:Float, green:Float,
      blue:Float):Void {
    final dx = bxMm - axMm;
    final dy = byMm - ayMm;
    final lenMm = Math.sqrt(dx * dx + dy * dy);
    if (lenMm < 1.0) return;
    final yawDeg = Math.atan2(dy, dx) * 180.0 / Math.PI;
    out.push(new SceneObjectData {
      id,
      label,
      type = "rectangle",
      x = (axMm + bxMm) / 2000.0,
      y = (ayMm + byMm) / 2000.0,
      z = zMm / 1000.0,
      width = lenMm / 1000.0,
      height = stripWidthM,
      depth = stripDepthM,
      red,
      green,
      blue,
      visible = true,
      mass = 0.0,
      dynamicBody = false,
      collisionEnabled = false,
      rotation = Math.abs(yawDeg) > 1e-6 ? yawQuaternion(yawDeg) : null
    });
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

  static function siteMeshKey(rev:Int, buildingKey:String, localKey:String):String
    return 'site:$rev:$buildingKey:$localKey';

  static function yawQuaternion(degrees:Float):Array<Float> {
    final half = (degrees * Math.PI / 180.0) * 0.5;
    return [0.0, 0.0, Math.sin(half), Math.cos(half)];
  }

  static function multiplyQuat(a:Array<Float>, b:Array<Float>):Array<Float> {
    final ax = a[0], ay = a[1], az = a[2], aw = a[3];
    final bx = b[0], by = b[1], bz = b[2], bw = b[3];
    return [
      aw * bx + ax * bw + ay * bz - az * by,
      aw * by - ax * bz + ay * bw + az * bx,
      aw * bz + ax * by - ay * bx + az * bw,
      aw * bw - ax * bx - ay * by - az * bz
    ];
  }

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
