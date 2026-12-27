import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Column;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.PadFooting.PadSpec;
import bimkit.core.RaftFoundation.RaftSpec;
import bimkit.core.Roof.RoofSpec;
import bimkit.core.RoofDrainage;
import bimkit.core.RoofTrim.TrimSpec;
import bimkit.core.Site;
import bimkit.core.Site.PlacedBuilding;
import bimkit.core.Site.SiteBenchmark;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.StripFoundation.StripSpec;
import bimkit.core.Wall;
import geokit.SurveyFrame;
import std.test.Expect;
import terrainkit.ChannelCut.ChannelProfile;
import terrainkit.Drainage.DrainSpec;
import terrainkit.Grading;
import terrainkit.Grading.Platform;
import terrainkit.Parcel;
import terrainkit.Terrain;
import terrainkit.Terrain.SurveyPoint;
import terrainkit.Terrain.Vertex;

function wallType(id:String = "ext", thickness:Int = 200):Assembly
  return new Assembly(id, "Exterior wall", thickness, [new Layer(id + "-core", "Concrete block", thickness)]);

function roofDrainageSpec():TrimSpec {
  final gutter = new Layer("gutter-mat", "Zinc", 2);
  final pipe = new Layer("pipe-mat", "Zinc", 2);
  final rd = new RoofDrainage(gutter, pipe, false, 120, 80, "start", 80, 600);
  return new TrimSpec(drainage: rd);
}

/** Single-storey T2 house: 12m x 8m (96 m²) composed of Living/Kitchen, two bedrooms, and bath/hall,
    with perimeter walls, raft foundation, and roof with gutter + downpipes. */
function makeT2House(prefix:String, label:String, withRoof:Bool = true):Building {
  final wt = wallType(prefix + "-w", 200);
  final living = new Space(prefix + "-living", "Living & Kitchen", "living", 0, 0, 6000, 8000);
  final bed1 = new Space(prefix + "-bed1", "Bedroom 1", "bedroom", 6000, 0, 6000, 4000);
  final bed2 = new Space(prefix + "-bed2", "Bedroom 2", "bedroom", 6000, 4000, 6000, 4000);
  final door = new Opening(prefix + "-entry", "Entry", "door", 2500, 900, 2100, 0);
  final walls = [
    new Wall(prefix + "-ws", "South", living.id, "south", "", wt, 0, 0, false, 12000, [door], 0, 0),
    new Wall(prefix + "-wn", "North", living.id, "north", "", wt, 0, 8000, false, 12000, [], 0, 0),
    new Wall(prefix + "-ww", "West", living.id, "west", "", wt, 0, 0, true, 8000, [], 0, 0),
    new Wall(prefix + "-we", "East", bed1.id, "east", "", wt, 12000, 0, true, 8000, [], 0, 0)
  ];
  final slabs = [
    new Slab(prefix + "-sl1", living, 180),
    new Slab(prefix + "-sl2", bed1, 180),
    new Slab(prefix + "-sl3", bed2, 180)
  ];
  final level = new Storey(prefix + "-g", "Ground", 0, 3000, 2800, [living, bed1, bed2], [], slabs, walls);
  final raft = new RaftSpec(level.id, 300, 200, 600, 300, 180);
  final roofs:Null<Array<RoofSpec>> = withRoof
    ? [new RoofSpec(prefix + "-roof", "Roof", level.id, "gable", "x", 20, 200, 300, trim: roofDrainageSpec())]
    : null;
  return Building.create(prefix, label, [level], null, null, roofs, null, null, raft).unwrap();
}

/** Single-storey 500 m² warehouse: 25m x 20m clear-span hall with perimeter strip foundation
    and structural columns on pad footings. */
function makeWarehouse(prefix:String, label:String, withRoof:Bool = true):Building {
  final wt = wallType(prefix + "-w", 250);
  final hall = new Space(prefix + "-hall", "Warehouse Hall", "industrial", 0, 0, 25000, 20000);
  final gate = new Opening(prefix + "-gate", "Loading Door", "door", 10000, 4000, 4200, 0);
  final walls = [
    new Wall(prefix + "-ws", "South", hall.id, "south", "", wt, 0, 0, false, 25000, [gate], 0, 0),
    new Wall(prefix + "-wn", "North", hall.id, "north", "", wt, 0, 20000, false, 25000, [], 0, 0),
    new Wall(prefix + "-ww", "West", hall.id, "west", "", wt, 0, 0, true, 20000, [], 0, 0),
    new Wall(prefix + "-we", "East", hall.id, "east", "", wt, 25000, 0, true, 20000, [], 0, 0)
  ];
  final level = new Storey(prefix + "-g", "Ground", 0, 6000, 5600, [hall], [], [new Slab(prefix + "-sl", hall, 250)],
    walls);
  final padSpec = new PadSpec(1400, 1400, 500, 0, 250);
  final columns = [
    new Column(prefix + "-c1", "Col 1", level, level, 8000, 10000, 300, 300, padSpec),
    new Column(prefix + "-c2", "Col 2", level, level, 17000, 10000, 300, 300, padSpec)
  ];
  final strip = new StripSpec(level.id, 800, 450, 250);
  final roofs:Null<Array<RoofSpec>> = withRoof
    ? [new RoofSpec(prefix + "-roof", "Warehouse Roof", level.id, "gable", "x", 15, 220, 400, trim: roofDrainageSpec())]
    : null;
  return Building.create(prefix, label, [level], columns, null, roofs, null, strip).unwrap();
}

/** 70m x 50m sloped plot (3,500 m²) falling smoothly from NW (2.4m) to SE (0.4m),
    with a south-boundary swale line running west-to-east to the SE outfall. */
function slopedMultiPlot():Terrain {
  // Elevation z(x, y) = 1600 - 0.017142857*x + 0.016*y (mm), approx 2400 at NW and 400 at SE.
  function zAt(x:Float, y:Float):Float return 1600.0 - 1200.0 * (x / 70000.0) + 800.0 * (y / 50000.0);
  final pts:Array<SurveyPoint> = [];
  final xs = [0.0, 35000.0, 70000.0];
  final ys = [0.0, 25000.0, 50000.0];
  var idx = 0;
  for (yi in 0...ys.length) {
    for (xi in 0...xs.length) {
      final id = 'sp$idx';
      final name = idx == 2 ? "SE Outfall" : idx == 0 ? "SW Head" : 'P$idx';
      pts.push(new SurveyPoint(id, name, xs[xi], ys[yi], zAt(xs[xi], ys[yi])));
      idx++;
    }
  }
  final parcel = Parcel.create([
    new Vertex(0, 0, 0),
    new Vertex(70000, 0, 0),
    new Vertex(70000, 50000, 0),
    new Vertex(0, 50000, 0)
  ], [
    6000.0,
    5000.0,
    5000.0,
    4000.0
  ]).unwrap();
  return Terrain.create("plot-terrain", new SurveyFrame(0, 0, 0, 0), pts, 250, "", "", "", parcel).unwrap();
}

function flatSquarePlot(size:Float = 30000, z:Float = 1000):Terrain
  return Terrain.create("flat-site", new SurveyFrame(0, 0, 0, 0), [
    new SurveyPoint("s0", "SW", 0, 0, z),
    new SurveyPoint("s1", "SE", size, 0, z),
    new SurveyPoint("s2", "NE", size, size, z),
    new SurveyPoint("s3", "NW", 0, size, z)
  ], 500).unwrap();

@:test function multiBuildingSlopedPlotTwoT2HousesAndWarehouse():Void {
  final terrain = slopedMultiPlot();
  final house1 = makeT2House("h1", "House T2 A");
  final house2 = makeT2House("h2", "House T2 B");
  final warehouse = makeWarehouse("wh", "Warehouse 500");

  // Buildable region is X in [4000, 65000], Y in [6000, 45000] (61m x 39m = 2,379 m²).
  // Place House 1 at (6000, 34000), House 2 at (24000, 34000), Warehouse at (36000, 8000).
  final placed = [
    new PlacedBuilding("house-1", house1, 6000, 34000, 2000, 0, "T2 House North-West"),
    new PlacedBuilding("house-2", house2, 24000, 34000, 1700, 0, "T2 House North-Center"),
    new PlacedBuilding("warehouse-1", warehouse, 36000, 8000, 1100, 0, "Warehouse 500m²")
  ];

  final benchmarks = [
    new SiteBenchmark("bm-1", "NW Control", 0, 50000, 2400),
    new SiteBenchmark("bm-2", "SE Outfall BM", 70000, 0, 400)
  ];

  // Three separate building pads with battered edges and 4m clear spacing between pads.
  final pads = [
    new Platform("pad-h1", 2000, new Grading(true, 5000, 33000, 14000, 10000, 0, 0, "batter", 1.5, 0, 0)),
    new Platform("pad-h2", 1700, new Grading(true, 23000, 33000, 14000, 10000, 0, 0, "batter", 1.5, 0, 0)),
    new Platform("pad-wh", 1100, new Grading(true, 35000, 7000, 27000, 22000, 0, 0, "batter", 1.5, 0, 0))
  ];

  // South perimeter swale channel from SW Head (sp0) through sp1 to SE Outfall (sp2), well clear of buildings.
  final drains = new DrainSpec("sp2", "sp0 sp1 sp2", new ChannelProfile(600, 350, 1.0));

  final site = Site.create("estate-1", "Mixed Residential & Warehouse Plot", terrain, placed, null, benchmarks, pads,
    null, null, 500, "excavation", drains, 3000.0).unwrap();

  // Areas and ratios.
  Expect.equal(site.buildings.length, 3);
  Expect.that(Math.abs((site.plotAreaM2() ?? 0) - 3500.0) < 1e-6);
  Expect.that(Math.abs((site.buildableAreaM2() ?? 0) - 2379.0) < 1e-6);
  Expect.that(Math.abs(site.totalFloorAreaM2() - 692.0) < 1e-6);
  Expect.that(Math.abs(site.totalFootprintAreaM2() - 692.0) < 1e-6);
  Expect.that(Math.abs((site.siteCoverageRatio() ?? 0) - (692.0 / 3500.0)) < 1e-6);
  Expect.that(Math.abs((site.floorAreaRatio() ?? 0) - (692.0 / 3500.0)) < 1e-6);

  // Benchmarks match the surveyed surface cleanly.
  Expect.that(Math.abs(site.benchmarkResidualMm(benchmarks[0]) ?? 999) < 1e-6);
  Expect.that(Math.abs(site.benchmarkResidualMm(benchmarks[1]) ?? 999) < 1e-6);

  // All three buildings satisfy property boundaries and per-edge setbacks.
  Expect.that(site.allSetbacksCompliant());
  Expect.equal(site.setbackChecks.length, 3);
  for (check in site.setbackChecks) {
    Expect.that(check.insideBoundary);
    Expect.that(check.insideBuildable);
    Expect.that(check.minSetbackMarginMm > 0);
  }
  final h1Setback = site.setbackCheck("house-1") ?? throw new Exception("Missing house-1 setback");
  // House 1 west exterior wall face sits at x = 5900 (wall thickness 200mm centered on x = 6000), west setback = 4000 => margin = 1900mm.
  Expect.that(Math.abs(h1Setback.edgeClearances[3].marginMm - 1900.0) < 1e-4);

  // Non-overlapping placement with >= 3m separation between every pair.
  Expect.that(!site.hasBuildingConflicts());
  Expect.equal(site.buildingConflicts.length, 3);
  for (pair in site.buildingConflicts) {
    Expect.that(!pair.overlaps);
    Expect.that(!pair.foundationOverlaps);
    Expect.that(pair.separationMm >= 3000.0);
  }

  // Unified site earthworks: platforms, merged foundations, and perimeter channel.
  final work = site.earthworks ?? throw new Exception("Missing site earthworks");
  final stages = work.stages ?? throw new Exception("Missing earthwork stages");
  Expect.that(work.outsideM2 < 1e-6);
  Expect.that(stages.excavationM3 > 0);
  Expect.that(stages.foundationM3 > 0);
  Expect.that(work.channelM3 > 0);
  Expect.that(Math.abs(work.balanceM3() - (stages.excavationM3 - stages.placedM3())) < 1e-6);
  Expect.that(Math.abs(site.platformAreaM2("pad-h1") - 140.0) < 1e-4);
  Expect.that(Math.abs(site.platformAreaM2("pad-h2") - 140.0) < 1e-4);
  Expect.that(Math.abs(site.platformAreaM2("pad-wh") - 594.0) < 1e-4);

  // Site drainage: downpipes routed across all 3 buildings, no channel crossings with any building.
  Expect.that(site.drainage != null);
  Expect.that(site.downpipes.length >= 6);
  Expect.that(!site.drainageIssues.exists(i -> i.kind == "channelBuilding" || i.kind == "channelFoundation"));
  Expect.that(!site.drainageIssues.exists(i -> i.kind == "trapped"));
}

@:test function overlappingExcavationMergesWithoutDoubleCounting():Void {
  final terrain = flatSquarePlot(30000, 1000);
  final wt = wallType("sw", 200);
  function unit(id:String):Building {
    final s = new Space(id + "-s", "Room", "living", 0, 0, 4000, 4000);
    final walls = [
      new Wall(id + "-ws", "S", s.id, "south", "", wt, 0, 0, false, 4000, [], 0, 0),
      new Wall(id + "-wn", "N", s.id, "north", "", wt, 0, 4000, false, 4000, [], 0, 0),
      new Wall(id + "-ww", "W", s.id, "west", "", wt, 0, 0, true, 4000, [], 0, 0),
      new Wall(id + "-we", "E", s.id, "east", "", wt, 4000, 0, true, 4000, [], 0, 0)
    ];
    final lvl = new Storey(id + "-g", "Ground", 0, 3000, 2800, [s], [], [new Slab(id + "-sl", s, 200)], walls);
    final raft = new RaftSpec(lvl.id, 300, 200, 500, 300, 200);
    return Building.create(id, id, [lvl], null, null, null, null, null, raft).unwrap();
  }

  final u1 = unit("u1");
  final u2 = unit("u2");
  // Place u1 at (5000, 10000) and u2 at (10000, 10000): 1.0m clear between room boxes, 0.6m clear between rafts.
  // With 1.0m excavation clearance each, their excavation pits overlap by 1.4m along X (4.4m+2m = 6.4m wide each)!
  final p1 = new PlacedBuilding("b1", u1, 5000, 10000, 1000, 0, "Unit 1");
  final p2 = new PlacedBuilding("b2", u2, 10000, 10000, 1000, 0, "Unit 2");

  final site1 = Site.create("s1", "One", terrain, [p1], null, null, null, null, null, 1000).unwrap();
  final site2 = Site.create("s2", "Two", terrain, [p2], null, null, null, null, null, 1000).unwrap();
  final combined = Site.create("s12", "Combined", terrain, [p1, p2], null, null, null, null, null, 1000).unwrap();

  final w1 = site1.earthworks ?? throw new Exception("Missing w1");
  final w2 = site2.earthworks ?? throw new Exception("Missing w2");
  final wc = combined.earthworks ?? throw new Exception("Missing wc");
  final s1 = w1.stages ?? throw new Exception("Missing s1");
  final s2 = w2.stages ?? throw new Exception("Missing s2");
  final sc = wc.stages ?? throw new Exception("Missing sc");

  // Single unit raft footprint is 4.4m x 4.4m; +1m clearance each side => 6.4m x 6.4m = 40.96 m².
  Expect.that(Math.abs(w1.excavationAreaM2 - 40.96) < 1e-4);
  Expect.that(Math.abs(w2.excavationAreaM2 - 40.96) < 1e-4);
  // Combined pits span X=[3800..15200] (11.4m) x Y=[8800..15200] (6.4m) => 72.96 m² (overlap = 8.96 m²!).
  Expect.that(Math.abs(wc.excavationAreaM2 - 72.96) < 1e-4);
  Expect.that(wc.outsideM2 < 1e-6);
  Expect.that(sc.excavationM3 < s1.excavationM3 + s2.excavationM3 - 5.0);
  // Concrete foundations do not overlap, so buried concrete equals the exact sum.
  Expect.that(Math.abs(sc.foundationM3 - (s1.foundationM3 + s2.foundationM3)) < 1e-5);
  Expect.that(!combined.hasBuildingConflicts());

  // Also test rotated placements (30 deg) with overlapping clearances (exercising PolygonPit merging).
  final r1 = new PlacedBuilding("r1", u1, 8000, 10000, 1000, 30, "Rotated 1");
  final r2 = new PlacedBuilding("r2", u2, 13000, 10000, 1000, 30, "Rotated 2");
  final rot1 = Site.create("sr1", "R1", terrain, [r1], null, null, null, null, null, 1000).unwrap();
  final rot2 = Site.create("sr2", "R2", terrain, [r2], null, null, null, null, null, 1000).unwrap();
  final rotBoth = Site.create("sr12", "R12", terrain, [r1, r2], null, null, null, null, null, 1000).unwrap();
  final rw1 = rot1.earthworks ?? throw new Exception("Missing rw1");
  final rw2 = rot2.earthworks ?? throw new Exception("Missing rw2");
  final rwc = rotBoth.earthworks ?? throw new Exception("Missing rwc");
  Expect.that(rwc.outsideM2 < 1e-6);
  Expect.that(rwc.excavationAreaM2 < rw1.excavationAreaM2 + rw2.excavationAreaM2 - 4.0);
  Expect.that((rwc.stages?.excavationM3 ?? 0)
    < (rw1.stages?.excavationM3 ?? 0) + (rw2.stages?.excavationM3 ?? 0) - 2.0);
}

@:test function setbackAndBuildingConflictDetection():Void {
  final terrain = slopedMultiPlot();
  final h1 = makeT2House("c1", "House 1", false);
  final h2 = makeT2House("c2", "House 2", false);

  // Case 1: House 1 encroaches West setback (x=2000 < 4000m setback), House 2 overlaps House 1!
  final badSite = Site.create("conflict-site", "Conflicts", terrain, [
    new PlacedBuilding("h1", h1, 2000, 20000, 1600),
    new PlacedBuilding("h2", h2, 10000, 24000, 1600)
  ], null, null, null, null, null, 500).unwrap();

  Expect.that(!badSite.allSetbacksCompliant());
  final c1 = badSite.setbackCheck("h1") ?? throw new Exception("Missing h1 check");
  Expect.that(c1.insideBoundary);
  Expect.that(!c1.insideBuildable);
  Expect.that(!c1.edgeClearances[3].compliant);
  Expect.that(badSite.hasBuildingConflicts());
  Expect.equal(badSite.buildingConflicts.length, 1);
  Expect.that(badSite.buildingConflicts[0].overlaps);
  Expect.that(badSite.buildingConflicts[0].foundationOverlaps);
  Expect.that(badSite.buildingConflicts[0].separationMm == 0.0);

  // Case 2: Non-overlapping but violating minimum separation requirement (2m apart vs 3m required).
  // Exterior walls have 100mm half-thickness, so placing h2 at x=20200 leaves 2000mm clear between wall faces.
  final closeSite = Site.create("close-site", "Close", terrain, [
    new PlacedBuilding("h1", h1, 6000, 20000, 1600),
    new PlacedBuilding("h2", h2, 20200, 20000, 1500)
  ], null, null, null, null, null, null, "excavation", null, 3000.0).unwrap();

  Expect.that(closeSite.allSetbacksCompliant());
  Expect.that(closeSite.hasBuildingConflicts());
  Expect.that(!closeSite.buildingConflicts[0].overlaps);
  Expect.that(Math.abs(closeSite.buildingConflicts[0].separationMm - 2000.0) < 1e-4);
  Expect.that(closeSite.buildingConflicts[0].hasConflict());
}

@:test function siteDrainageCrossBuildingRunoffAndChannelConflict():Void {
  // 40m x 20m plot sloping smoothly east-to-west (east = 2000mm, west = 0mm).
  final terrain = Terrain.create("drain-plot", new SurveyFrame(0, 0, 0, 0), [
    new SurveyPoint("p0", "SW Outfall", 0, 0, 0),
    new SurveyPoint("p1", "SE Head", 40000, 0, 2000),
    new SurveyPoint("p2", "NE Head", 40000, 20000, 2000),
    new SurveyPoint("p3", "NW Outfall", 0, 20000, 0),
    new SurveyPoint("p4", "Mid West", 0, 10000, 0),
    new SurveyPoint("p5", "Mid East", 40000, 10000, 2000)
  ], 500).unwrap();

  final upper = makeT2House("up", "Upper House", true);
  final lower = makeT2House("lo", "Lower House", true);

  // Place Upper House upslope at x=24000, y=6000; Lower House directly downslope at x=6000, y=6000.
  // Also run a drainage channel along y=10000 (p5 -> p4) straight through BOTH houses!
  final drains = new DrainSpec("p0 p3 p4", "p5 p4", new ChannelProfile(500, 300, 0));
  final site = Site.create("drain-test", "Drainage Conflict", terrain, [
    new PlacedBuilding("upper", upper, 24000, 6000, 1500, 0, "Upper House"),
    new PlacedBuilding("lower", lower, 6000, 6000, 600, 0, "Lower House")
  ], null, null, null, null, null, 400, "excavation", drains).unwrap();

  // Channel cuts through both buildings' footprints and rafts.
  Expect.that(site.drainageIssues.exists(i -> i.kind == "channelBuilding" && i.buildingId == "upper"));
  Expect.that(site.drainageIssues.exists(i -> i.kind == "channelBuilding" && i.buildingId == "lower"));
  Expect.that(site.drainageIssues.exists(i -> i.kind == "channelFoundation" && i.buildingId == "upper"));
  Expect.that(site.drainageIssues.exists(i -> i.kind == "channelFoundation" && i.buildingId == "lower"));

  // Without the colliding channel, runoff from the sloped site / upper house enters the lower house foundation.
  final noChannelSite = Site.create("runoff-test", "Runoff Conflict", terrain, [
    new PlacedBuilding("upper", upper, 24000, 6000, 1500, 0, "Upper House"),
    new PlacedBuilding("lower", lower, 6000, 6000, 600, 0, "Lower House")
  ], null, null, null, null, null, 400, "excavation", new DrainSpec("p0 p3 p4", "")).unwrap();

  Expect.that(noChannelSite.drainageIssues.exists(i -> (i.kind == "downpipeFoundation" || i.kind == "foundation")
    && i.targetBuildingId == "lower"));
}

@:test function siteValidationErrors():Void {
  final terrain = flatSquarePlot();
  final house = makeT2House("v", "House", false);
  Expect.that(Site.create("s", "Empty", terrain, []).isErr());
  Expect.that(Site.create("s", "Dup", terrain, [
    new PlacedBuilding("b1", house, 1000, 1000, 1000),
    new PlacedBuilding("b1", house, 15000, 1000, 1000)
  ]).isErr());
  Expect.that(Site.create("s", "BadRot", terrain, [
    new PlacedBuilding("b1", house, 1000, 1000, 1000, 400)
  ]).isErr());
  Expect.that(Site.create("s", "BadClearance", terrain, [
    new PlacedBuilding("b1", house, 1000, 1000, 1000, 0, "", -100)
  ]).isErr());
  Expect.that(Site.create("s", "BadSep", terrain, [
    new PlacedBuilding("b1", house, 1000, 1000, 1000)
  ], null, null, null, null, null, null, "excavation", null, -50).isErr());
}
