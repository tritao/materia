package materia.building;

import geokit.SurveyFrame;
import materia.arch.Plan;
import materia.arch.Survey;
import materia.bim.core.Site;
import materia.bim.core.Site.PlacedBuilding;
import materia.bim.core.Site.SiteBenchmark;
import materia.terrain.ChannelCut.ChannelProfile;
import materia.terrain.Drainage.DrainSpec;
import materia.terrain.Grading;
import materia.terrain.Grading.Platform;
import materia.terrain.Grading.WallBaseSpec;
import materia.terrain.Parcel;
import materia.terrain.Terrain;
import materia.terrain.Terrain.SurveyPoint;
import materia.terrain.Terrain.Vertex;
import std.document.Block as DocumentBlock;
import std.document.DocumentVariant;
import std.expression.Context;
import std.fs.Files;
import std.fs.Path;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Quantity as QuantityValue;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;
import std.thread.Once;

struct SiteOriginInput {
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final easting:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final northing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final datum:QuantityValue;
  public final gridAngle:Float = 0;
}

struct SiteSurveyPointInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final easting:QuantityValue;
  @:Quantity("length")
  public final northing:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
  public final code:String = "";
}

struct SiteBenchmarkInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final easting:QuantityValue;
  @:Quantity("length")
  public final northing:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
}

struct SiteParcelCornerInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final setback:QuantityValue;
}

struct SiteParcelInput {
  public final header:BlockHeader;
  public final corner:Array<SiteParcelCornerInput>;
}

struct SitePlatformInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final elevation:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final width:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final depth:QuantityValue;
  public final rings:String = "";
  public final slopeX:Float = 0;
  public final slopeY:Float = 0;
  @:Choice("vertical,batter,retained")
  public final edge:String = "vertical";
  public final batter:Float = 2;
  @:Quantity("length")
  @:Default("200mm")
  public final wallThickness:QuantityValue;
  public final wallBase:Bool = false;
  @:Quantity("length")
  @:Default("250mm")
  public final wallBaseThickness:QuantityValue;
  @:Quantity("length")
  @:Default("250mm")
  public final wallToe:QuantityValue;
  @:Quantity("length")
  @:Default("500mm")
  public final wallHeel:QuantityValue;
  public final pitBatter:Float = 0;
}

struct SiteChannelInput {
  public final header:BlockHeader;
  @:Reference("surveyPoint")
  public final points:Array<String>;
  @:Quantity("length")
  public final width:Null<QuantityValue>;
  @:Quantity("length")
  public final depth:Null<QuantityValue>;
  public final batter:Null<Float>;
}

struct SiteOutletInput {
  public final header:BlockHeader;
  @:Reference("surveyPoint")
  public final point:String;
}

struct SiteTerrainInput {
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("500mm")
  public final interval:QuantityValue;
  public final crs:String = "";
  public final faces:String = "";
  public final siteBoundary:String = "";
  public final breaklines:String = "";
  public final surveyExclusions:String = "";
  public final showRunoff:Bool = false;
  @:Quantity("length")
  public final channelWidth:Null<QuantityValue>;
  @:Quantity("length")
  public final channelDepth:Null<QuantityValue>;
  public final channelBatter:Float = 0;
  public final origin:Array<SiteOriginInput>;
  public final surveyPoint:Array<SiteSurveyPointInput>;
  public final benchmark:Array<SiteBenchmarkInput>;
  public final parcel:Array<SiteParcelInput>;
  public final platform:Array<SitePlatformInput>;
  public final channel:Array<SiteChannelInput>;
  public final outlet:Array<SiteOutletInput>;
}

struct SiteBuildingInput {
  public final header:BlockHeader;
  @:Doc("Path to a building or variant .hxon file, resolved relative to the site document.")
  public final source:String;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final elevation:QuantityValue;
  @:Doc("Counterclockwise rotation in degrees.")
  public final rotation:Float = 0;
  public final label:String = "";
  @:Quantity("length")
  public final excavationClearance:Null<QuantityValue>;
}

struct SiteAccessPointInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
}

struct SiteAccessInput {
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("4000mm")
  @:Doc("Clear driveable corridor width along the truck access centreline.")
  public final width:QuantityValue;
  @:Quantity("length")
  @:Default("3500mm")
  @:Doc("Minimum permissible clear corridor width for truck access.")
  public final minWidth:QuantityValue;
  @:Quantity("length")
  @:Default("9000mm")
  @:Doc("Required clear turning apron radius at the loading zone terminus.")
  public final turningRadius:QuantityValue;
  @:Doc("Optional placed building ID served by this access route.")
  public final target:String = "";
  @:Quantity("length")
  @:Doc("Optional explicit turning apron centre X coordinate (defaults to last route point).")
  public final apronX:Null<QuantityValue>;
  @:Quantity("length")
  @:Doc("Optional explicit turning apron centre Y coordinate (defaults to last route point).")
  public final apronY:Null<QuantityValue>;
  @:Doc("Optional semicolon-separated x,y waypoints in metres (or explicit mm/m units) when point child blocks are omitted.")
  public final path:String = "";
  public final point:Array<SiteAccessPointInput>;
}

@:Block("Site")
struct SiteInput {
  public final header:BlockHeader;
  public final label:String = "";
  public final title:String = "";
  @:Quantity("length")
  @:Doc("Default working clearance around building foundations when a building does not override it.")
  public final excavationClearance:Null<QuantityValue>;
  @:Choice("excavation,finished")
  public final earthworkStage:String = "excavation";
  @:Quantity("length")
  @:Default("0mm")
  @:Doc("Minimum clear horizontal separation between placed building footprints.")
  public final minBuildingSeparation:QuantityValue;
  public final terrain:Array<SiteTerrainInput>;
  public final building:Array<SiteBuildingInput>;
  public final access:Array<SiteAccessInput>;
}

/** One centreline waypoint along a site vehicle/truck access drive (mm in site coordinates). */
struct SiteAccessPoint {
  public final id:String;
  public final label:String;
  public final x:Float;
  public final y:Float;
}

/** Authored vehicle/truck access corridor and turning apron in site coordinates (mm). */
struct SiteAccessRoute {
  public final id:String;
  public final label:String;
  public final widthMm:Float;
  public final minWidthMm:Float;
  public final turningRadiusMm:Float;
  public final targetBuildingId:String;
  public final apronX:Float;
  public final apronY:Float;
  public final points:Array<SiteAccessPoint>;
}

/** Authored multi-building site document resolved into a validated materia.bim.core.Site. */
class SiteDocument {
  static final contract = Once<Schema>();

  function new(public final site:Site, public final input:SiteInput, public final sourcePath:String,
      public final plans:Map<String, Plan>,
      public final accessRoutes:Array<SiteAccessRoute>,
      public final domains:BuildingDomains) {}

  public static function schema():Result<Schema, String>
    return contract.getOrTry(() -> Schema.fromStruct(typeInfo<SiteInput>(), "Site"));

  /** Load a site HXON document from disk, resolving relative building paths beside it. */
  public static function load(path:String, ?domains:BuildingDomains):Result<SiteDocument, String> {
    final source = try readFile(path);
    return loadText(source, readFile, path, domains);
  }

  /** Load a site HXON document from text, resolving referenced building files through `loader`. */
  public static function loadText(source:String, loader:(String) -> Result<String, String>,
      sourcePath:String = "", ?domains:BuildingDomains):Result<SiteDocument, String> {
    final resolvedDomains = domains ?? BuildingDomains();
    final docSchema = try schema();
    final bound = try Hxon.bind<SiteInput>(source, docSchema, units(), blockPath);
    final input = bound.value;
    final siteId = blockId(input.header, "site");
    final siteLabel = resolveSiteLabel(input, siteId);

    if (input.terrain.length != 1) {
      return Err(input.terrain.length == 0 ? 'Site #$siteId requires a terrain block'
        : 'Site #$siteId supports only one terrain block');
    }
    final terrainInput = input.terrain[0];
    if (terrainInput.origin.length > 1) return Err("Terrain supports at most one origin block");
    if (terrainInput.parcel.length > 1) return Err("Terrain supports at most one parcel block");

    final terrain = try buildTerrain(terrainInput);
    final benchmarks = try buildBenchmarks(terrainInput);
    final platforms = try buildPlatforms(terrainInput);
    final drains = try buildDrainage(terrainInput);

    if (input.building.length == 0) return Err('Site #$siteId requires at least one building block');
    final baseDir = sourcePath == "" ? null : Path.of(sourcePath).parent();
    final textCache:Map<String, String> = [];
    final planCache:Map<String, Plan> = [];
    final plans:Map<String, Plan> = [];
    final placed:Array<PlacedBuilding> = [];

    function cachedRead(filePath:String):Result<String, String> {
      final cached = textCache.get(filePath);
      if (cached != null) return Ok(cached);
      final text = try loader(filePath);
      textCache.set(filePath, text);
      return Ok(text);
    }

    for (i in 0...input.building.length) {
      final entry = input.building[i];
      final id = blockId(entry.header, 'building-${i + 1}');
      final rawSource = entry.source.trim();
      if (rawSource == "") return Err('Building #$id requires a source path');
      final resolvedPath = resolveSourcePath(baseDir, rawSource);
      final plan = planCache.get(resolvedPath);
      final resolvedPlan:Plan = if (plan != null) {
        plan;
      } else {
        final variant = try DocumentVariant.load(resolvedPath, cachedRead)
          .mapErr(error -> 'Building #$id ($rawSource): $error');
        final loaded = if (variant != null) {
          try Plan.load(variant.source, resolvedDomains.framing,
            resolvedDomains.extensions()).mapErr(error -> 'Building #$id ($rawSource): $error');
        } else {
          final buildingText = try cachedRead(resolvedPath).mapErr(error -> 'Building #$id ($rawSource): $error');
          try Plan.loadWithImports(buildingText, importPath -> cachedRead(importPath), resolvedPath,
            resolvedDomains.framing, resolvedDomains.extensions())
            .mapErr(error -> 'Building #$id ($rawSource): $error');
        };
        planCache.set(resolvedPath, loaded);
        loaded;
      };
      plans.set(id, resolvedPlan);
      final label = resolveBuildingLabel(entry);
      final clearance = entry.excavationClearance?.amount;
      placed.push(PlacedBuilding(id, resolvedPlan.building, entry.x.amount, entry.y.amount, entry.elevation.amount,
        entry.rotation, label, clearance));
    }

    final defaultClearance = input.excavationClearance?.amount;
    final site = try Site.create(siteId, siteLabel, terrain, placed, {
      benchmarks: benchmarks,
      platforms: platforms,
      defaultClearance: defaultClearance,
      earthworkStage: input.earthworkStage,
      drains: drains,
      minBuildingSeparationMm: input.minBuildingSeparation.amount
    });
    final accessRoutes = try buildAccessRoutes(input, plans);
    return Ok(SiteDocument(site, input, sourcePath, plans, accessRoutes, resolvedDomains));
  }

  static function buildAccessRoutes(input:SiteInput, plans:Map<String, Plan>):Result<Array<SiteAccessRoute>, String> {
    final routes:Array<SiteAccessRoute> = [];
    final seenIds:Map<String, Bool> = [];
    for (i in 0...input.access.length) {
      final entry = input.access[i];
      final id = blockId(entry.header, 'access-${i + 1}');
      if (seenIds.exists(id)) return Err('Duplicate access route ID #$id');
      seenIds.set(id, true);
      final labelRaw = headerLabel(entry.header);
      final label = labelRaw == "" ? id : labelRaw;
      final widthMm = entry.width.amount;
      final minWidthMm = entry.minWidth.amount;
      final turningRadiusMm = entry.turningRadius.amount;
      if (!widthMm.isFinite() || widthMm <= 0) return Err('Access route #$id requires positive width');
      if (!minWidthMm.isFinite() || minWidthMm <= 0) return Err('Access route #$id requires positive minWidth');
      if (!turningRadiusMm.isFinite() || turningRadiusMm < 0)
        return Err('Access route #$id turningRadius cannot be negative');

      final target = entry.target.trim();
      if (target != "" && !plans.exists(target))
        return Err('Access route #$id references unknown target building #$target');

      final points:Array<SiteAccessPoint> = [];
      if (entry.point.length > 0) {
        for (j in 0...entry.point.length) {
          final pt = entry.point[j];
          final ptId = blockId(pt.header, '$id-pt-${j + 1}');
          final ptLabel = headerLabel(pt.header);
          final x = pt.x.amount;
          final y = pt.y.amount;
          if (!x.isFinite() || !y.isFinite()) return Err('Invalid coordinates on access point #$ptId');
          points.push(SiteAccessPoint(ptId, ptLabel == "" ? ptId : ptLabel, x, y));
        }
      } else if (entry.path.trim() != "") {
        final parsed = try parsePathPoints(id, entry.path);
        for (pt in parsed) points.push(pt);
      }

      if (points.length < 2)
        return Err('Access route #$id requires at least two waypoints via point blocks or path');
      final last = points[points.length - 1];
      final apronX = entry.apronX?.amount ?? last.x;
      final apronY = entry.apronY?.amount ?? last.y;
      if (!apronX.isFinite() || !apronY.isFinite())
        return Err('Invalid apron coordinates on access route #$id');
      routes.push(SiteAccessRoute(id, label, widthMm, minWidthMm, turningRadiusMm, target, apronX, apronY,
        points));
    }
    return Ok(routes);
  }

  static function parsePathPoints(routeId:String, text:String):Result<Array<SiteAccessPoint>, String> {
    final result:Array<SiteAccessPoint> = [];
    final tokens = text.split(";");
    var idx = 0;
    for (raw in tokens) {
      final clean = raw.trim();
      if (clean == "") continue;
      final coords = clean.split(",");
      if (coords.length != 2)
        return Err('Access route #$routeId path segment "$clean" must be "x,y"');
      final x = try parseCoordMm(coords[0], routeId);
      final y = try parseCoordMm(coords[1], routeId);
      idx++;
      result.push(SiteAccessPoint('$routeId-pt-$idx', 'Point $idx', x, y));
    }
    return Ok(result);
  }

  static function parseCoordMm(raw:String, routeId:String):Result<Float, String> {
    final s = raw.trim();
    final factor = if (s.endsWith("mm")) 1.0 else if (s.endsWith("cm")) 10.0 else 1000.0;
    final numText = if (s.endsWith("mm")) s.removeSuffix("mm")
      else if (s.endsWith("cm")) s.removeSuffix("cm")
      else if (s.endsWith("m")) s.removeSuffix("m")
      else s;
    final parsed = try Float.parse(numText.trim())
      .mapErr(error -> 'Invalid coordinate "$raw" on access route #$routeId: $error');
    if (!parsed.isFinite()) return Err('Non-finite coordinate "$raw" on access route #$routeId');
    return Ok(parsed * factor);
  }

  static function buildTerrain(input:SiteTerrainInput):Result<Terrain, String> {
    final terrainId = blockId(input.header, "terrain");
    final frame = input.origin.length == 0 ? SurveyFrame(0, 0, 0, 0) : {final o = input.origin[0];
    SurveyFrame(o.easting.amount, o.northing.amount, o.datum.amount, o.gridAngle);
    };
    final points:Array<SurveyPoint> = [];
    for (i in 0...input.surveyPoint.length) {
      final p = input.surveyPoint[i];
      final id = blockId(p.header, 'sp-${i + 1}');
      final label = headerLabel(p.header);
      points.push(SurveyPoint(id, label, p.easting.amount, p.northing.amount, p.elevation.amount));
    }
    final parcel = input.parcel.length == 0 ? null : try buildParcel(input.parcel[0]);
    return Terrain.create(terrainId, frame, points, input.interval.amount, {
      connectivity: input.faces,
      boundary: input.siteBoundary,
      breaklines: input.breaklines,
      parcel: parcel,
      exclusions: input.surveyExclusions
    });
  }

  static function buildParcel(input:SiteParcelInput):Result<Parcel, String> {
    final vertices:Array<Vertex> = [];
    final setbacks:Array<Float> = [];
    for (corner in input.corner) {
      vertices.push(Vertex(corner.x.amount, corner.y.amount, 0));
      setbacks.push(corner.setback.amount);
    }
    return Parcel.create(vertices, setbacks);
  }

  static function buildBenchmarks(input:SiteTerrainInput):Result<Array<SiteBenchmark>, String> {
    final benchmarks:Array<SiteBenchmark> = [];
    for (i in 0...input.benchmark.length) {
      final bm = input.benchmark[i];
      final id = blockId(bm.header, 'bm-${i + 1}');
      final label = headerLabel(bm.header);
      benchmarks.push(SiteBenchmark(id, label == "" ? id : label, bm.easting.amount, bm.northing.amount,
        bm.elevation.amount));
    }
    return Ok(benchmarks);
  }

  static function buildPlatforms(input:SiteTerrainInput):Result<Array<Platform>, String> {
    final platforms:Array<Platform> = [];
    for (i in 0...input.platform.length) {
      final p = input.platform[i];
      final id = blockId(p.header, 'platform-${i + 1}');
      final base = p.wallBase ? WallBaseSpec(p.wallBaseThickness.amount, p.wallToe.amount,
        p.wallHeel.amount) : null;
      final shape = p.rings.trim() == "" ? null : try Survey.footprint(p.rings);
      if (shape == null && (p.width.amount <= 0 || p.depth.amount <= 0))
        return Err('Platform #$id requires positive width and depth, or polygon rings');
      final spec = Grading(true, p.x.amount, p.y.amount, p.width.amount, p.depth.amount, p.slopeX, p.slopeY,
        p.edge, p.batter, p.wallThickness.amount, p.pitBatter, shape, base);
      _ = try spec.validate();
      platforms.push(Platform(id, p.elevation.amount, spec));
    }
    return Ok(platforms);
  }

  static function buildDrainage(input:SiteTerrainInput):Result<Null<DrainSpec>, String> {
    final hasOutlets = input.outlet.length > 0;
    final hasChannels = input.channel.length > 0;
    if (!input.showRunoff && !hasOutlets && !hasChannels) return Ok(null);

    final outletIds = [for (o in input.outlet) o.point];
    final channelPaths:Array<String> = [];
    var profile:Null<ChannelProfile> = null;
    if (input.channelWidth != null || input.channelDepth != null) {
      final w = input.channelWidth;
      final d = input.channelDepth;
      if (w == null || d == null) return Err("Terrain channel profile requires both channelWidth and channelDepth");
      profile = ChannelProfile(w.amount, d.amount, input.channelBatter);
    }

    for (i in 0...input.channel.length) {
      final ch = input.channel[i];
      final id = blockId(ch.header, 'channel-${i + 1}');
      if (ch.points.length < 2) return Err('Channel #$id requires at least two survey points');
      channelPaths.push(ch.points.join(" "));
      if (ch.width != null || ch.depth != null || ch.batter != null) {
        final w = ch.width ?? input.channelWidth;
        final d = ch.depth ?? input.channelDepth;
        if (w == null || d == null) return Err('Channel #$id requires both width and depth to cut a profile');
        final candidate = ChannelProfile(w.amount, d.amount, ch.batter ?? input.channelBatter);
        if (profile != null
          && (profile.width != candidate.width || profile.depth != candidate.depth
          || profile.batter != candidate.batter)) {
          return Err('Channel #$id profile differs from earlier channel profile');
        }
        profile = candidate;
      }
    }
    return Ok(DrainSpec(outletIds.join(" "), channelPaths.join("; "), profile, true));
  }

  static function resolveSourcePath(baseDir:Null<Path>, rawSource:String):String {
    final target = Path.of(rawSource);
    if (baseDir == null || target.isAbsolute()) return target.toString();
    return baseDir.join(target).toString();
  }

  static function resolveSiteLabel(input:SiteInput, fallback:String):String {
    final title = input.title.trim();
    if (title != "") return title;
    final label = input.label.trim();
    if (label != "") return label;
    final header = headerLabel(input.header);
    return header == "" ? fallback : header;
  }

  static function resolveBuildingLabel(entry:SiteBuildingInput):String {
    final label = entry.label.trim();
    return label != "" ? label : headerLabel(entry.header);
  }

  static function headerLabel(header:BlockHeader):String
    return header.labels.length > 0 ? header.labels[0].trim() : "";

  static function blockId(header:BlockHeader, fallback:String):String {
    final id = header.id;
    return id == null || id.trim() == "" ? fallback : id;
  }

  static function blockPath(block:DocumentBlock):String {
    final id = block.id;
    return id == null ? '${block.kind}_${block.start}' : '${block.kind}.id_$id';
  }

  static function units():Context {
    final ctx = Context();
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    return ctx;
  }

  static function readFile(path:String):Result<String, String>
    return Files.readText(path).mapErr(error -> 'Cannot read $path: ${error.describe()}');
}
