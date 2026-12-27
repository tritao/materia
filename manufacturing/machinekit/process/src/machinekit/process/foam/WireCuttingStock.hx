package machinekit.process.foam;

import nativekit.scene.GeometryData;
import processkit.foam.StockSource;
import processkit.foam.WireCutJob;
import processkit.foam.WireSupplyPlant;
import processkit.foam.WireSweepKerf;
import processkit.session.AssemblyRobot;
import spatialkit.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;
import stockkit.CutMotion;
import stockkit.CutMove;
import stockkit.Stock;
import stockkit.StockColoring;
import stockkit.StockExposure;
import stockkit.StockExposure.StockExposureInterval;
import stockkit.StockExposure.StockExposureLimit;
import stockkit.StockLattice;
import stockkit.StockSnapshot;
import stockkit.WireSweep;
import toolpathkit.motion.StockMeshes;
import toolpathkit.motion.WireCutConfiguration;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

typedef WireStockPose = {
  final position:Array<Float>;
  final rotation:Array<Float>;
}

private typedef WireStockNativeState = {
  final material:Stock;
  final target:Null<Stock>;
}

private typedef WireStockInitial = {
  final source:StockSource;
  final pose:WireStockPose;
  final lattice:StockLattice;
  final material:StockSnapshot;
  var target:Null<StockSnapshot>;
  final batchTravel:Float;
}

/**
 * A prepared split owns candidate pieces until its cutting owner accepts it.
 * Preparing does not mutate the source. Native revision/history guards refuse
 * a stale commit; disposal releases unaccepted candidates.
 */
class WireStockSplit implements std.Disposable {
  public var parts:ReadonlyArray<WireStock> {
    get return ownedParts;
  }
  final ownedParts:Array<WireStock>;
  final partHistories:Array<Int>;
  final partRevisions:Array<String>;
  final sourcePose:String;
  final partPoses:Array<String>;
  final history:Int;
  final revisions:String;
  public private(set) var committed:Bool = false;
  var disposed = false;

  @:allow(machinekit.process.foam.WireCuttingStock)
  private function new(public final source:WireStock, parts:Array<WireStock>) {
    ownedParts = parts.copy();
    partHistories = [for (part in parts) part.stock.history.length];
    partRevisions = [for (part in parts) part.stock.tileRevisions().join(",")];
    sourcePose = poseKey(source);
    partPoses = [for (part in parts) poseKey(part)];
    history = source.stock.history.length;
    revisions = source.stock.tileRevisions().join(",");
  }

  static function poseKey(part:WireStock):String {
    final pose = part.poseRecord();
    return pose.position.concat(pose.rotation).join(",");
  }

  @:allow(machinekit.process.foam.WireCuttingStock)
  private function validate():Void {
    if (disposed || committed || source.stock.history.length != history
      || source.stock.tileRevisions().join(",") != revisions || poseKey(source) != sourcePose) {
      throw "Wire stock split is stale or already consumed";
    }
    for (i in 0...ownedParts.length) {
      if (ownedParts[i].stock.history.length != partHistories[i]
        || ownedParts[i].stock.tileRevisions().join(",") != partRevisions[i]
        || poseKey(ownedParts[i]) != partPoses[i]) {
        throw "Wire split candidate changed after preparation";
      }
    }
  }

  @:allow(machinekit.process.foam.WireCuttingStock)
  private function accept():Void {
    validate();
    committed = true;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    if (!committed) {
      for (part in ownedParts) part.dispose();
    }
  }
}

/** One material piece in its centred CAD frame, with an independently movable pose. */
class WireStock implements std.Disposable {
  public static inline final DEFAULT_BATCH_TRAVEL = 0.0005;
  static inline final MAX_PENDING_SLABS = 128;
  public final occurrence:String;
  public final density:Float;
  /** Owner-side reads flush buffered cuts before exposing native material. */
  @:borrowed public var stock:Stock {
    get {
      flush();
      return material;
    }
  }
  /** Immutable lattice bounds without flushing buffered cuts. */
  internal function lattice():StockLattice return material.lattice;

  final material:Stock;
  var pending:Array<CutMove> = [];
  var travel:Float = 0;
  public var pendingSlabs:Int {
    get return pending.length;
  }
  public private(set) var removed:Float = 0;
  public private(set) var rapidContacts:Int = 0;
  public private(set) var slabCount:Int = 0;
  public private(set) var nativeCutBatches:Int = 0;
  /** Completed cut flushes forced by the pending-contact work limit. */
  public private(set) var exposureBudgetFlushes:Int = 0;
  public private(set) var materialRevision:Int = 0;
  public final target:Null<Stock>;
  final pose:WireStockPose;
  var observedPose:WireStockPose;
  final center:Array<Float>;
  var meshes:StockMeshes;
  var disposed = false;

  public function new(source:StockSource, pose:WireStockPose, spacing:Float,
      ?targetMesh:processkit.foam.StockSource.StockMesh, final batchTravel:Float = WireStock.DEFAULT_BATCH_TRAVEL,
      ?nativeState:WireStockNativeState, public final sourceIndex:Int = 0) {
    if (!Math.isFinite(batchTravel) || batchTravel < 0)
      throw "Wire stock batching needs finite nonnegative travel";
    occurrence = source.occurrence;
    density = source.density;
    center = source.center.copy();
    this.pose = {position: pose.position.copy(), rotation: pose.rotation.copy()};
    observedPose = {position: pose.position.copy(), rotation: pose.rotation.copy()};
    final low = [for (i in 0...3) source.minimum[i] - center[i]];
    final high = [for (i in 0...3) source.maximum[i] - center[i]];
    final lattice = StockLattice.covering(low[0], low[1], low[2], high[0], high[1], high[2], spacing);
    material = nativeState?.material ?? Stock.fromTriangles(lattice,
      [for (i in 0...source.mesh.positions.length) source.mesh.positions[i] - center[i % 3]],
      source.mesh.indices);
    target = if (nativeState != null) nativeState.target else if (targetMesh == null) null
      else Stock.fromTriangles(lattice,
      [for (i in 0...targetMesh.positions.length) targetMesh.positions[i] - center[i % 3]],
      targetMesh.indices);
    meshes = StockMeshes(material, coloring());
  }

  function coloring():StockColoring {
    final reference = target;
    return reference == null ? BySource(_ -> 0xE3E6EAFF, 0xB4B9BFFF)
      : ByDeviation(reference, 0.0003, 0x6FB66FFF, 0xE0C040FF, 0xD04040FF);
  }

  public function poseRecord():WireStockPose return {
    position: pose.position.copy(),
    rotation: pose.rotation.copy()
  };

  /**
   * Collision vertices and material coordinates are centred on the original
   * source mesh, so the native body's origin is the centred CAD frame.
   */
  public function bodyPose():WireStockPose {
    final offset = AssemblyRobot.rotate(pose.rotation, center);
    return {position: [for (i in 0...3) pose.position[i] + offset[i]], rotation: pose.rotation.copy()};
  }

  public function setBodyPose(position:Array<Float>, rotation:Array<Float>):Void {
    if (position.length != 3 || rotation.length != 4) throw "Wire piece needs a complete body pose";
    for (value in position.concat(rotation)) {
      if (!Math.isFinite(value)) throw "Wire piece pose must be finite";
    }
    var norm = 0.0;
    for (value in rotation) norm += value * value;
    if (Math.abs(norm - 1) > 1e-9) throw "Wire piece pose needs a unit quaternion";
    final offset = AssemblyRobot.rotate(rotation, center);
    for (i in 0...3) pose.position[i] = position[i] - offset[i];
    for (i in 0...4) pose.rotation[i] = rotation[i];
  }

  public function local(world:Array<Float>):Vec3 return localIn(world, pose);
  public function observedLocal(world:Array<Float>):Vec3 return localIn(world, observedPose);
  public function advanceObservation():Void observedPose = poseRecord();

  function localIn(world:Array<Float>, frame:WireStockPose):Vec3 {
    final q = frame.rotation;
    final point = AssemblyRobot.rotate([-q[0], -q[1], -q[2], q[3]],
      [for (i in 0...3) world[i] - frame.position[i]]);
    return Vec3(point[0] - center[0], point[1] - center[1], point[2] - center[2]);
  }

  /**
   * Chord error for a linearly moving guide relative to an interpolated rigid
   * frame (linear translation, shortest quaternion rotation). Refuse an
   * observation whose rotational/mixed term exceeds the spatial budget.
   */
  public function frameChordError(before:Array<Float>, after:Array<Float>):Float {
    var dot = 0.0;
    for (i in 0...4) dot += observedPose.rotation[i] * pose.rotation[i];
    final angle = 2 * Math.acos(Math.max(-1, Math.min(1, Math.abs(dot))));
    if (angle == 0) return 0;
    final oldCenter = AssemblyRobot.rotate(observedPose.rotation, center);
    final newCenter = AssemblyRobot.rotate(pose.rotation, center);
    var bound = 0.0;
    for (side in 0...2) {
      final old = [for (i in 0...3) before[side * 3 + i] - observedPose.position[i] - oldCenter[i]];
      final now = [for (i in 0...3) after[side * 3 + i] - pose.position[i] - newCenter[i]];
      var r0 = 0.0;
      var r1 = 0.0;
      var delta = 0.0;
      for (i in 0...3) {
        r0 += old[i] * old[i];
        r1 += now[i] * now[i];
        delta += Math.pow(now[i] - old[i], 2);
      }
      bound = Math.max(bound,
        (Math.max(Math.sqrt(r0), Math.sqrt(r1)) * angle * angle + 2 * angle * Math.sqrt(delta)) / 8);
    }
    return bound;
  }

  /**
   * Every measured slab is retained, including turns and changing kerf radii.
   * Travel controls dispatch only; it introduces no geometric approximation.
   */
  public function enqueue(moves:Array<CutMove>, distance:Float):Void {
    if (moves.length == 0) return;
    for (move in moves) {
      pending.push(move);
      slabCount++;
      if (pending.length >= MAX_PENDING_SLABS) flush();
    }
    if (pending.length > 0) {
      travel += distance;
      if (travel >= batchTravel) flush();
    }
  }

  public function flush():Void {
    if (pending.length == 0) return;
    final report = material.cut(pending);
    final volume = report.removedVolume();
    removed += volume;
    rapidContacts += report.rapidContacts(1e-12).length;
    nativeCutBatches++;
    pending = [];
    travel = 0;
    if (Int64.compare(report.changedRays, Int64.ofInt(0)) > 0) {
      materialRevision++;
      meshes.markChanged();
    }
  }

  /** Contact includes prior buffered removal but excludes this tick's slab. */
  public function exposure(a:Vec3, b:Vec3, radius:Float, maxWork:Int = 100000):StockExposure {
    try return material.segmentExposure(a, b, radius, maxWork, pending)
    catch (error:StockExposureLimit) {
      if (pending.length == 0) throw error;
      // A complex buffer must not invalidate an otherwise affordable query.
      // Flush the exact same slabs and retry; only resource limits recover here.
      flush();
      exposureBudgetFlushes++;
      return material.segmentExposure(a, b, radius, maxWork);
    }
  }

  /** Only the cutting owner may snapshot the mutable source stock. */
  public function requestPreview():Void {
    flush();
    if (meshes.hasChanged()) meshes.refresh();
  }

  /** Finished mesh delivery stays on the material owner, including retirement. */
  public function takePreview():Null<{count:Int, updates:Map<Int, GeometryData>}> {
    final updates = meshes.take();
    return updates == null ? null : {count: meshes.chunks(), updates: updates};
  }

  public function geometry():GeometryData {
    flush();
    return meshes.geometry();
  }

  public function deviation():{leftover:Float, gouge:Float} {
    final reference = target;
    if (reference == null) throw "Wire stock has no target for comparison";
    var leftover = 0.0, gouge = 0.0;
    flush();
    for (comparison in material.compareAll(reference)) {
      leftover = Math.max(leftover, comparison.leftoverVolume());
      gouge = Math.max(gouge, comparison.gougeVolume());
    }
    return {leftover: leftover, gouge: gouge};
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    pending = [];
    meshes.dispose();
    material.dispose();
    target?.dispose();
  }
}

/**
 * Heated removal follows observed physical guide seats, never planner targets.
 * Every tick's measured slab is retained, including corners. Spatial kerf
 * bounds and native slab tolerance are separate from dexel grid resolution.
 * Temperature is sampled once per observation interval; transient thermal
 * error and stationary dwell melt-back remain outside this reduced model.
 */
class WireCuttingStock implements std.Disposable {
  /** Grouping work allowed for each raw fragment's stepped-path proofs. A wing's closing edge uses about 1500. */
  static final FRAGMENT_PROOF_WORK = 4096.0;

  public static inline final SPACING = 0.00025;
  public final stocks:Array<WireStock> = [];
  /** Final metrics and native stock access flush all outstanding slabs. Owner only. */
  public var removed:Float {
    get {
      flush();
      var total = retiredRemoved;
      for (stock in stocks) total += stock.removed;
      return total;
    }
  }
  public var rapidContacts:Int {
    get {
      flush();
      var total = retiredRapidContacts;
      for (stock in stocks) total += stock.rapidContacts;
      return total;
    }
  }
  public var slabCount:Int {
    get {
      var total = retiredSlabs;
      for (stock in stocks) total += stock.slabCount;
      return total;
    }
  }
  public var pendingSlabs:Int {
    get {
      var total = 0;
      for (stock in stocks) total += stock.pendingSlabs;
      return total;
    }
  }
  public var nativeCutBatches:Int {
    get {
      var total = retiredBatches;
      for (stock in stocks) total += stock.nativeCutBatches;
      return total;
    }
  }
  public var exposureBudgetFlushes:Int {
    get {
      var total = retiredExposureBudgetFlushes;
      for (stock in stocks) total += stock.exposureBudgetFlushes;
      return total;
    }
  }
  /**
   * Axial coverage of remaining columns within the wire/kerf influence radius,
   * including Euclidean end contact; uncertainty also includes exposureMargin.
   */
  public private(set) var contactLengths:Array<Float> = [];
  public private(set) var exposureMargin:Float = 0;
  final job:materia.project.SceneWireCutting;
  @:allow(machinekit.process.foam.WireOffcutPhysics) var lastMaterialBounds:Null<Array<Float>> = null;
  final tool = Tool(0, 0, 0.0001);
  final initial:Array<WireStockInitial> = [];
  var retiredRemoved = 0.0;
  var retiredRapidContacts = 0;
  var retiredSlabs = 0;
  var retiredBatches = 0;
  var retiredExposureBudgetFlushes = 0;
  var previous:Array<WireGuideSample> = [];
  var disposed = false;

  public function new(loaded:WireCutJob, final configuration:WireCutConfiguration, poses:Array<WireStockPose>,
      spacing:Float = SPACING, batchTravel:Float = WireStock.DEFAULT_BATCH_TRAVEL) {
    if (poses.length != loaded.stockSources.length || poses.length == 0)
      throw "Wire cutting needs every fixed stock pose";
    job = loaded.specification;
    try {
      for (i in 0...poses.length) {
        final source = loaded.stockSources[i];
        final saved:StockSource = {
          occurrence: source.occurrence,
          minimum: source.minimum.copy(),
          maximum: source.maximum.copy(),
          center: source.center.copy(),
          density: source.density,
          mesh: {positions: source.mesh.positions.copy(), indices: source.mesh.indices.copy()}
        };
        final stock = WireStock(saved, poses[i], spacing, loaded.target, batchTravel, null, i);
        stocks.push(stock);
        final state:WireStockInitial = {
          source: saved,
          pose: stock.poseRecord(),
          lattice: stock.stock.lattice,
          material: stock.stock.snapshot(),
          target: stock.target?.snapshot(),
          batchTravel: batchTravel
        };
        initial.push(state);
      }
    } catch (error:Exception) {
      dispose();
      throw error;
    }
    contactLengths = [for (_ in job.wires) 0.0];
  }

  public function follow(samples:Array<WireGuideSample>, plant:WireSupplyPlant, kind:MoveKind, op:Int,
      provenance:Provenance):Void {
    if (disposed || samples.length != job.wires.length || plant.wires.length != samples.length)
      throw "Wire stock needs every installed wire observation and its live thermal plant";
    final time = samples[0].time;
    for (sample in samples) {
      if (sample.time != time || !Math.isFinite(time) || time < 0
        || sample.positions.length != 6 || sample.velocities.length != 6) {
        throw "Wire stock needs synchronous finite guide observations";
      }
    }
    if (previous.length > 0 && time < previous[0].time) throw "Wire stock observation clock moved backwards";
    if (previous.length > 0 && time == previous[0].time) return;
    final dt = previous.length == 0 ? 0.0 : time - previous[0].time;
    // Resolve every wire's complete radius partition before mutating any stock.
    final planned:Array<Array<CutMove>> = [for (_ in stocks) []];
    final influence = [for (_ in stocks) [for (wire in job.wires) wire.diameter / 2]];
    final observationTravel = [for (_ in stocks) 0.0];
    if (dt > 0) {
      for (w in 0...samples.length) {
        if (plant.canCut(w)) {
          for (s in 0...stocks.length) {
            final stock = stocks[s];
            var before:Array<Float> = [];
            var after:Array<Float> = [];
            if (stock.frameChordError(previous[w].positions, samples[w].positions) > job.tolerance / 4)
              throw "Wire material rotation exceeds the observed-slab chord budget";
            for (side in 0...2) {
              final a = stock.observedLocal(previous[w].positions.slice(side * 3, side * 3 + 3));
              final b = stock.local(samples[w].positions.slice(side * 3, side * 3 + 3));
              before = before.concat([a.x, a.y, a.z]);
              after = after.concat([b.x, b.y, b.z]);
            }
            var travel = 0.0;
            for (side in 0...2) {
              var squared = 0.0;
              for (i in 0...3) squared += Math.pow(after[side * 3 + i] - before[side * 3 + i], 2);
              travel = Math.max(travel, Math.sqrt(squared));
            }
            observationTravel[s] = Math.max(observationTravel[s], travel);
            // Stationarity is relative to material, not to the machine frame.
            if (travel <= 1e-12) continue;
            // Conservatively prune wire motion and axial spans strictly outside
            // this stock's lattice plus the maximum possible kerf radius.
            final lat = stock.lattice();
            final pad = Math.max(configuration.material.maxKerf,
              job.wires[w].diameter) / 2 + job.tolerance + lat.spacing;
            final bMin = [lat.originX - pad, lat.originY - pad, lat.originZ - pad];
            final bMax = [
              lat.originX + (lat.countX - 1) * lat.spacing + pad,
              lat.originY + (lat.countY - 1) * lat.spacing + pad,
              lat.originZ + (lat.countZ - 1) * lat.spacing + pad
            ];
            var outsideStock = false;
            for (axis in 0...3) {
              final wMin = Math.min(Math.min(before[axis], before[axis + 3]), Math.min(after[axis], after[axis + 3]));
              final wMax = Math.max(Math.max(before[axis], before[axis + 3]), Math.max(after[axis], after[axis + 3]));
              if (wMax < bMin[axis] || wMin > bMax[axis]) {
                outsideStock = true;
                break;
              }
            }
            if (outsideStock) continue;
            var sMin = 0.0;
            var sMax = 1.0;
            final y0a = before[1];
            final y0b = before[4];
            final y1a = after[1];
            final y1b = after[4];
            final d0 = y0b - y0a;
            final d1 = y1b - y1a;
            if (d0 * d1 > 0 && Math.abs(d0) > 1e-9 && Math.abs(d1) > 1e-9) {
              var lo0 = (bMin[1] - y0a) / d0;
              var hi0 = (bMax[1] - y0a) / d0;
              if (lo0 > hi0) {
                final tmp = lo0;
                lo0 = hi0;
                hi0 = tmp;
              }
              var lo1 = (bMin[1] - y1a) / d1;
              var hi1 = (bMax[1] - y1a) / d1;
              if (lo1 > hi1) {
                final tmp = lo1;
                lo1 = hi1;
                hi1 = tmp;
              }
              sMin = Math.max(0.0, Math.min(lo0, lo1));
              sMax = Math.min(1.0, Math.max(hi0, hi1));
              if (sMin >= sMax) continue;
            }
            final sweep = WireSweepKerf(before, after, dt, [0, 1, 0], configuration.material,
              plant.cuttingPowerPerLength(w), job.wires[w].diameter);
            final pieces = sweep.pieces(job.tolerance / 4, 4096, 24, sMin, sMax);
            for (piece in pieces) {
              influence[s][w] = Math.max(influence[s][w], piece.radius);
              final points = [
                sweep.point(piece.from, piece.start),
                sweep.point(piece.to, piece.start),
                sweep.point(piece.from, piece.end),
                sweep.point(piece.to, piece.end)
              ];
              final local = [for (point in points) Vec3(point[0], point[1], point[2])];
              planned[s].push(CutMove(tool,
                CutMotion.Wire(WireSweep(local[0], local[1], local[2], local[3], piece.radius, job.tolerance / 4)),
                kind, op, provenance));
            }
          }
        }
      }
    }
    // Query material available to this observation BEFORE removing its slab.
    // Querying afterwards erases the cutting front from its own heat load.
    // Fractions use the same world guide span,
    // so unioning them avoids counting overlapping workpieces twice as heat load.
    final lengths:Array<Float> = [];
    final broken = plant.brokenWires();
    for (w in 0...samples.length) {
      final fractions:Array<StockExposureInterval> = [];
      final points = samples[w].positions;
      var span = 0.0;
      for (i in 0...3) span += Math.pow(points[i + 3] - points[i], 2);
      span = Math.sqrt(span);
      if (!broken.contains(job.wires[w].id)) {
        for (s in 0...stocks.length) {
          final entry = stocks[s];
          final contact = entry.exposure(entry.local(points.slice(0, 3)), entry.local(points.slice(3, 6)),
            influence[s][w]);
          exposureMargin = Math.max(exposureMargin, contact.gridMargin);
          for (interval in contact.intervals) fractions.push(interval);
        }
      }
      fractions.sort((a, b) -> std.Comparison.compare(a.from, b.from));
      var length = 0.0;
      var end = 0.0;
      for (interval in fractions) {
        length += Math.max(0, interval.to - Math.max(end, interval.from));
        end = Math.max(end, interval.to);
      }
      final actual = length * span;
      if (!Math.isFinite(actual) || actual > job.wires[w].restLength)
        throw "Wire contact exceeds its heated physical length";
      lengths.push(actual);
    }
    for (s in 0...stocks.length) {
      stocks[s].enqueue(planned[s], observationTravel[s]);
      stocks[s].advanceObservation();
    }
    for (w in 0...lengths.length)
      plant.setFoamContact(w, configuration.heatTransfer, job.wires[w].restLength, lengths[w]);
    contactLengths = lengths;
    previous = [
      for (sample in samples) {
        positions: sample.positions.copy(),
        velocities: sample.velocities.copy(),
        time: sample.time,
        seconds: sample.seconds
      }
    ];
  }

  function piece(index:Int, pose:WireStockPose, material:Stock):WireStock {
    final input = initial[index];
    var reference:Null<Stock> = null;
    try {
      final savedTarget = input.target;
      if (savedTarget != null) {
        reference = Stock.empty(input.lattice);
        reference.restore(savedTarget);
      }
      return WireStock(input.source, pose, input.lattice.spacing, null, input.batchTravel,
        {material: material, target: reference}, index);
    } catch (error:Exception) {
      material.dispose();
      reference?.dispose();
      throw error;
    }
  }

  /**
   * Account for the input scan separately from additional evidence/find
   * work. A column has at most two forward neighbours; interval overlap
   * walks visit at most four times the total intervals, and the initial/final
   * component maps need at most two further visits per interval. Additional
   * bounded work covers proof/find operations or enclosure strip sorting.
   * Grouping also passes its raw fragment count: each fragment left apart by
   * the interval walk tries stepped paths to its neighbours, and a tapered cut
   * leaves thousands of them along a thin edge just before it releases.
   */
  @:allow(machinekit.process.foam.WireOffcutPhysics)
  static function materialWork(material:Stock, fragments:Int = 0):Int {
    final l = material.lattice;
    final columns = l.countX * 1.0 * l.countY + l.countX * 1.0 * l.countZ + l.countY * 1.0 * l.countZ;
    final cuts = material.history.length * 1.0;
    final cutWork = cuts > 0 ? cuts * (Math.ceil(Math.log(cuts + 1) / Math.log(2)) * 4 + 8) : 0.0;
    final limit = 3 * columns + 6 * material.intervalCount() + cutWork + 100000000
      + fragments * FRAGMENT_PROOF_WORK;
    if (!Math.isFinite(limit) || limit > 2147483647)
      throw "Wire grouping input exceeds the supported bounded work range";
    return limit.toInt();
  }

  /**
   * Optional read-only classification coalesces candidate pieces whose
   * physical separation cannot yet be proved. It returns a partition of
   * candidate indices; every raw interval stays in exactly one aggregate.
   */
  public function prepareSplit(source:WireStock,
      ?classify:(ReadonlyArray<WireStock>) -> Array<Array<Int>>):Null<WireStockSplit> {
    if (disposed || !stocks.contains(source)) throw "Wire split needs a current owned piece";
    final material = source.stock;
    final components = material.components();
    var x0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY;
    var y1 = Math.NEGATIVE_INFINITY;
    var z0 = Math.POSITIVE_INFINITY;
    var z1 = Math.NEGATIVE_INFINITY;
    for (component in components) {
      if (!(component.volume > 0)) continue;
      if (component.min.x < x0) x0 = component.min.x;
      if (component.max.x > x1) x1 = component.max.x;
      if (component.min.y < y0) y0 = component.min.y;
      if (component.max.y > y1) y1 = component.max.y;
      if (component.min.z < z0) z0 = component.min.z;
      if (component.max.z > z1) z1 = component.max.z;
    }
    final half = material.lattice.spacing * 0.5;
    lastMaterialBounds = x1 >= x0 && y1 >= y0 && z1 > z0
      ? [x0 - half, x1 + half, y0 - half, y1 + half, z0, z1] : null;
    if (components.length < 2) return null;
    final physical = [for (component in components) if (component.volume > 0) component];
    // A single mass-bearing component is still one physical body. Keep every
    // unresolved transverse interval in that aggregate; there is no split to
    // publish and no zero-volume fragment to discard or give invented mass.
    if (physical.length == 1) return null;
    if (physical.length == 0)
      throw 'Wire split cannot assign physical mass to unresolved transverse fragments (represented=0, unresolved=${components.length})';
    // A raw graph can miss short connections between sampled rays. Native
    // grouping proves paths against this snapshot's source, complete cuts and
    // discarded-column masks; it can also show two massive raw pieces are
    // still connected. Every retained raw interval follows its proved group.
    var groups = material.componentGroups(materialWork(material, components.length));
    final represented = [
      for (group in groups)
        if ([for (id in group) if (components[id].volume > 0) id].length > 0) group
    ];
    if (represented.length == 1) return null;
    // A transverse-only group has no represented Z mass and cannot become a
    // body. Its ownership among the massive groups is also unproved. Retain
    // the complete source aggregate until subsequent cuts resolve it; never
    // discard its intervals or attach them to an arbitrarily chosen offcut.
    if (represented.length != groups.length) return null;
    final saved = material.snapshot();
    var parts:Array<WireStock> = [];
    try {
      while (true) {
        for (group in groups) {
          final copy = Stock.empty(material.lattice);
          try {
            copy.restore(saved);
            copy.retainComponents(group);
          } catch (error:Exception) {
            copy.dispose();
            throw error;
          }
          parts.push(piece(source.sourceIndex, source.poseRecord(), copy));
        }
        final split = WireStockSplit(source, parts);
        if (classify == null) {
          saved.dispose();
          return split;
        }
        final partition = classify(split.parts);
        split.validate();
        final seen = [for (_ in parts) false];
        final merged:Array<Array<Int>> = [];
        if (partition == null || partition.length == 0)
          throw "Wire separation classification needs a complete partition";
        for (cluster in partition) {
          if (cluster == null || cluster.length == 0)
            throw "Wire separation classification has an empty aggregate";
          var ids:Array<Int> = [];
          for (index in cluster) {
            if (index < 0 || index >= groups.length || seen[index])
              throw "Wire separation classification repeats or loses a candidate";
            seen[index] = true;
            ids = ids.concat(groups[index]);
          }
          merged.push(ids);
        }
        for (present in seen) {
          if (!present) throw "Wire separation classification omits material";
        }
        if (merged.length == groups.length) {
          saved.dispose();
          return split;
        }
        split.dispose();
        parts = [];
        if (merged.length == 1) {
          saved.dispose();
          return null;
        }
        // Strictly fewer aggregates each iteration. Rebuild from the original
        // snapshot, never from a bounding hull or a union of approximations.
        groups = merged;
      }
    } catch (error:Exception) {
      saved.dispose();
      for (part in parts) part.dispose();
      throw error;
    }
  }

  public function commitSplit(split:WireStockSplit):Void {
    final index = stocks.indexOf(split.source);
    if (disposed || index < 0) throw "Wire split no longer names a current owned piece";
    split.accept();
    retiredRemoved += split.source.removed;
    retiredRapidContacts += split.source.rapidContacts;
    retiredSlabs += split.source.slabCount;
    retiredBatches += split.source.nativeCutBatches;
    retiredExposureBudgetFlushes += split.source.exposureBudgetFlushes;
    stocks.splice(index, 1);
    final parts = split.parts;
    for (i in 0...parts.length) stocks.insert(index + i, parts[i]);
    split.source.dispose();
  }

  public function flush():Void {
    for (stock in stocks) stock.flush();
  }

  public function reset():Void {
    final fresh:Array<WireStock> = [];
    try {
      for (i in 0...initial.length) {
        final material = Stock.empty(initial[i].lattice);
        try material.restore(initial[i].material)
        catch (error:Exception) {
          material.dispose();
          throw error;
        }
        fresh.push(piece(i, initial[i].pose, material));
      }
    } catch (error:Exception) {
      for (stock in fresh) stock.dispose();
      throw error;
    }
    for (stock in stocks) stock.dispose();
    stocks.truncate(0);
    for (stock in fresh) stocks.push(stock);
    previous = [];
    retiredRemoved = 0;
    retiredRapidContacts = 0;
    retiredSlabs = 0;
    retiredBatches = 0;
    retiredExposureBudgetFlushes = 0;
    exposureMargin = 0;
    contactLengths = [for (_ in job.wires) 0.0];
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (stock in stocks) stock.dispose();
    stocks.truncate(0);
    for (input in initial) {
      input.material.dispose();
      input.target?.dispose();
    }
  }
}
