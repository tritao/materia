package app;

import FoamCutter;
import FoamCutterHeating;
import app.WireCuttingStock.WireStockPose;
import app.WireGuideObserver.WireGuideSample;
import materia.project.SceneWireCutting;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import processkit.foam.WireFoamThermalModel;
import processkit.session.AssemblyRobot;
import spatialkit.Vec3;
import stockkit.CutMove;
import stockkit.StockAxis;
import stockkit.StockInterval;
import stockkit.WireSweep;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

/** Native removal tests, independent of planning/controller position targets. */
class WireCuttingStockTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function raySignature(intervals:Array<StockInterval>):String return [
    for (interval in intervals)
      '${interval.lo}:${interval.hi}:${interval.loSource}:${interval.hiSource}:'
      + '${interval.loNormal.join(",")}:${interval.hiNormal.join(",")}'
  ].join("|");

  static function raysSignature(rays:Array<Array<StockInterval>>):String
    return [for (ray in rays) raySignature(ray)].join(";");

  public static function runDefault():Void {
    var cutter = new FoamCutter();
    var job = FoamCutterHeating.sceneJob(cutter, "M2", ["foam"], 0.5, new WireFoamThermalModel(0.2, 160, true));
    run(job);
  }

  public static function run(original:SceneWireCutting):Void {
    checks = 0;
    var job = SceneWireCuttingCodec.decode(SceneWireCuttingCodec.encode(original));
    job.wires = [job.wires[0]];
    job.wires[0].thermal.resistance = 10;
    job.wires[0].thermal.coefficient = 0;
    job.wires[0].thermal.capacity = 1;
    job.wires[0].thermal.loss = 0.1;
    job.wires[0].thermal.referenceCelsius = 20;
    job.supply.maxVolts = 20;
    job.supply.ratedCurrent = 10;
    job.supply.ambient = 20;
    job.heatTransfer.conductancePerLength = 0.2;
    job.heatTransfer.cuttingOnsetCelsius = 60;
    var configuration = new WireCutConfiguration(job), center = [0.015, 0.03, 0.035];
    var positions:Array<Float> = [];
    for (z in [0.03, 0.04]) for (y in [0.02, 0.04]) for (x in [0.01, 0.02]) positions = positions.concat([x, y, z]);
    var indices = [
      0,
      2,
      3,
      0,
      3,
      1,
      4,
      5,
      7,
      4,
      7,
      6,
      0,
      1,
      5,
      0,
      5,
      4,
      2,
      6,
      7,
      2,
      7,
      3,
      0,
      4,
      6,
      0,
      6,
      2,
      1,
      3,
      7,
      1,
      7,
      5
    ];
    var source:StockSource = {
      occurrence: "foam-test",
      minimum: [0.01, 0.02, 0.03],
      maximum: [0.02, 0.04, 0.04],
      center: center,
      density: 20,
      mesh: {positions: positions, indices: indices}
    };
    var pose:WireStockPose = {position: [0.3, 0.2, 0.5], rotation: [0, Math.sqrt(0.5), 0, Math.sqrt(0.5)]};
    var loaded:WireCutJob = {specification: job, stockSources: [source], target: source.mesh};
    movingMaterial(loaded, configuration, pose);
    retainedFringes(loaded, configuration, pose);
    witnessedSplit(loaded, configuration, pose);
    unresolvedTransverse(loaded, configuration, pose);
    var cut = new WireCuttingStock(loaded, configuration, [pose], 0.001), plant = configuration.newPlant();
    function observe(x:Float, time:Float, z:Float = 0):Array<WireGuideSample> {
      var points:Array<Float> = [];
      for (y in [-0.03, 0.03]) {
        var rotated = AssemblyRobot.rotate(pose.rotation, [x + center[0], y + center[1], center[2] + z]);
        points = points.concat([for (i in 0...3) rotated[i] + pose.position[i]]);
      }
      return [{positions: points, velocities: [0, 0, 0, 0, 0, 0], time: time, seconds: 1}];
    }
    function follow(x:Float, time:Float):Void cut.follow(observe(x, time), plant, Cut, 7, new Provenance(7, 1, 0));
    try {
      var initial = cut.stocks[0].stock.volume();
      check(initial > 1e-6 && initial < 3e-6, "source triangles retain SI volume in a shifted CAD frame");
      follow(-0.008, 0);
      plant.step(0, 1);
      follow(0, 1);
      check(cut.removed == 0 && !plant.canCut(0), "a powered cold crossing removes nothing");
      check(Math.abs(cut.contactLengths[0] - (0.02 + job.wires[0].diameter)) < 1e-9,
        "rotated remaining-stock exposure includes physical-radius Euclidean end contact: " + cut.contactLengths[0]);
      plant.step(20, 0.5);
      check(plant.canCut(0), "explicit synthetic thermal model reaches cutting temperature");
      plant.step(0, 0);
      follow(0.008, 2);
      check(cut.removed > 0 && cut.removed < initial / 4, "residual heat cuts the newly observed half of the block");
      check(cut.stocks[0].stock.history.length > 0 && cut.stocks[0].stock.history[0].provenance.line == 7,
        "wire slabs retain source provenance");
      var half = cut.removed;
      follow(0.008, 2);
      check(cut.removed == half, "the same observation cannot cut twice");
      plant.setConnected(0, false);
      follow(-0.008, 3);
      check(cut.removed == half && cut.contactLengths[0] == 0, "a broken wire neither cuts nor adds foam heat load");
      plant.setConnected(0, true);
      follow(-0.008, 4);
      check(cut.removed == half, "repair while stationary does not replay the broken traverse");
      follow(0.008, 5);
      check(cut.removed > half * 1.8,
        "repair does not bridge the earlier cold or broken interval; only the new hot traverse cuts it");
      check(cut.stocks[0].stock.components().length == 2, "a sub-grid hot kerf separates the offcut");
      WireOffcutPhysicsTests.run(loaded, configuration, pose, cut.stocks[0].stock.history);
      check(cut.stocks[0].deviation().gouge > 0, "stock/target deviation records the actual heated removal");
      check(cut.stocks[0].target != null, "the target shares the stock lattice for deviation presentation");
      var geometry = cut.stocks[0].geometry();
      check(geometry != null, "heated stock can be contoured through the native preview worker");
      var originalPiece = cut.stocks[0], originalStock = originalPiece.stock;
      var candidate = cut.prepareSplit(originalPiece);
      check(candidate != null && candidate.parts.length == 2, "A prepared offcut split retains both native components");
      if (candidate == null) throw "Split disappeared";
      candidate.parts.truncate(0);
      check(candidate.parts.length == 2, "Prepared pieces do not expose the owned array");
      check(cut.stocks.length == 1 && originalStock.components().length == 2,
        "Preparing a split does not mutate current material ownership");
      var total = 0.0;
      for (part in candidate.parts) {
        check(part.stock.components().length == 1, "Every candidate owns precisely its native connected material");
        check(part.stock.history.length == originalStock.history.length, "Split pieces retain source-picking history");
        total += part.stock.massProperties(part.density).mass;
      }
      check(Math.abs(total - originalStock.massProperties(originalPiece.density).mass) < 1e-18,
        "Splitting preserves actual represented mass");
      candidate.dispose();
      check(cut.stocks.length == 1 && originalStock.components().length == 2,
        "Abandoning candidates preserves live material");
      candidate = cut.prepareSplit(originalPiece);
      if (candidate == null) throw "Split disappeared";
      follow(-0.008, 6);
      var stale = false;
      try cut.commitSplit(candidate) catch (_:Exception) stale = true;
      check(stale && cut.stocks.length == 1, "A source history change refuses stale offcut publication");
      candidate.dispose();
      candidate = cut.prepareSplit(originalPiece);
      if (candidate == null) throw "Split disappeared";
      candidate.parts[0].stock.cut([originalStock.history[0]]);
      stale = false;
      try cut.commitSplit(candidate) catch (_:Exception) stale = true;
      check(stale && cut.stocks.length == 1, "An edited candidate cannot replace live material");
      candidate.dispose();
      candidate = cut.prepareSplit(originalPiece);
      if (candidate == null) throw "Split disappeared";
      var originalBodyPose = originalPiece.bodyPose(), movedBody = originalBodyPose.position.copy();
      movedBody[2] += 0.001;
      originalPiece.setBodyPose(movedBody, originalBodyPose.rotation);
      stale = false;
      try cut.commitSplit(candidate) catch (_:Exception) stale = true;
      check(stale && cut.stocks.length == 1, "A moved source refuses a stale split pose");
      candidate.dispose();
      originalPiece.setBodyPose(originalBodyPose.position, originalBodyPose.rotation);
      candidate = cut.prepareSplit(originalPiece);
      if (candidate == null) throw "Split disappeared";
      var beforeSplit = cut.removed, beforeSlabs = cut.slabCount, beforeBatches = cut.nativeCutBatches;
      cut.commitSplit(candidate);
      candidate.dispose();
      check(cut.stocks.length == 2 && cut.removed == beforeSplit && cut.slabCount == beforeSlabs
        && cut.nativeCutBatches == beforeBatches,
        "Publishing pieces preserves accumulated removal and dispatch counters");
      stale = false;
      try originalStock.volume() catch (_:Exception) stale = true;
      check(stale, "Retired aggregate material cannot be read as stale live stock");
      for (part in cut.stocks) {
        check(part.target != null && part.deviation().gouge > 0,
          "Each piece owns a valid independent reference snapshot");
        var body = part.bodyPose();
        part.setBodyPose(body.position, body.rotation);
        var roundTrip = part.bodyPose();
        for (i in 0...3) check(Math.abs(roundTrip.position[i] - body.position[i]) < 1e-15,
          "Centred CAD and body frames round-trip");
        body.position[2] += 0.1;
        part.setBodyPose(body.position, body.rotation);
        body.position[2] += 1;
        check(Math.abs(part.bodyPose().position[2] - roundTrip.position[2] - 0.1) < 1e-15,
          "Piece poses copy caller-owned arrays");
      }
      follow(0, 7);
      check(cut.contactLengths[0] == 0, "Exposure follows moved pieces instead of the retired raw solid");
      // The move itself is now a physical relative sweep, not an unobserved
      // teleport. Its removal is legitimate; a following stationary sample
      // must neither replay it nor cut the retired aggregate.
      var movedRemoval = cut.removed;
      follow(0, 8);
      check(cut.removed == movedRemoval, "stationary observation cannot replay a piece's preceding motion");
      cut.reset();
      check(cut.removed == 0 && cut.stocks.length == 1 && cut.stocks[0].stock.history.length == 0
        && Math.abs(cut.stocks[0].stock.volume() - initial) < 1e-15,
        "reset restores native material, history and observer state");
      // A corner and retrace keep each observed slab, and every thermal query
      // must agree before native material catches up with the pending buffer.
      var immediate = new WireCuttingStock(loaded, configuration, [pose], 0.001, 0);
      var buffered = new WireCuttingStock(loaded, configuration, [pose], 0.001);
      var immediatePlant = configuration.newPlant(), bufferedPlant = configuration.newPlant();
      try {
        immediatePlant.step(20, 0.5);
        bufferedPlant.step(20, 0.5);
        var path:Array<Array<Float>> = [];
        for (i in 0...81) path.push([-0.004 + i * 0.0001, 0.0]);
        for (i in 1...21) path.push([0.004, i * 0.0001]);
        for (i in 1...81) path.push([0.004 - i * 0.0001, 0.002]);
        for (i in 1...81) path.push([-0.004 + i * 0.0001, 0.002]);
        var sawBuffer = false;
        for (i in 0...path.length) {
          var samples = observe(path[i][0], i * 0.02, path[i][1]), provenance = new Provenance(10 + i, 1, 0);
          immediate.follow(samples, immediatePlant, i % 3 == 0 ? Rapid : Cut, i, provenance);
          buffered.follow(samples, bufferedPlant, i % 3 == 0 ? Rapid : Cut, i, provenance);
          check(immediate.contactLengths[0] == buffered.contactLengths[0],
            "Buffered cuts preserve exact contact through corners and retrace");
          check(buffered.pendingSlabs <= 128, "Pending slabs are bounded");
          sawBuffer = sawBuffer || buffered.pendingSlabs > 0;
          immediatePlant.step(0.02, 0.5);
          bufferedPlant.step(0.02, 0.5);
          check(immediatePlant.temperature(0) == bufferedPlant.temperature(0),
            "Buffered contact preserves every thermal step");
        }
        check(sawBuffer, "Small guide advances really buffer cutting slabs");
        check(buffered.nativeCutBatches * 2 < immediate.nativeCutBatches,
          "Travel batching reduces native cut dispatches");
        var expected = immediate.removed, actual = buffered.removed;
        check(buffered.pendingSlabs == 0, "Final removal metrics flush the tail");
        check(Math.abs(expected - actual) < 1e-18, "Batched removal retains total measured volume");
        var a = immediate.stocks[0].stock, b = buffered.stocks[0].stock;
        check(a.history.length == b.history.length && a.history.length == buffered.slabCount,
          "Every slab remains in native history");
        for (i in 0...a.history.length)
          check(a.history[i].provenance.line == b.history[i].provenance.line && a.history[i].kind == b.history[i].kind,
            "Batched slabs preserve operation provenance and rapid diagnostics");
        check(immediate.rapidContacts == buffered.rapidContacts,
          "Batched rapid-contact reports retain per-move semantics");
        for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
          var grid = a.lattice.grid(axis);
          for (j in 0...grid.countV) for (i in 0...grid.countU)
            check(raySignature(a.ray(i, j, axis)) == raySignature(b.ray(i, j, axis)),
            "Batched stock depths, normals and source IDs match immediate cutting");
        }
        // Reset with an actual pending tail must discard it without replay.
        buffered.follow(observe(0.0041, path.length * 0.02, 0.002), bufferedPlant, Cut, 0, new Provenance(0, 0, 0));
        check(buffered.pendingSlabs > 0, "Reset fixture has an unflushed tail");
        buffered.reset();
        check(buffered.pendingSlabs == 0 && buffered.slabCount == 0 && buffered.removed == 0
          && Math.abs(buffered.stocks[0].stock.volume() - initial) < 1e-15,
          "Reset discards pending cuts and restores original material");
        var entry = buffered.stocks[0], first = a.history[0];
        entry.enqueue([for (_ in 0...128) first], 0);
        check(buffered.pendingSlabs == 0 && buffered.nativeCutBatches == 1,
          "The slab-count bound dispatches even without travel");
        entry.enqueue([first], 0);
        check(buffered.pendingSlabs == 1, "A stock read fixture has pending material");
        entry.stock.volume();
        check(buffered.pendingSlabs == 0, "Native stock access flushes pending material");
        entry.enqueue([first], 0);
        entry.requestPreview();
        check(buffered.pendingSlabs == 0, "Owner preview snapshots flush pending material");
        entry.enqueue([first], 0);
        entry.deviation();
        check(buffered.pendingSlabs == 0, "Target deviation includes pending material");
        // Force the pending query past its budget while the immediate query
        // fits. It must flush and retry only this typed resource-limit case.
        var points = observe(-0.004, 0)[0].positions;
        var start = entry.local(points.slice(0, 3)), end = entry.local(points.slice(3, 6));
        var budget = entry.stock.segmentExposure(start, end, 0).work, batches = buffered.nativeCutBatches;
        entry.enqueue([for (_ in 0...20) first], 0);
        entry.exposure(start, end, 0, budget);
        check(buffered.pendingSlabs == 0 && buffered.nativeCutBatches == batches + 1,
          "An exhausted pending-query budget flushes exact slabs and retries");
      } catch (error:Exception) {
        immediate.dispose();
        buffered.dispose();
        throw error;
      }
      immediate.dispose();
      buffered.dispose();
      var thinSource:StockSource = {
        occurrence: "thin-fringes",
        minimum: [0.01, 0.02, 0.03],
        maximum: [0.0101, 0.04, 0.04],
        center: [0.01005, 0.03, 0.035],
        density: 20,
        mesh: {
          positions: [
            for (i in 0...positions.length) i % 3 == 0 ? (positions[i] < 0.015 ? 0.01 : 0.0101) : positions[i]
          ],
          indices: indices
        }
      };
      var thin = new WireCuttingStock({specification: job, stockSources: [thinSource], target: null},
        configuration, [pose], 0.001);
      try {
        check(thin.stocks[0].stock.volume() == 0 && thin.stocks[0].stock.components().length > 1,
          "Thin source has transverse material without invented Z mass");
        var refused = false;
        try thin.prepareSplit(thin.stocks[0]) catch (_:Exception) refused = true;
        check(refused && thin.stocks.length == 1,
          "Unresolved transverse fragments refuse physical splitting without removing material");
      } catch (error:Exception) {
        thin.dispose();
        throw error;
      }
      thin.dispose();
      // Repeated/overlapping fixed stock must not multiply the wire's thermal length.
      var both:WireCutJob = {specification: job, stockSources: [source, source], target: null};
      var duplicate = new WireCuttingStock(both, configuration, [pose, pose], 0.001);
      try {
        duplicate.follow(observe(0, 0), plant, Cut, 0, new Provenance(0, 0, 0));
        check(Math.abs(duplicate.contactLengths[0] - (0.02 + job.wires[0].diameter)) < 1e-9,
          "overlapping stock exposures are unioned before thermal loading");
      } catch (error:Exception) {
        duplicate.dispose();
        throw error;
      }
      duplicate.dispose();
    } catch (error:Exception) {
      cut.dispose();
      throw error;
    }
    cut.dispose();
    println('Wire stock native tests passed ($checks assertions)');
  }

  static function movingMaterial(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    var cuts = [for (_ in 0...4) new WireCuttingStock(loaded, configuration, [pose], 0.001, 0)];
    var plants = [for (_ in cuts) configuration.newPlant()];
    function guides(x:Float, time:Float):Array<WireGuideSample> {
      var points:Array<Float> = [];
      for (y in [-0.03, 0.03]) {
        var p = AssemblyRobot.rotate(pose.rotation,
          [x + loaded.stockSources[0].center[0], y + loaded.stockSources[0].center[1],
          loaded.stockSources[0].center[2]]);
        for (i in 0...3) points.push(p[i] + pose.position[i]);
      }
      return [{positions: points, velocities: [0, 0, 0, 0, 0, 0], time: time, seconds: 1}];
    }
    function follow(index:Int, x:Float, time:Float):Void
      cuts[index].follow(guides(x, time), plants[index], Cut, 7, new Provenance(7, 0, 0));
    var origins = [for (cut in cuts) cut.stocks[0].bodyPose()];
    function move(index:Int, x:Float):Void {
      var delta = AssemblyRobot.rotate(pose.rotation, [x, 0, 0]), origin = origins[index];
      cuts[index].stocks[0].setBodyPose([for (i in 0...3) origin.position[i] + delta[i]], origin.rotation);
    }
    try {
      for (i in 0...3) plants[i].step(20, 0.5);
      for (i in 0...4) follow(i, -0.008, 0);
      follow(0, 0.008, 1);
      move(1, -0.016);
      follow(1, -0.008, 1);
      check(cuts[0].removed > 0 && Math.abs(cuts[1].removed - cuts[0].removed) < 1e-16,
        "moving material through a fixed hot wire matches the same relative traverse by the wire");
      move(2, 0.016);
      follow(2, 0.008, 1);
      check(cuts[2].removed == 0 && cuts[2].slabCount == 0,
        "material moving with the wire has no artificial relative sweep");
      move(3, -0.016);
      follow(3, -0.008, 1);
      plants[3].step(20, 0.5);
      follow(3, -0.008, 2);
      check(cuts[3].removed == 0 && cuts[3].slabCount == 0,
        "heating cannot replay material motion observed while cold");
      move(3, 0);
      follow(3, -0.008, 3);
      check(cuts[3].removed > 0, "new material motion after heating creates its actual relative sweep");
      var slabs = cuts[3].slabCount;
      plants[3].setConnected(0, false);
      move(3, -0.016);
      follow(3, -0.008, 4);
      plants[3].setConnected(0, true);
      follow(3, -0.008, 5);
      check(cuts[3].slabCount == slabs, "repair cannot replay material motion observed during a wire break");
      var piece = cuts[1].stocks[0], current = piece.bodyPose(), removed = cuts[1].removed;
      piece.setBodyPose(current.position, [0, 0, 0, 1]);
      var refused = false;
      try follow(1, -0.008, 2) catch (_:Exception) refused = true;
      check(refused && cuts[1].removed == removed,
        "an under-resolved material rotation refuses before publishing a slab");
    } catch (error:Exception) {
      for (cut in cuts) cut.dispose();
      throw error;
    }
    for (cut in cuts) cut.dispose();
  }

  static function witnessedSplit(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    var cutting = new WireCuttingStock(loaded, configuration, [pose], 0.001, 1);
    try {
      var original = cutting.stocks[0];
      var a = new Vec3(0, -0.02, 0), b = new Vec3(0, 0.02, 0);
      var available = original.exposure(a, b, 0.00005);
      var outside = new WireSweep(new Vec3(1, -0.02, 0), new Vec3(1, 0.02, 0),
        new Vec3(1.001, -0.02, 0), new Vec3(1.001, 0.02, 0), 0.0001, 0.000001);
      original.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(outside), Cut, 0, new Provenance(0, 0, 0))], 0);
      check(original.pendingSlabs == 1, "diagnostic fixture retains a pending outside-stock slab");
      var recovered = original.exposure(a, b, 0.00005, available.work);
      check(recovered.coveredLength == available.coveredLength && original.exposureBudgetFlushes == 1
        && cutting.exposureBudgetFlushes == 1 && original.pendingSlabs == 0,
        "exposure work recovery counts its exact flush without changing material contact");
      var front = new WireSweep(new Vec3(-0.006, -0.02, 0), new Vec3(-0.006, 0.02, 0),
        new Vec3(0.0046, -0.02, 0), new Vec3(0.0046, 0.02, 0), 0.0006, 0.000001);
      original.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(front), Cut, 1, new Provenance(1, 0, 0))], 1);
      var raw = original.stock.components(), volume = original.stock.volume();
      check(raw.length > 2 && [for (part in raw) if (part.volume > 0) part].length == 2,
        "rounded leading wire front has two represented pieces and unresolved raw fringes");
      var grids = [for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
        var grid = original.stock.lattice.grid(axis);
        {
          axis: axis, grid: grid, rays: original.stock.rays(0, 0, grid.countU, grid.countV, axis)
        };
      }];
      var held = cutting.prepareSplit(original, parts -> [[for (i in 0...parts.length) i]]);
      check(held == null && cutting.stocks.length == 1 && original.stock.volume() == volume,
        "unproved separation keeps exact source material in its existing aggregate");
      var invalid = false;
      try cutting.prepareSplit(original, parts -> [[0, 0], [1]]) catch (_:Exception) invalid = true;
      check(invalid && cutting.stocks.length == 1 && original.stock.volume() == volume,
        "invalid separation partitions refuse without publishing or dropping material");
      var mutated = false;
      try cutting.prepareSplit(original, parts -> {
        parts[0].setBodyPose([1, 2, 3], [0, 0, 0, 1]);
        return [[0], [1]];
      }) catch (_:Exception) mutated = true;
      check(mutated && cutting.stocks.length == 1 && original.stock.volume() == volume,
        "separation classification cannot mutate a candidate before publication");
      var split = cutting.prepareSplit(original);
      check(split != null && split.parts.length == 2 && cutting.stocks.length == 1,
        "geometry-witnessed split prepares two physical candidates without mutating source ownership");
      if (split == null) throw "Expected a proved material split";
      var candidates = split.parts, total = 0.0;
      for (candidate in candidates) {
        total += candidate.stock.volume();
        check(candidate.stock.components().length > 1, "each physical candidate retains its raw transverse fringes");
      }
      check(Math.abs(total - volume) < 1e-16, "proved grouping conserves represented mass");
      for (entry in grids) {
        var rays = [
          for (candidate in candidates) candidate.stock.rays(0, 0, entry.grid.countU, entry.grid.countV, entry.axis)
        ];
        for (i in 0...entry.rays.length) {
          var intervals = [for (piece in rays) for (interval in piece[i]) interval];
          intervals.sort((left, right) -> left.lo < right.lo ? -1 : left.lo > right.lo ? 1 : 0);
          var before = entry.rays[i];
          check(intervals.length == before.length, "split partitions every material interval on every axis");
          for (j in 0...before.length)
            check(intervals[j].lo == before[j].lo && intervals[j].hi == before[j].hi
              && intervals[j].loSource == before[j].loSource && intervals[j].hiSource == before[j].hiSource,
              "split preserves exact interval depths and cut sources");
        }
      }
      cutting.commitSplit(split);
      split.dispose();
      check(cutting.stocks.length == 2, "proved split publishes both independent materials");
      check(cutting.exposureBudgetFlushes == 1, "split retains the retired parent exposure-flush count exactly once");
      var lower = cutting.stocks[0];
      var recut = new WireSweep(new Vec3(0, -0.02, -0.006), new Vec3(0, 0.02, -0.006),
        new Vec3(0, -0.02, 0.006), new Vec3(0, 0.02, 0.006), 0.0001, 0.000001);
      lower.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(recut), Cut, 2, new Provenance(2, 0, 0))], 2);
      var again = cutting.prepareSplit(lower);
      check(again != null && again.parts.length == 2,
        "retained material can split again under its source history and discard masks");
      if (again == null) throw "Expected a proved repeated material split";
      cutting.commitSplit(again);
      again.dispose();
      check(cutting.stocks.length == 3, "second proved split retains the untouched sibling");
      check(cutting.exposureBudgetFlushes == 1, "repeated split cannot duplicate the retired exposure count");
      cutting.reset();
      check(cutting.exposureBudgetFlushes == 0, "material reset clears exposure-budget diagnostics");
    } catch (error:Exception) {
      cutting.dispose();
      throw error;
    }
    cutting.dispose();
  }

  static function unresolvedTransverse(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    var positions:Array<Float> = [], indices:Array<Int> = [];
    var faces = [
      0,
      2,
      3,
      0,
      3,
      1,
      4,
      5,
      7,
      4,
      7,
      6,
      0,
      1,
      5,
      0,
      5,
      4,
      2,
      6,
      7,
      2,
      7,
      3,
      0,
      4,
      6,
      0,
      6,
      2,
      1,
      3,
      7,
      1,
      7,
      5
    ];
    function box(x0:Float, x1:Float, z0:Float, z1:Float):Void {
      var base = (positions.length / 3).toInt();
      for (z in [z0, z1]) for (y in [0.02, 0.04]) for (x in [x0, x1]) positions = positions.concat([x, y, z]);
      for (index in faces) indices.push(base + index);
    }
    box(0.014, 0.016, 0.03, 0.033);
    box(0.014, 0.016, 0.037, 0.04);
    box(0.0101, 0.0102, 0.034, 0.036);
    var source:StockSource = {
      occurrence: "transverse-aggregate",
      minimum: [0.01, 0.02, 0.03],
      maximum: [0.02, 0.04, 0.04],
      center: [0.015, 0.03, 0.035],
      density: 20,
      mesh: {positions: positions, indices: indices}
    };
    var cutting = new WireCuttingStock({specification: loaded.specification, stockSources: [source], target: null},
      configuration, [pose], 0.001, 0);
    try {
      var piece = cutting.stocks[0], material = piece.stock;
      var components = material.components(), groups = material.componentGroups();
      var represented = [
        for (group in groups) if ([for (id in group) if (components[id].volume > 0) id].length > 0) group
      ];
      check(represented.length == 2 && groups.length > represented.length,
        "fixture has two massive groups and independent transverse-only material");
      var volume = material.volume();
      var before = [for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
        var grid = material.lattice.grid(axis);
        raysSignature(material.rays(0, 0, grid.countU, grid.countV, axis));
      }];
      check(cutting.prepareSplit(piece) == null && cutting.stocks.length == 1 && piece.stock.volume() == volume,
        "unassignable transverse material retains its complete source aggregate");
      var axes = [StockAxis.X, StockAxis.Y, StockAxis.Z];
      for (i in 0...axes.length) {
        var grid = material.lattice.grid(axes[i]);
        check(raysSignature(material.rays(0, 0, grid.countU, grid.countV, axes[i])) == before[i],
          "deferred separation preserves every axial interval exactly");
      }
      function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);
      var sweep = new WireSweep(p(-0.00485, -0.03, -0.002), p(-0.00485, 0.03, -0.002),
        p(-0.00485, -0.03, 0.002), p(-0.00485, 0.03, 0.002), 0.0002, 0.000001);
      piece.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(sweep), Cut, 0, new Provenance(0, 0, 0))], 1);
      var split = cutting.prepareSplit(piece);
      check(split != null && split.parts.length == 2,
        "later removal of unresolved material permits the certified massive split");
      if (split == null) throw "Expected resolved material split";
      cutting.commitSplit(split);
      split.dispose();
      check(cutting.stocks.length == 2
        && Math.abs(cutting.stocks[0].stock.volume() + cutting.stocks[1].stock.volume() - volume) < 1e-16,
        "resolved split conserves represented mass without inventing transverse mass");
    } catch (error:Exception) {
      cutting.dispose();
      throw error;
    }
    cutting.dispose();
  }

  static function retainedFringes(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    var original = loaded.stockSources[0];
    var source:StockSource = {
      occurrence: original.occurrence,
      minimum: [0.0101, 0.02, 0.03],
      maximum: [0.02, 0.04, 0.04],
      center: [0.01505, 0.03, 0.035],
      density: original.density,
      mesh: {
        indices: original.mesh.indices.copy(),
        positions: [
          for (i in 0...original.mesh.positions.length)
            i % 3 == 0 && original.mesh.positions[i] < 0.015 ? 0.0101 : original.mesh.positions[i]
        ]
      }
    };
    var cutting = new WireCuttingStock({specification: loaded.specification, stockSources: [source], target: null},
      configuration, [pose], 0.001, 0);
    try {
      var piece = cutting.stocks[0];
      piece.geometry();
      var revision = piece.materialRevision, volume = piece.stock.volume();
      var sweep = new WireSweep(new Vec3(-0.0048, -0.03, 0.0005), new Vec3(-0.0048, 0.03, 0.0005),
        new Vec3(-0.0048, -0.03, 0.0005), new Vec3(-0.0048, 0.03, 0.0005), 0.00005, 0.000001);
      piece.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(sweep), Cut, 1, new Provenance(1, 0, 0))], 1);
      var components = piece.stock.components(), represented = [for (part in components) if (part.volume > 0) part];
      check(components.length > 1 && represented.length == 1 && piece.stock.volume() == volume && piece.removed == 0,
        "transverse-only kerf fragments can change topology without changing represented Z mass");
      check(piece.materialRevision == revision + 1 && (@:privateAccess piece.meshes.hasChanged()),
        "transverse-only native changes invalidate material physics and mesh revisions");
      var count = components.length, history = piece.stock.history.length;
      check(cutting.prepareSplit(piece) == null && cutting.stocks.length == 1
        && piece.stock.components().length == count && piece.stock.history.length == history
        && piece.stock.volume() == volume,
        "one represented component retains every unresolved interval in its unsplit aggregate");
    } catch (error:Exception) {
      cutting.dispose();
      throw error;
    }
    cutting.dispose();
  }
}
