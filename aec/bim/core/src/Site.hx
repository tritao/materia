package materia.bim.core;

import materia.bim.core.PadFooting.ConcreteBox;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.SiteReview.BuildingConflict;
import materia.bim.core.SiteReview.BuildingSetbackCheck;
import materia.bim.core.SiteReview.SiteDownpipeRoute;
import materia.bim.core.SiteReview.SiteDrainageIssue;
import materia.terrain.Drainage;
import materia.terrain.Drainage.DrainSpec;
import materia.terrain.Earthworks;
import materia.terrain.Earthworks.Excavation;
import materia.terrain.Earthworks.FoundationSolid;
import materia.terrain.Earthworks.PolygonPit;
import materia.terrain.Earthworks.PolygonTrench;
import materia.terrain.Earthworks.TrenchBand;
import materia.terrain.GradeFootprint;
import materia.terrain.Grading;
import materia.terrain.Grading.Platform;
import materia.terrain.Parcel;
import materia.terrain.Terrain;
import materia.terrain.Terrain.Vertex;

/** Named site survey control / benchmark point in survey coordinates (mm). */
struct SiteBenchmark {
  public final id:String;
  public final label:String;
  public final easting:Float;
  public final northing:Float;
  public final elevation:Float;
}

/** One Building placed in site coordinates (mm, counterclockwise rotation in degrees). */
struct PlacedBuilding {
  public final id:String;
  public final building:Building;
  public final x:Float;
  public final y:Float;
  public final elevation:Float;
  public final rotationDeg:Float = 0;
  public final label:String = "";
  public final excavationClearance:Null<Float> = null;

  public function displayLabel():String {
    final trimmed = label.trim();
    return trimmed == "" ? building.label : trimmed;
  }

  function cosSin():{c:Float, s:Float} {
    final norm = ((rotationDeg % 360) + 360) % 360;
    if (Math.abs(norm) < 1e-9 || Math.abs(norm - 360) < 1e-9) return {c: 1.0, s: 0.0};
    if (Math.abs(norm - 90) < 1e-9) return {c: 0.0, s: 1.0};
    if (Math.abs(norm - 180) < 1e-9) return {c: -1.0, s: 0.0};
    if (Math.abs(norm - 270) < 1e-9) return {c: 0.0, s: -1.0};
    final rad = rotationDeg * Math.PI / 180.0;
    return {c: Math.cos(rad), s: Math.sin(rad)};
  }

  /** True when rotation is an exact multiple of 90 degrees so axis-aligned boxes stay axis-aligned. */
  public function isOrthogonal():Bool {
    final cs = cosSin();
    return cs.c == 0.0 || cs.s == 0.0;
  }

  /** Transform a building-local point (mm) into site coordinates (mm). */
  public function toSite(lx:Float, ly:Float, lz:Float = 0):Vertex {
    final cs = cosSin();
    return Vertex(x + lx * cs.c - ly * cs.s, y + lx * cs.s + ly * cs.c, elevation + lz);
  }

  /** Transform a site point (mm) back into building-local coordinates (mm). */
  public function toLocal(sx:Float, sy:Float, sz:Float = 0):Vertex {
    final cs = cosSin();
    final dx = sx - x;
    final dy = sy - y;
    return Vertex(dx * cs.c + dy * cs.s, -dx * cs.s + dy * cs.c, sz - elevation);
  }

  internal function transformPath(path:Array<Corner>):Array<Corner> {
    final out:Array<Corner> = [];
    for (p in path) {
      final v = toSite(p.x, p.y, 0);
      out.push(Corner(p.id, p.label, v.x, v.y));
    }
    return out;
  }

  internal function rectPath(west:Float, south:Float, east:Float, north:Float):Array<Corner> {
    final corners = [
      toSite(west, south, 0),
      toSite(east, south, 0),
      toSite(east, north, 0),
      toSite(west, north, 0)
    ];
    return [for (v in corners) Corner("", "", v.x, v.y)];
  }

  internal function boxPath(box:ConcreteBox):Array<Corner> {
    final path = box.path;
    return path == null ? rectPath(box.west, box.south, box.east, box.north) : transformPath(path);
  }

  /** Ground-level building footprint polygons in site coordinates. */
  public function footprintPaths():Array<Array<Corner>> {
    var grade = Math.POSITIVE_INFINITY;
    for (level in building.storeys) grade = Math.min(grade, level.elevation);
    final local = DrainageReview.footprint(building.storeys, grade);
    return [for (path in local) transformPath(path)];
  }

  /** Ground-level foundation footprint polygons in site coordinates. */
  public function foundationPaths():Array<Array<Corner>> {
    final out:Array<Array<Corner>> = [];
    final strips = building.foundation;
    if (strips != null) {
      for (r in strips.parts) out.push(rectPath(r.west, r.south, r.east, r.north));
      for (p in strips.profiles) out.push(transformPath(p));
    }
    final raft = building.raft;
    if (raft != null) {
      for (box in raft.parts) {
        if (box.top == raft.top) out.push(boxPath(box));
      }
    }
    for (pad in building.pads) {
      final r = pad.footprint;
      out.push(rectPath(r.west, r.south, r.east, r.north));
    }
    return out;
  }

  /** Ground-level floor footprint area in m² (lowest storey). */
  public function footprintAreaM2():Float {
    var grade = Math.POSITIVE_INFINITY;
    for (level in building.storeys) grade = Math.min(grade, level.elevation);
    var total = 0.0;
    for (level in building.storeys) {
      if (level.elevation == grade) total += level.areaM2();
    }
    return total;
  }
}

private typedef PitBox = {
  final west:Float;
  final south:Float;
  final east:Float;
  final north:Float;
  final localBottom:Float;
}

private typedef PitOutputs = {
  final pits:Array<Excavation>;
  final polyPits:Array<PolygonPit>;
}

/** Optional parcel, benchmarks, grading, earthworks, drainage, and separation rules for `Site.create`. */
typedef SiteOptions = {
  ?parcel:Parcel,
  ?benchmarks:Array<SiteBenchmark>,
  ?platforms:Array<Platform>,
  ?grade:Float,
  ?grading:Grading,
  ?defaultClearance:Float,
  ?earthworkStage:String,
  ?drains:DrainSpec,
  ?minBuildingSeparationMm:Float
}

private typedef SiteContext = {
  parcel:Null<Parcel>,
  benchmarks:Array<SiteBenchmark>,
  platforms:Array<Platform>,
  primaryPlatformId:String
}

private typedef SiteAnalysis = {
  earthworks:Null<Earthworks>,
  drainage:Null<Drainage>,
  downpipes:Array<SiteDownpipeRoute>,
  setbackChecks:Array<BuildingSetbackCheck>,
  buildingConflicts:Array<BuildingConflict>,
  drainageIssues:Array<SiteDrainageIssue>
}

/** Multi-building site snapshot sitting above Building.
    Owns shared terrain, benchmarks, property parcel/setbacks, site grading,
    merged earthworks, and site-wide drainage across 1..N placed buildings. */
class Site {
  public final parcel:Null<Parcel>;
  public final benchmarks:Array<SiteBenchmark>;
  public final platforms:Array<Platform>;
  public final earthworks:Null<Earthworks>;
  public final drainage:Null<Drainage>;
  public final downpipes:Array<SiteDownpipeRoute>;
  public final setbackChecks:Array<BuildingSetbackCheck>;
  public final buildingConflicts:Array<BuildingConflict>;
  public final drainageIssues:Array<SiteDrainageIssue>;
  final primaryPlatformId:String;

  function new(public final id:String, public final label:String, public final terrain:Terrain,
      public final buildings:Array<PlacedBuilding>, context:SiteContext, analysis:SiteAnalysis) {
    parcel = context.parcel;
    benchmarks = context.benchmarks;
    platforms = context.platforms;
    primaryPlatformId = context.primaryPlatformId;
    earthworks = analysis.earthworks;
    drainage = analysis.drainage;
    downpipes = analysis.downpipes;
    setbackChecks = analysis.setbackChecks;
    buildingConflicts = analysis.buildingConflicts;
    drainageIssues = analysis.drainageIssues;
  }

  static function transformFootprint(placed:PlacedBuilding, shape:GradeFootprint):GradeFootprint {
    final rings:Array<Array<Vertex>> = [
      for (ring in shape.rings) [for (p in ring) placed.toSite(p.x, p.y, 0)]
    ];
    return GradeFootprint(rings, shape.treatments.copy());
  }

  static function appendBoxSolid(placed:PlacedBuilding, box:ConcreteBox, orthogonal:Bool,
      axisSolids:Array<ConcreteBox>, out:Array<FoundationSolid>):Void {
    final bottom = placed.elevation + box.bottom;
    final top = placed.elevation + box.top;
    if (top <= bottom) return;
    if (orthogonal && box.path == null) {
      final a = placed.toSite(box.west, box.south, 0);
      final b = placed.toSite(box.east, box.north, 0);
      final rect = ConcreteBox(Math.min(a.x, b.x), Math.min(a.y, b.y), bottom, Math.max(a.x, b.x),
        Math.max(a.y, b.y), top);
      var pieces = [rect];
      for (prior in axisSolids) {
        final next:Array<ConcreteBox> = [];
        for (piece in pieces) piece.subtract(prior, next);
        pieces = next;
        if (pieces.length == 0) break;
      }
      for (piece in pieces) {
        axisSolids.push(piece);
        out.push(FoundationSolid(piece.west, piece.south, piece.bottom, piece.east, piece.north, piece.top));
      }
      return;
    }
    final path = placed.boxPath(box);
    var west = Math.POSITIVE_INFINITY;
    var south = west;
    var east = -west;
    var north = -west;
    final ring:Array<Vertex> = [];
    for (p in path) {
      west = Math.min(west, p.x);
      south = Math.min(south, p.y);
      east = Math.max(east, p.x);
      north = Math.max(north, p.y);
      ring.push(Vertex(p.x, p.y, 0));
    }
    out.push(FoundationSolid(west, south, bottom, east, north, top, GradeFootprint([ring])));
  }

  static function appendRectPit(placed:PlacedBuilding, box:PitBox, clearance:Float, orthogonal:Bool,
      out:PitOutputs):Void {
    final w = box.west - clearance;
    final s = box.south - clearance;
    final e = box.east + clearance;
    final n = box.north + clearance;
    final bottom = placed.elevation + box.localBottom;
    if (orthogonal) {
      final a = placed.toSite(w, s, 0);
      final b = placed.toSite(e, n, 0);
      out.pits.push(Excavation(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.max(a.x, b.x), Math.max(a.y, b.y),
        bottom));
    } else {
      final ring = [
        placed.toSite(w, s, 0),
        placed.toSite(e, s, 0),
        placed.toSite(e, n, 0),
        placed.toSite(w, n, 0)
      ];
      out.polyPits.push(PolygonPit(GradeFootprint([ring]), bottom));
    }
  }

  static function appendTrench(placed:PlacedBuilding, trench:PolygonTrench, trenches:Array<PolygonTrench>,
      polyPits:Array<PolygonPit>, solids:Array<FoundationSolid>):Void {
    final z = placed.elevation;
    if (trench.bands.length == 0) {
      final dig = transformFootprint(placed, trench.dig);
      final concrete = transformFootprint(placed, trench.concrete);
      final rim = trench.rim == null ? null : transformFootprint(placed, trench.rim);
      trenches.push(PolygonTrench(dig, concrete, trench.bottom + z, trench.top + z, trench.alongX, [], rim,
        trench.rimBase + z));
      return;
    }
    if (placed.isOrthogonal()) {
      final dig = transformFootprint(placed, trench.dig);
      final concrete = transformFootprint(placed, trench.concrete);
      final rim = trench.rim == null ? null : transformFootprint(placed, trench.rim);
      final norm = ((placed.rotationDeg % 360) + 360) % 360;
      final quarterTurn = Math.abs(norm - 90) < 1e-9 || Math.abs(norm - 270) < 1e-9;
      final alongX = quarterTurn ? !trench.alongX : trench.alongX;
      final bands:Array<TrenchBand> = [];
      for (band in trench.bands) {
        final bDig = transformFootprint(placed, band.dig);
        final bConcrete = transformFootprint(placed, band.concrete);
        final pA = trench.alongX ? placed.toSite(band.start, 0, 0) : placed.toSite(0, band.start, 0);
        final pB = trench.alongX ? placed.toSite(band.end, 0, 0) : placed.toSite(0, band.end, 0);
        final uA = alongX ? pA.x : pA.y;
        final uB = alongX ? pB.x : pB.y;
        bands.push(TrenchBand(Math.min(uA, uB), Math.max(uA, uB), band.bottom + z, bDig, bConcrete));
      }
      trenches.push(PolygonTrench(dig, concrete, trench.bottom + z, trench.top + z, alongX, bands, rim,
        trench.rimBase + z));
      return;
    }
    // Arbitrary-angle stepped polygon strips decompose cleanly into per-band polygonal pits and solids.
    for (band in trench.bands) {
      final bDig = transformFootprint(placed, band.dig);
      final bConcrete = transformFootprint(placed, band.concrete);
      polyPits.push(PolygonPit(bDig, band.bottom + z));
      var west = Math.POSITIVE_INFINITY;
      var south = west;
      var east = -west;
      var north = -west;
      for (ring in bConcrete.rings) {
        for (p in ring) {
          west = Math.min(west, p.x);
          south = Math.min(south, p.y);
          east = Math.max(east, p.x);
          north = Math.max(north, p.y);
        }
      }
      solids.push(FoundationSolid(west, south, band.bottom + z, east, north, trench.top + z, bConcrete));
    }
  }

  public static function create(id:String, label:String, terrain:Terrain, buildings:Array<PlacedBuilding>,
      ?options:SiteOptions):Result<Site, String> {
    final parcel = options?.parcel;
    final benchmarks = options?.benchmarks;
    final platforms = options?.platforms;
    final grade = options?.grade;
    final grading = options?.grading;
    final defaultClearance = options?.defaultClearance;
    final earthworkStage = options?.earthworkStage ?? "excavation";
    final drains = options?.drains;
    final minBuildingSeparationMm = options?.minBuildingSeparationMm ?? 0.0;
    final ids:Map<String, Bool> = [];
    function register(key:String):Result<Void, String> {
      if (key.trim() == "" || key.contains("|") || key.contains(":")) return Err('Invalid site element ID "$key"');
      if (ids.exists(key)) return Err('Duplicate site element ID #$key');
      ids.set(key, true);
      return Ok();
    }
    try register(id);
    try register(terrain.id);
    if (buildings.length == 0) return Err('Site #$id requires at least one placed building');
    if (!minBuildingSeparationMm.isFinite() || minBuildingSeparationMm < 0)
      return Err("Minimum building separation must be nonnegative");
    if (defaultClearance != null && (!defaultClearance.isFinite() || defaultClearance < 0))
      return Err("Default excavation clearance cannot be negative");

    final siteBenchmarks = benchmarks ?? [];
    for (bm in siteBenchmarks) {
      try register(bm.id);
      if (!bm.easting.isFinite() || !bm.northing.isFinite() || !bm.elevation.isFinite())
        return Err('Invalid benchmark coordinates on #${bm.id}');
    }
    for (placed in buildings) {
      try register(placed.id);
      if (!placed.x.isFinite() || !placed.y.isFinite() || !placed.elevation.isFinite()
        || !placed.rotationDeg.isFinite() || Math.abs(placed.rotationDeg) > 360) {
        return Err('Invalid placement for building #${placed.id}');
      }
      final clr = placed.excavationClearance;
      if (clr != null && (!clr.isFinite() || clr < 0))
        return Err('Excavation clearance cannot be negative on #${placed.id}');
    }

    final siteParcel = parcel ?? terrain.parcel;
    final sitePlatforms = platforms ?? [];
    for (plat in sitePlatforms) try register(plat.id);

    // Map site platforms cleanly onto materia.terrain.Earthworks primary + additional platforms.
    var primaryGrade = grade;
    var primaryGrading = grading;
    var extraPlatforms:Null<Array<Platform>> = null;
    var primaryPlatformId = "";
    if (sitePlatforms.length > 0) {
      if (primaryGrade == null && primaryGrading == null) {
        final first = sitePlatforms[0];
        primaryPlatformId = first.id;
        primaryGrade = first.level;
        primaryGrading = first.spec;
        if (sitePlatforms.length > 1) extraPlatforms = sitePlatforms.slice(1);
      } else {
        extraPlatforms = sitePlatforms;
      }
    }

    final hasBaseSurface = primaryGrade != null || primaryGrading != null || drains != null;
    final baseSurface = hasBaseSurface
      ? try Earthworks.create(terrain, [], primaryGrade, primaryGrading, extraPlatforms) : null;
    final flow = drains != null && baseSurface != null ? try Drainage.create(terrain, baseSurface, drains) : null;
    final channelCut = flow?.cut;
    final activeDrainage = drains != null && drains.visible ? flow : null;

    // Collect merged foundation excavations and concrete solids from all placed buildings.
    final pits:Array<Excavation> = [];
    final polyPits:Array<PolygonPit> = [];
    final trenches:Array<PolygonTrench> = [];
    final solids:Array<FoundationSolid> = [];
    final axisSolids:Array<ConcreteBox> = [];

    final pitOut:PitOutputs = {pits: pits, polyPits: polyPits};

    for (placed in buildings) {
      final w = placed.excavationClearance ?? defaultClearance;
      if (w == null) continue;
      final b = placed.building;
      final ortho = placed.isOrthogonal();
      final strip = b.foundation;
      if (strip != null) {
        if (strip.profiles.length > 0) {
          final t = try strip.trench(b.storeys[0], w);
          appendTrench(placed, t, trenches, polyPits, solids);
        }
        for (box in strip.boxes) {
          appendRectPit(placed, {
            west: box.west,
            south: box.south,
            east: box.east,
            north: box.north,
            localBottom: box.bottom
          }, w, ortho, pitOut);
          appendBoxSolid(placed, box, ortho, axisSolids, solids);
        }
      }
      for (pad in b.pads) {
        final r = pad.footprint;
        appendRectPit(placed, {
          west: r.west,
          south: r.south,
          east: r.east,
          north: r.north,
          localBottom: pad.bottom
        }, w, ortho, pitOut);
        for (box in pad.parts) appendBoxSolid(placed, box, ortho, axisSolids, solids);
      }
      final raft = b.raft;
      if (raft != null) {
        if (raft.polygon != null) {
          final t = try raft.polygon.trench(raft.spec, raft.top, w);
          appendTrench(placed, t, trenches, polyPits, solids);
        }
        for (box in raft.parts) {
          if (raft.polygon == null || box.top < raft.top)
            appendBoxSolid(placed, box, ortho, axisSolids, solids);
        }
        for (r in raft.footprint) {
          appendRectPit(placed, {
            west: r.west,
            south: r.south,
            east: r.east,
            north: r.north,
            localBottom: raft.top - raft.spec.thickness
          }, w, ortho, pitOut);
        }
        for (r in raft.edges) {
          appendRectPit(placed, {
            west: r.west,
            south: r.south,
            east: r.east,
            north: r.north,
            localBottom: raft.bottom
          }, w, ortho, pitOut);
        }
      }
    }

    var work:Null<Earthworks> = null;
    if (primaryGrade != null || pits.length > 0 || polyPits.length > 0 || trenches.length > 0 || channelCut != null) {
      final firstTrench = trenches.length > 0 ? trenches[0] : null;
      final restTrenches = trenches.length > 1 ? trenches.slice(1) : null;
      work = try Earthworks.staged(terrain, pits, {
        grade: primaryGrade,
        settings: primaryGrading,
        additional: extraPlatforms
      }, solids, earthworkStage, {
        trench: firstTrench,
        channels: channelCut,
        extraTrenches: restTrenches,
        polygonPits: polyPits.length > 0 ? polyPits : null
      });
    }

    final setbacks = SiteReview.checkSetbacks(siteParcel, buildings);
    final conflicts = SiteReview.checkConflicts(buildings, minBuildingSeparationMm);
    final drainageResult = SiteReview.reviewDrainage(buildings, baseSurface, activeDrainage, work);

    return Ok(Site(id, label, terrain, buildings.copy(), {
      parcel: siteParcel,
      benchmarks: siteBenchmarks.copy(),
      platforms: sitePlatforms.copy(),
      primaryPlatformId: primaryPlatformId
    }, {
      earthworks: work,
      drainage: activeDrainage,
      downpipes: drainageResult.downpipes,
      setbackChecks: setbacks,
      buildingConflicts: conflicts,
      drainageIssues: drainageResult.issues
    }));
  }

  public function buildingById(buildingId:String):Null<PlacedBuilding>
    return buildings.find(b -> b.id == buildingId);

  public function setbackCheck(buildingId:String):Null<BuildingSetbackCheck>
    return setbackChecks.find(c -> c.buildingId == buildingId);

  public function allSetbacksCompliant():Bool return !setbackChecks.exists(c -> !c.compliant());

  public function hasBuildingConflicts():Bool return buildingConflicts.exists(c -> c.hasConflict());

  public function totalFloorAreaM2():Float {
    var total = 0.0;
    for (placed in buildings) total += placed.building.areaM2();
    return total;
  }

  public function totalFootprintAreaM2():Float {
    var total = 0.0;
    for (placed in buildings) total += placed.footprintAreaM2();
    return total;
  }

  public function plotAreaM2():Null<Float> return parcel?.boundary?.areaM2;

  public function buildableAreaM2():Null<Float> return parcel?.buildable?.areaM2;

  /** Ratio of combined ground footprints to parcel area. */
  public function siteCoverageRatio():Null<Float> {
    final plot = plotAreaM2();
    return plot == null || plot <= 0 ? null : totalFootprintAreaM2() / plot;
  }

  /** Ratio of combined gross floor area across all storeys to parcel area. */
  public function floorAreaRatio():Null<Float> {
    final plot = plotAreaM2();
    return plot == null || plot <= 0 ? null : totalFloorAreaM2() / plot;
  }

  /** Surveyed area in m² for a named site grading platform. */
  public function platformAreaM2(platformId:String):Float {
    final w = earthworks;
    if (w == null) return 0.0;
    if (platformId == primaryPlatformId) return w.areas.get(terrain.id) ?? 0.0;
    return w.areas.get(platformId) ?? 0.0;
  }

  /** Convert a site benchmark from survey coordinates to site-local coordinates (mm). */
  public function benchmarkLocal(bm:SiteBenchmark):Vertex return terrain.toLocal(bm.easting, bm.northing, bm.elevation);

  /** Difference (terrain surface elevation - benchmark elevation) in mm, or null if outside survey. */
  public function benchmarkResidualMm(bm:SiteBenchmark):Null<Float> {
    final local = benchmarkLocal(bm);
    final surface = terrain.elevationAt(local.x, local.y);
    return surface == null ? null : surface - bm.elevation;
  }
}
