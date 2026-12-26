import archkit.DoorBlueprint;
import archkit.WindowBlueprint;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.geometry.LiveModel;
import bimkit.geometry.OpeningDefinition;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.CompiledBlueprintCache;
import componentkit.Blueprint;
import componentkit.BlueprintHash;
import std.expression.Value;
import std.test.Expect;
import std.time.Instant;

function makeWindowBp(widthMm:Float = 1200.0, heightMm:Float = 1200.0, wallDepthMm:Float = 200.0):Blueprint {
  return WindowBlueprint.descriptor().build([
    "width" => Number(widthMm, "length"),
    "height" => Number(heightMm, "length"),
    "sill" => Number(900.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "sillThickness" => Number(40.0, "length"),
    "sillProjection" => Number(50.0, "length"),
    "mullions" => Number(0.0, ""),
    "transoms" => Number(0.0, ""),
    "operation" => Text("fixed"),
    "frameFinish" => Text("aluminium")
  ], WindowBlueprint.host(wallDepthMm, null, null, "south")).unwrap();
}

function makeDoorBp(widthMm:Float = 900.0, heightMm:Float = 2100.0, wallDepthMm:Float = 200.0):Blueprint {
  return DoorBlueprint.descriptor().build([
    "width" => Number(widthMm, "length"),
    "height" => Number(heightMm, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "thresholdHeight" => Number(0.0, "length"),
    "operation" => Text("hinged"),
    "hingeSide" => Text("left"),
    "swing" => Text("inward"),
    "finish" => Text("timber")
  ], DoorBlueprint.host(wallDepthMm, null, null, "south")).unwrap();
}

function makeCabinetBp(kind:String = "base", widthMm:Float = 600.0, doorStyle:String = "slab"):Blueprint {
  return KitchenCabinetBlueprint.descriptor().build([
    "kind" => Text(kind),
    "width" => Number(widthMm, "length"),
    "depth" => Number(600.0, "length"),
    "height" => Number(720.0, "length"),
    "plinthHeight" => Number(150.0, "length"),
    "doorStyle" => Text(doorStyle),
    "facing" => Text("south")
  ]).unwrap();
}

function makeHouse(id:String, windowCount:Int, wallLength:Int = 12000, windowWidth:Int = 1000,
    extraWideWindow:Bool = false, secondWallGap:Int = 0):Building {
  final assembly = new Assembly("ext", "Exterior", 200, [new Layer("core", "Masonry", 200)]);
  final southOpenings:Array<Opening> = [];
  for (i in 0...windowCount) {
    southOpenings.push(new Opening('win-$i', 'Window $i', "window", 400 + i * 1600, windowWidth, 1200, 900, 55, 0, 0,
      "fixed", frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50));
  }
  if (extraWideWindow) {
    southOpenings.push(new Opening("win-wide", "Wide Window", "window", 400 + windowCount * 1600, 1500, 1200, 900, 55,
      0, 0, "fixed", frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50));
  }
  final northOpenings:Array<Opening> = [
    new Opening("door-1", "Entry Door", "door", 800, 900, 2100, 0, 55, 0, 0, "single", frameFinish: "timber",
      frameDepth: 90),
    new Opening("door-2", "Garden Door", "door", 3200, 900, 2100, 0, 55, 0, 0, "single", frameFinish: "timber",
      frameDepth: 90)
  ];
  if (secondWallGap > 0) {
    northOpenings.push(new Opening("win-gap", "Gapped Window", "window", 5600, windowWidth, 1200, 900, 55, 0, 0,
      "fixed", frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50,
      installationGap: secondWallGap));
  }
  final southWall = new Wall("w-south", "South Wall", "", "", "", assembly, 0, 0, false, wallLength, southOpenings, 0,
    0);
  final northWall = new Wall("w-north", "North Wall", "", "", "", assembly, 0, 6000, false, wallLength, northOpenings,
    0, 0);
  final storey = new Storey("g0", "Ground", 0, 3000, 3000, [], [], [], [southWall, northWall]);
  return Building.create(id, 'Building $id', [storey]).unwrap();
}

function expectSameBounds(ba:CadKit.Bounds, bb:CadKit.Bounds):Void {
  Expect.that(Math.abs(ba.get_min().get_x() - bb.get_min().get_x()) < 1e-3);
  Expect.that(Math.abs(ba.get_min().get_y() - bb.get_min().get_y()) < 1e-3);
  Expect.that(Math.abs(ba.get_min().get_z() - bb.get_min().get_z()) < 1e-3);
  Expect.that(Math.abs(ba.get_max().get_x() - bb.get_max().get_x()) < 1e-3);
  Expect.that(Math.abs(ba.get_max().get_y() - bb.get_max().get_y()) < 1e-3);
  Expect.that(Math.abs(ba.get_max().get_z() - bb.get_max().get_z()) < 1e-3);
}

function expectSameBoundsAndVolume(a:cadkit.Shape, b:cadkit.Shape):Void {
  Expect.that(Math.abs(a.volume() - b.volume()) < 1e-3);
  expectSameBounds(a.bounds(), b.bounds());
}

@:test function cacheDeduplicatesIdenticalWindowsDoorsAndCabinetsWithIndependentClones():Void {
  final cache = new CompiledBlueprintCache();
  defer cache.dispose();

  final winBp = makeWindowBp(1200.0, 1200.0, 200.0);
  final baselineWin = BlueprintCompiler.compile(winBp).unwrap();
  defer baselineWin.close();

  // Compile 6 identical windows through OpeningDefinition.compileBlueprint(..., cache).
  final ownedWindows:Array<CompiledBlueprint> = [];
  for (_ in 0...6) {
    final compiled = OpeningDefinition.compileBlueprint(winBp, cache).unwrap();
    ownedWindows.push(compiled);
  }
  Expect.equal(cache.misses, 1);
  Expect.equal(cache.hits, 5);
  Expect.equal(cache.size(), 1);

  for (compiled in ownedWindows) {
    expectSameBoundsAndVolume(compiled.part.shape, baselineWin.part.shape);
    Expect.that(compiled.port("opening") != null);
    Expect.equal(compiled.blueprintHash, BlueprintHash.digest(winBp));
  }

  // Closing every caller-owned clone must NEVER close the cached native handle.
  for (compiled in ownedWindows) compiled.close();
  final borrowedWin = cache.get(BlueprintHash.digest(winBp)) ?? throw new Exception("Expected cached window");
  Expect.that(!borrowedWin.isClosed());
  Expect.that(Math.abs(borrowedWin.volume() - baselineWin.part.volume()) < 1e-3);
  expectSameBounds(borrowedWin.bounds(), baselineWin.part.shape.bounds());

  // Compile 6 identical kitchen cabinets through CompiledBlueprintCache.
  cache.resetStats();
  final cabBp = makeCabinetBp("base", 600.0, "slab");
  final baselineCab = BlueprintCompiler.compile(cabBp).unwrap();
  defer baselineCab.close();

  final clonedParts = [for (_ in 0...6) cache.clonePart(cabBp).unwrap()];
  Expect.equal(cache.misses, 1);
  Expect.equal(cache.hits, 5);
  Expect.equal(cache.size(), 2);

  for (part in clonedParts) {
    expectSameBoundsAndVolume(part.shape, baselineCab.part.shape);
    part.close();
  }
  final borrowedCab = cache.get(BlueprintHash.digest(cabBp)) ?? throw new Exception("Expected cached cabinet");
  Expect.that(!borrowedCab.isClosed());
  Expect.that(Math.abs(borrowedCab.volume() - baselineCab.part.volume()) < 1e-3);
  expectSameBounds(borrowedCab.bounds(), baselineCab.part.shape.bounds());

  // Compile 4 identical doors through getOrCompileOpening.
  cache.resetStats();
  final doorBp = makeDoorBp(900.0, 2100.0, 200.0);
  final firstDoor = cache.getOrCompileOpening(doorBp).unwrap();
  for (_ in 0...3) {
    final again = cache.getOrCompileOpening(doorBp).unwrap();
    Expect.that(again == firstDoor);
  }
  Expect.equal(cache.misses, 1);
  Expect.equal(cache.hits, 3);
  Expect.equal(cache.size(), 3);
}

@:test function parameterChangeProducesNewHashMissAndUpdatedGeometry():Void {
  final cache = new CompiledBlueprintCache();
  defer cache.dispose();

  final win1200 = makeWindowBp(1200.0, 1200.0, 200.0);
  final win1500 = makeWindowBp(1500.0, 1200.0, 200.0);
  Expect.that(BlueprintHash.digest(win1200) != BlueprintHash.digest(win1500));

  final c1200 = cache.getOrCompileOpening(win1200).unwrap();
  final vol1200 = c1200.volume();
  Expect.equal(cache.misses, 1);
  Expect.equal(cache.hits, 0);

  final c1500 = cache.getOrCompileOpening(win1500).unwrap();
  final vol1500 = c1500.volume();
  Expect.equal(cache.misses, 2);
  Expect.equal(cache.hits, 0);
  Expect.that(vol1500 > vol1200);
  Expect.that(Math.abs(c1500.bounds().get_max().get_x() - 1500.0) < 0.05);

  // Re-querying original 1200mm window hits the cache and keeps exact geometry.
  final c1200Again = cache.getOrCompileOpening(win1200).unwrap();
  Expect.equal(cache.misses, 2);
  Expect.equal(cache.hits, 1);
  Expect.that(Math.abs(c1200Again.volume() - vol1200) < 1e-3);

  // Kitchen cabinet parameter change also produces a new hash & updated volume.
  final cab600 = makeCabinetBp("base", 600.0, "slab");
  final cab900 = makeCabinetBp("base", 900.0, "slab");
  Expect.that(BlueprintHash.digest(cab600) != BlueprintHash.digest(cab900));
  final cc600 = cache.getOrCompile(cab600).unwrap();
  final cc900 = cache.getOrCompile(cab900).unwrap();
  final fresh900 = BlueprintCompiler.compile(cab900).unwrap();
  defer fresh900.close();
  Expect.equal(cache.misses, 4);
  Expect.that(cc900.volume() > cc600.volume());
  Expect.that(Math.abs(cc900.volume() - fresh900.part.volume()) < 1e-3);
  expectSameBounds(cc900.bounds(), fresh900.part.shape.bounds());
  final cabBounds600 = cc600.bounds();
  final cabBounds900 = cc900.bounds();
  Expect.that((cabBounds900.get_max().get_x() - cabBounds900.get_min().get_x())
    > (cabBounds600.get_max().get_x() - cabBounds600.get_min().get_x()));
}

@:test function liveModelDeduplicatesWithinBuildingAndSharesAcrossSiteBuildings():Void {
  // 1. Standalone LiveModel with 6 identical windows + 2 identical doors compiles each once.
  final singleHouse = makeHouse("house-solo", 6);
  final solo = new LiveModel(singleHouse);
  defer solo.close();
  Expect.equal(solo.blueprintCache.misses, 2);
  Expect.equal(solo.blueprintCache.size(), 2);
  final firstWinVol = solo.element("win-0").shape().volume();
  for (i in 1...6) {
    Expect.that(Math.abs(solo.element('win-$i').shape().volume() - firstWinVol) < 1e-3);
  }

  // 2. Shared session cache across 3 buildings (SiteSession pattern): buildings 2 & 3 hit cache.
  final shared = new CompiledBlueprintCache();
  defer shared.dispose();

  final b1 = new LiveModel(makeHouse("site-h1", 4), shared);
  Expect.equal(shared.misses, 2);
  Expect.equal(shared.hits, 0);
  Expect.equal(shared.size(), 2);

  final b2 = new LiveModel(makeHouse("site-h2", 4), shared);
  Expect.equal(shared.misses, 2);
  Expect.equal(shared.hits, 2);
  Expect.equal(shared.size(), 2);

  final b3 = new LiveModel(makeHouse("site-h3", 4, 14000, 1000, true), shared);
  Expect.equal(shared.misses, 3);
  Expect.equal(shared.hits, 4);
  Expect.equal(shared.size(), 3);

  // Closing individual buildings must NOT dispose the caller-owned shared cache.
  b1.close();
  b2.close();
  Expect.that(!shared.closed);
  Expect.equal(shared.size(), 3);
  for (hash in b3.activeBlueprintHashes()) {
    final entry = shared.get(hash) ?? throw new Exception('Missing retained hash $hash');
    Expect.that(!entry.isClosed());
    Expect.that(entry.volume() > 0.0);
  }

  // Simulate SiteSession reload where b3 drops the extra wide window and prunes unretained entries.
  final b3Reloaded = new LiveModel(makeHouse("site-h3", 4), shared);
  defer b3Reloaded.close();
  Expect.equal(shared.misses, 3);
  Expect.equal(shared.hits, 6);
  b3.close();

  final evicted = shared.retainHashList(b3Reloaded.activeBlueprintHashes());
  Expect.equal(evicted, 1);
  Expect.equal(shared.size(), 2);
  for (hash in b3Reloaded.activeBlueprintHashes()) {
    final entry = shared.get(hash) ?? throw new Exception('Missing retained hash $hash');
    Expect.that(!entry.isClosed());
  }
}

@:test function liveModelWallMoveAndHotReloadReuseCacheAndPruneUnretained():Void {
  final sessionCache = new CompiledBlueprintCache();
  defer sessionCache.dispose();

  final live = new LiveModel(makeHouse("arch-1", 4, 12000, 1000), sessionCache);
  defer live.close();
  Expect.equal(sessionCache.misses, 2);
  Expect.equal(sessionCache.hits, 0);

  // Moving/extending a wall without changing openings causes zero blueprint recompilations.
  live.apply(makeHouse("arch-1", 4, 13500, 1000));
  Expect.equal(sessionCache.misses, 2);

  // Adding a window with identical blueprint hash but different installationGap (different Definition cutKey)
  // hits the CompiledBlueprintCache instead of recompiling via BlueprintCompiler.
  live.apply(makeHouse("arch-1", 4, 13500, 1000, false, 15));
  Expect.equal(sessionCache.misses, 2);
  Expect.equal(sessionCache.hits, 1);

  // Resizing windows produces a new hash & miss, then pruning disposes the stale 1000mm window entry.
  live.apply(makeHouse("arch-1", 4, 13500, 1400));
  Expect.equal(sessionCache.misses, 3);
  final evicted = sessionCache.retainHashList(live.activeBlueprintHashes());
  Expect.equal(evicted, 1);
  Expect.equal(sessionCache.size(), 2);
  for (hash in live.activeBlueprintHashes()) {
    final entry = sessionCache.get(hash) ?? throw new Exception('Missing retained hash $hash');
    Expect.that(!entry.isClosed());
  }
}

@:test function evictionPruningClearAndIdempotentDisposeCloseHandlesCleanly():Void {
  final cache = new CompiledBlueprintCache();

  final winBp = makeWindowBp(1100.0, 1200.0, 200.0);
  final doorBp = makeDoorBp(900.0, 2100.0, 200.0);
  final cabBp = makeCabinetBp("sink_base", 800.0, "shaker");

  final winHash = BlueprintHash.digest(winBp);
  final doorHash = BlueprintHash.digest(doorBp);
  final cabHash = BlueprintHash.digest(cabBp);

  final winCompiled = cache.getOrCompileOpening(winBp).unwrap();
  final doorCompiled = cache.getOrCompileOpening(doorBp).unwrap();
  final cabCompiled = cache.getOrCompile(cabBp).unwrap();
  Expect.equal(cache.size(), 3);

  // Evict single entry: native handle closes, second evict is a safe no-op.
  Expect.that(cache.evict(cabHash));
  Expect.that(!cache.evict(cabHash));
  Expect.that(cabCompiled.isClosed());
  Expect.that(!cache.contains(cabHash));
  Expect.equal(cache.size(), 2);
  Expect.equal(cache.evictions, 1);

  // Retain only winHash: doorCompiled closes, winCompiled remains open and valid.
  final retained = new Map<String, Bool>();
  retained.set(winHash, true);
  final pruned = cache.retainHashes(retained);
  Expect.equal(pruned, 1);
  Expect.that(doorCompiled.isClosed());
  Expect.that(!cache.contains(doorHash));
  Expect.that(!winCompiled.isClosed());
  Expect.that(winCompiled.volume() > 0.0);
  Expect.equal(cache.size(), 1);

  // Clear closes all remaining entries while leaving cache reusable.
  final cleared = cache.clear();
  Expect.equal(cleared, 1);
  Expect.that(winCompiled.isClosed());
  Expect.equal(cache.size(), 0);
  Expect.that(!cache.closed);

  // Re-populate after clear, then dispose twice idempotently (zero double-free).
  final winAgain = cache.getOrCompileOpening(winBp).unwrap();
  Expect.that(!winAgain.isClosed());
  Expect.equal(cache.size(), 1);

  cache.dispose();
  cache.close();
  cache.dispose();
  Expect.that(cache.closed);
  Expect.that(winAgain.isClosed());
  Expect.equal(cache.size(), 0);
  Expect.that(cache.getOrCompile(winBp).isErr());
  Expect.that(cache.getOrCompileOpening(winBp).isErr());
}

@:test function cachedCompilationAvoidsRepeatedOcctWork():Void {
  final winBp = makeWindowBp(1200.0, 1200.0, 200.0);
  final cabBp = makeCabinetBp("base", 600.0, "slab");

  // Uncached: 6 windows + 6 cabinets = 12 full BlueprintCompiler.compile calls.
  final uncachedStart = Instant.now();
  for (_ in 0...6) {
    final w = OpeningDefinition.compileBlueprint(winBp).unwrap();
    w.close();
    final c = BlueprintCompiler.compile(cabBp).unwrap();
    c.close();
  }
  final uncachedMs = uncachedStart.elapsed() * 1000.0;

  // Cached: 2 misses + 10 hits (borrow path).
  final cache = new CompiledBlueprintCache();
  defer cache.dispose();
  final cachedStart = Instant.now();
  for (_ in 0...6) {
    final w = cache.getOrCompileOpening(winBp).unwrap();
    Expect.that(w.volume() > 0.0);
    final c = cache.getOrCompile(cabBp).unwrap();
    Expect.that(c.volume() > 0.0);
  }
  final cachedMs = cachedStart.elapsed() * 1000.0;

  Expect.equal(cache.misses, 2);
  Expect.equal(cache.hits, 10);
  Expect.that(uncachedMs > 0.0 && cachedMs > 0.0);
}

@:test function boundedLruEvictionRespectsPinsAndDisposesOldest():Void {
  final w1 = makeWindowBp(1000.0, 1200.0, 200.0);
  final w2 = makeWindowBp(1100.0, 1200.0, 200.0);
  final w3 = makeWindowBp(1200.0, 1200.0, 200.0);
  final h1 = BlueprintHash.digest(w1);
  final h2 = BlueprintHash.digest(w2);
  final h3 = BlueprintHash.digest(w3);

  final cache = new CompiledBlueprintCache(2);
  defer cache.dispose();

  final v1 = cache.getOrCompileOpening(w1).unwrap();
  final v2 = cache.getOrCompileOpening(w2).unwrap();
  Expect.equal(cache.size(), 2);

  // Pin w1 so inserting w3 evicts w2 (oldest unpinned), keeping w1 live!
  cache.pin(h1);
  final v3 = cache.getOrCompileOpening(w3).unwrap();
  Expect.equal(cache.size(), 2);
  Expect.that(cache.contains(h1) && !v1.isClosed());
  Expect.that(!cache.contains(h2) && v2.isClosed());
  Expect.that(cache.contains(h3) && !v3.isClosed());
  Expect.equal(cache.evictions, 1);

  // Unpin w1, touch w3, then insert w2 again -> evicts w1 (now oldest unpinned).
  cache.unpin(h1);
  Expect.that(cache.get(h3) != null);
  final v2Again = cache.getOrCompileOpening(w2).unwrap();
  Expect.equal(cache.size(), 2);
  Expect.that(!cache.contains(h1) && v1.isClosed());
  Expect.that(cache.contains(h2) && !v2Again.isClosed());
  Expect.that(cache.contains(h3) && !v3.isClosed());
  Expect.equal(cache.evictions, 2);
}
