package motionkit.robot;

import motionkit.event.PathEvent;
import motionkit.event.TimedEvent;
import motionkit.path.PosePath;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingStream;
import motionkit.planner.TimedPath;
import motionkit.planner.TimedPathSeries;
import motionkit.robot.ProgramCompiler.PendingMotion;

import motionkit.robot.TimedMotionBuffer.TimedMotionChunk;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import std.Int64;

/** Immutable geometry metadata needed by both initial and resumed publications. */
class StreamingPathGeometry {
  public final jointPath:JointPathSamples;
  public final distances:Array<Float>;
  public final refined:Bool;
  public function new(jointPath:JointPathSamples, distances:Array<Float>, refined:Bool) {
    this.jointPath = jointPath;
    this.distances = distances.copy();
    this.refined = refined;
  }
}

/** One worker's unpublished raw timing and continuous filter context. A step either
 * prepares one timing window or offers one independently certified execution chunk.
 */
class StreamingPathMotion implements std.Disposable {
  final timing:PathTimingStream;
  final buffer:TimedMotionBuffer;
  final path:PosePath;
  final prepared:StreamingPathGeometry;
  final index:Int;
  final feed:Float;
  final affine:Bool;
  final offset:Float;
  final authored:Array<PathEvent>;
  final mergeBudget:Null<PathMergeBudget>;
  final retimingBudget:Null<RetimingErrorBudget>;
  final referencePolyline:Null<Array<spatialkit.Transform3>>;
  final blendTolerance:Float;
  final assigned:Array<Bool>;
  final eventClocks:Array<Null<Int64>>;
  final events:Array<TimedEvent> = [];
  final laws = new TimedPathSeries();
  var end:Int64 = Int64.ofInt(0);
  var sourceFinished = false;
  var chunk:Null<TimedMotionChunk>;
  var startQ:Array<Float>;
  var startV:Array<Float>;
  var startA:Array<Float>;
  var disposed = false;
  public var offeredFinal(default, null) = false;

  public function new(timing:PathTimingStream,
      buffer:TimedMotionBuffer,
      path:PosePath,
      prepared:StreamingPathGeometry,
      startQ:Array<Float>,
      index:Int,
      feed:Float,
      offset:Float,
      authored:Array<PathEvent>,
      affine:Bool,
      ?mergeBudget:PathMergeBudget,
      ?referencePolyline:Array<spatialkit.Transform3>,
      blendTolerance:Float = 0.0,
      ?retimingBudget:RetimingErrorBudget) {
    this.timing = timing;
    this.buffer = buffer;
    this.path = path;
    this.prepared = prepared;
    this.startQ = startQ.copy();
    startV = [for (_ in startQ) 0.0];
    startA = startV.copy();
    this.index = index;
    this.feed = feed;
    this.offset = offset;
    this.affine = affine;
    this.mergeBudget = mergeBudget;
    this.retimingBudget = retimingBudget;
    this.referencePolyline = referencePolyline == null ? null : referencePolyline.copy();
    this.blendTolerance = blendTolerance;
    this.authored = authored.copy();
    assigned = [for (_ in authored) false];
    eventClocks = [for (_ in authored) null];

  }

  /** Null means this bounded step has not produced publishable execution yet. */
  public function step():Null<PendingMotion> {
    if (disposed || chunk != null) throw "Streaming motion cannot advance with an outstanding chunk";
    var profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    var began = profiling ? std.time.Clock.processCpuTime() : 0.0;
    var mark = (stage:String) -> {
      if (profiling) {
        var now = std.time.Clock.processCpuTime();
        println("PROCESS_PATH_STAGE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("stage", std.json.JsonValue.Text(stage)),
          new std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(now - began))
        ]))));
        began = now;
      }
    };
    var candidate = buffer.preview();
    mark("stream_filter_preview");
    if (candidate != null) {
      var offered = offer(candidate);
      mark("stream_offer");
      return offered;
    }
    if (sourceFinished) throw "Final streaming input produced no execution chunk";
    switch timing.step() {
      case Waiting:
        return null;
      case Done:
        throw "Timing stream ended before its final result";
      case Ready(preview):
        var raw:Null<TimedPath> = null;
        try {
          raw = preview.commitTiming();
          mark("stream_timing_commit");
          var next = Int64.add(end, raw.trajectory.durationNanoseconds());
          var timed = raw;
          laws.append(timed, preview.startDistance, preview.endDistance, preview.firstStage);
          raw = null;
          sourceFinished = preview.isFinalWindow;
          // Final source readiness owns the authored endpoint event even if
          // integer-clock integration lands a few ULPs before that endpoint.
          // The unchanged native inverse law handles final rest quantization.
          for (i in 0...authored.length) if (!assigned[i]
            && (sourceFinished || authored[i].distance <= preview.endDistance)) {
            var event = authored[i];
            var tick = Int64.add(end, Trajectory.nanoseconds(timed.distanceToTime(event.distance)));
            tick = Int64.sub(tick, Trajectory.nanoseconds(event.leadSeconds));
            if (Int64.compare(tick, Int64.ofInt(0)) < 0) tick = Int64.ofInt(0);
            tick = Int64.add(tick, Trajectory.nanoseconds(buffer.lagSeconds));
            if (Int64.compare(tick, buffer.publishedThrough()) < 0) throw "Streaming event arrived after publication";
            events.push(new TimedEvent(tick, event.channel, event.value, event.holdPolicy));
            assigned[i] = true;
            eventClocks[i] = tick;
          }
          if (sourceFinished) for (done in assigned) if (!done) throw "Streaming event lies beyond the timed path";
          mark("stream_laws_events");
          buffer.append(timed.trajectory, sourceFinished);
          mark("stream_buffer_append");
          timed.trajectory.dispose();
          end = next;
          preview.dispose();
          return null;
        } catch (error:Exception) {
          preview.dispose();
          if (raw != null) {
            raw.releaseDistanceMap();
            raw.trajectory.dispose();
          }
          throw error;
        }
    }
  }

  function offer(candidate:TimedMotionChunk):PendingMotion {
    chunk = candidate;
    var begin = Int64.toFloat(candidate.startNs) * 1e-9, finish = Int64.toFloat(candidate.endNs) * 1e-9;
    var duration = candidate.trajectory.durationSeconds(), lag = buffer.lagSeconds;
    var distances:Array<Float> = [], times:Array<Float> = [];
    // Explicit geometry samples and midpoints keep their exact distance-law times.
    for (i in 0...prepared.distances.length * 2 - 1) {
      var at = i >> 1;
      var distance = i % 2 == 0 ? prepared.distances[at] : (prepared.distances[at] + prepared.distances[at + 1]) * 0.5;
      if (distance < laws.firstDistance() || distance > laws.lastDistance() && !sourceFinished) continue;
      var time = laws.distanceToTime(distance) + lag;
      if (time >= begin && time <= finish) {
        distances.push(distance);
        times.push(time - begin);
      }
    }
    var steps = affine ? 1 : Math.max(1, Math.ceil(duration / 0.001)).toInt();
    var clocks = [for (i in 0...steps + 1) Math.min(Int64.toFloat(end) * 1e-9,
      Math.max(0.0, begin + duration * i / steps - lag))];
    var sampled = [for (distance in sampleDistances(clocks)) Math.max(0.0, Math.min(path.length(), distance))];
    if (candidate.finalChunk) sampled[sampled.length - 1] = path.length();
    // A chunk may lie wholly between authored samples. Its progress map still
    // needs both clock boundaries: an empty map reports path distance zero and
    // can label an executing cutting move as the operation's initial rapid.
    if (times.length == 0 || times[0] > 0.0) {
      distances.unshift(sampled[0]);
      times.unshift(0.0);
    }
    if (times[times.length - 1] < duration) {
      distances.push(sampled[sampled.length - 1]);
      times.push(duration);
    }
    var selected:Array<TimedEvent> = [];
    for (event in events) if (Int64.compare(event.timeNs, candidate.startNs) >= 0 && (Int64.compare(event.timeNs,
      candidate.endNs) < 0 || candidate.finalChunk && Int64.compare(event.timeNs,
      candidate.endNs) == 0)) selected.push(new TimedEvent(Int64.sub(event.timeNs, candidate.startNs),
      event.channel,
      event.value,
      event.holdPolicy));
    var state = candidate.trajectory.evaluate(duration);
    var pending = new PendingMotion(index,
      startQ,
      state.positions,
      candidate.trajectory,
      selected,
      path,
      distances.copy(),
      times.copy(),
      referencePolyline,
      blendTolerance,
      sampled,
      distances,
      times);
    pending.startVelocity = startV.copy();
    pending.startAcceleration = startA.copy();
    pending.continues = !candidate.finalChunk;
    pending.filtered = true;
    pending.filteredShaped = candidate.shaped;
    pending.distanceOffset = offset;
    pending.endDistance = sampled[sampled.length - 1];
    pending.geometryMergeBudget = mergeBudget;
    pending.geometryCurve = prepared.jointPath;
    pending.geometryRefined = prepared.refined;
    pending.feed = feed;
    if (affine) pending.retainContext = executed -> captureContext(candidate);
    pending.accept = accept;
    pending.abandon = dispose;
    offeredFinal = candidate.finalChunk;
    return pending;
  }

  function timingSnapshot(begin:Int64, finish:Int64):motionkit.planner.PathTimingSnapshot return laws.snapshot(begin,
    finish,
    laws.retainedWindows());

  function sampleDistances(seconds:Array<Float>):Array<Float> return laws.timesToDistances(seconds);

  function captureContext(candidate:TimedMotionChunk):motionkit.trajectory.ExecutionPlanContext {
    if (disposed || chunk != candidate) throw "Publication source context is stale";
    var lag = Trajectory.nanoseconds(buffer.lagSeconds);
    var inputEnd = laws.durationTicks();
    function covered(clock:Int64):Int64 {
      if (Int64.compare(clock, Int64.ofInt(0)) < 0) return Int64.ofInt(0);
      return Int64.compare(clock, inputEnd) > 0 ? inputEnd : clock;
    }
    var clocks = timingSnapshot(covered(Int64.sub(candidate.startNs, lag)), covered(Int64.sub(candidate.endNs, lag)));
    try {
      var result = PathExecutionContext.capture(clocks,
        candidate.startNs,
        candidate.endNs,
        lag,
        path,
        prepared.jointPath,
        offset,
        feed,
        index,
        candidate.shaped,
        referencePolyline,
        blendTolerance,
        retimingBudget);
      clocks.dispose();
      return result;
    } catch (error:Exception) {
      clocks.dispose();
      throw error;
    }
  }

  function accept(plan:ExecutionPlan):Void {
    var current = chunk;
    if (current == null) throw "Streaming chunk has already been retired";
    var state = plan.evaluate(plan.durationSeconds);
    buffer.retireCertified(current);
    startQ = state.positions;
    startV = state.velocities;
    startA = state.accelerations;
    current.dispose();
    chunk = null;
    var keep = buffer.retainedFrom();
    var localKeep = keep;
    laws.releaseBefore(Int64.compare(localKeep, Int64.ofInt(0)) < 0 ? Int64.ofInt(0) : localKeep);
    if (offeredFinal) dispose();
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    timing.dispose();
    buffer.dispose();
    if (chunk != null) chunk.dispose();
    chunk = null;
    laws.dispose();
  }
}
