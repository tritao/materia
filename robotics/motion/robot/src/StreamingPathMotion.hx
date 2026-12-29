package materia.motion.robot;

import materia.motion.event.PathEvent;
import materia.motion.event.TimedEvent;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingStream;
import materia.motion.planner.TimedPath;
import materia.motion.planner.TimedPathSeries;
import materia.motion.robot.ProgramCompiler.PendingMotion;

import materia.motion.robot.TimedMotionBuffer.TimedMotionChunk;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import std.Int64;

/** Immutable geometry metadata needed by both initial and resumed publications. */
class StreamingPathGeometry {
  public final distances:Array<Float>;
  public function new(public final jointPath:JointPathSamples, distances:Array<Float>, public final refined:Bool) {
    this.distances = distances.copy();
  }
}

/** Path geometry, starting configuration and event setup for `StreamingPathMotion`. */
typedef StreamingPathSpec = {
  path:PosePath,
  prepared:StreamingPathGeometry,
  startQ:Array<Float>,
  index:Int,
  feed:Float,
  offset:Float,
  authored:Array<PathEvent>,
  affine:Bool
}

/** Optional merging, blend reference and retiming budget for `StreamingPathMotion`. */
typedef StreamingPathOptions = {
  ?mergeBudget:PathMergeBudget,
  ?referencePolyline:Array<materia.spatial.Transform3>,
  ?blendTolerance:Float,
  ?retimingBudget:RetimingErrorBudget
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
  final referencePolyline:Null<Array<materia.spatial.Transform3>>;
  final blendTolerance:Float;
  final assigned:Array<Bool>;
  final eventClocks:Array<Null<Int64>>;
  final events:Array<TimedEvent> = [];
  final laws = TimedPathSeries();
  var end:Int64 = Int64.ofInt(0);
  var sourceFinished = false;
  var chunk:Null<TimedMotionChunk>;
  var startQ:Array<Float>;
  var startV:Array<Float>;
  var startA:Array<Float>;
  var disposed = false;
  public private(set) var offeredFinal = false;

  public function new(timing:PathTimingStream,
      buffer:TimedMotionBuffer,
      spec:StreamingPathSpec,
      ?options:StreamingPathOptions) {
    this.timing = timing;
    this.buffer = buffer;
    this.path = spec.path;
    this.prepared = spec.prepared;
    this.startQ = spec.startQ.copy();
    startV = [for (_ in spec.startQ) 0.0];
    startA = startV.copy();
    this.index = spec.index;
    this.feed = spec.feed;
    this.offset = spec.offset;
    this.affine = spec.affine;
    this.mergeBudget = options?.mergeBudget;
    this.retimingBudget = options?.retimingBudget;
    this.referencePolyline = options?.referencePolyline?.copy();
    this.blendTolerance = options?.blendTolerance ?? 0.0;
    this.authored = spec.authored.copy();
    assigned = [for (_ in spec.authored) false];
    eventClocks = [for (_ in spec.authored) null];
  }

  /** Null means this bounded step has not produced publishable execution yet. */
  public function step():Null<PendingMotion> {
    if (disposed || chunk != null) throw "Streaming motion cannot advance with an outstanding chunk";
    final profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    var began = profiling ? std.time.Clock.processCpuTime() : 0.0;
    final mark = (stage:String) -> {
      if (profiling) {
        final now = std.time.Clock.processCpuTime();
        println("PROCESS_PATH_STAGE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("stage", std.json.JsonValue.Text(stage)),
          std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(now - began))
        ]))));
        began = now;
      }
    };
    final candidate = buffer.preview();
    mark("stream_filter_preview");
    if (candidate != null) {
      final offered = offer(candidate);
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
          final next = Int64.add(end, raw.trajectory.durationNanoseconds());
          final timed = raw;
          laws.append(timed, preview.startDistance, preview.endDistance, preview.firstStage);
          raw = null;
          sourceFinished = preview.isFinalWindow;
          // Final source readiness owns the authored endpoint event even if
          // integer-clock integration lands a few ULPs before that endpoint.
          // The unchanged native inverse law handles final rest quantization.
          for (i in 0...authored.length) {
            if (!assigned[i]
              && (sourceFinished || authored[i].distance <= preview.endDistance)) {
              final event = authored[i];
              var tick = Int64.add(end, Trajectory.nanoseconds(timed.distanceToTime(event.distance)));
              tick = Int64.sub(tick, Trajectory.nanoseconds(event.leadSeconds));
              if (Int64.compare(tick, Int64.ofInt(0)) < 0) tick = Int64.ofInt(0);
              tick = Int64.add(tick, Trajectory.nanoseconds(buffer.lagSeconds));
              if (Int64.compare(tick, buffer.publishedThrough()) < 0) throw "Streaming event arrived after publication";
              events.push(TimedEvent(tick, event.channel, event.value, event.holdPolicy));
              assigned[i] = true;
              eventClocks[i] = tick;
            }
          }
          if (sourceFinished) {
            for (done in assigned) {
              if (!done) throw "Streaming event lies beyond the timed path";
            }
          }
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
    final begin = Int64.toFloat(candidate.startNs) * 1e-9;
    final finish = Int64.toFloat(candidate.endNs) * 1e-9;
    final duration = candidate.trajectory.durationSeconds();
    final lag = buffer.lagSeconds;
    final distances:Array<Float> = [];
    final times:Array<Float> = [];
    // Explicit geometry samples and midpoints keep their exact distance-law times.
    for (i in 0...prepared.distances.length * 2 - 1) {
      final at = i >> 1;
      final distance = i % 2 == 0
        ? prepared.distances[at] : (prepared.distances[at] + prepared.distances[at + 1]) * 0.5;
      if (distance < laws.firstDistance() || (distance > laws.lastDistance() && !sourceFinished)) continue;
      final time = laws.distanceToTime(distance) + lag;
      if (time >= begin && time <= finish) {
        distances.push(distance);
        times.push(time - begin);
      }
    }
    final steps = affine ? 1 : Math.max(1, Math.ceil(duration / 0.001)).toInt();
    final clocks = [for (i in 0...steps + 1) Math.min(Int64.toFloat(end) * 1e-9,
      Math.max(0.0, begin + duration * i / steps - lag))];
    final sampled = [for (distance in sampleDistances(clocks)) Math.max(0.0, Math.min(path.length(), distance))];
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
    final selected:Array<TimedEvent> = [];
    for (event in events) {
      if (Int64.compare(event.timeNs, candidate.startNs) >= 0 && (Int64.compare(event.timeNs,
        candidate.endNs) < 0 || (candidate.finalChunk && Int64.compare(event.timeNs,
        candidate.endNs) == 0))) {
        selected.push(TimedEvent(Int64.sub(event.timeNs, candidate.startNs),
          event.channel,
          event.value,
          event.holdPolicy));
      }
    }
    final state = candidate.trajectory.evaluate(duration);
    final pending = PendingMotion(index,
      startQ,
      state.positions,
      candidate.trajectory,
      selected,
      path,
      {
        distances: distances.copy(),
        times: times.copy(),
        authoredPolyline: referencePolyline,
        blendTolerance: blendTolerance,
        taskSampleDistances: sampled,
        checkDistances: distances,
        checkTimes: times
      }) {
        startVelocity = startV.copy(),
        startAcceleration = startA.copy(),
        continues = !candidate.finalChunk,
        filtered = true,
        filteredShaped = candidate.shaped,
        distanceOffset = offset,
        endDistance = sampled[sampled.length - 1],
        geometryMergeBudget = mergeBudget,
        geometryCurve = prepared.jointPath,
        geometryRefined = prepared.refined,
        feed
      };
    if (affine) pending.retainContext = executed -> captureContext(candidate);
    pending.accept = accept;
    pending.abandon = dispose;
    offeredFinal = candidate.finalChunk;
    return pending;
  }

  function timingSnapshot(begin:Int64,
      finish:Int64):materia.motion.planner.PathTimingSnapshot return laws.snapshot(begin,
    finish,
    laws.retainedWindows());

  function sampleDistances(seconds:Array<Float>):Array<Float> return laws.timesToDistances(seconds);

  function captureContext(candidate:TimedMotionChunk):materia.motion.trajectory.ExecutionPlanContext {
    if (disposed || chunk != candidate) throw "Publication source context is stale";
    final lag = Trajectory.nanoseconds(buffer.lagSeconds);
    final inputEnd = laws.durationTicks();
    function covered(clock:Int64):Int64 {
      if (Int64.compare(clock, Int64.ofInt(0)) < 0) return Int64.ofInt(0);
      return Int64.compare(clock, inputEnd) > 0 ? inputEnd : clock;
    }
    final clocks = timingSnapshot(covered(Int64.sub(candidate.startNs, lag)), covered(Int64.sub(candidate.endNs, lag)));
    defer clocks.dispose();
    final result = PathExecutionContext.capture(clocks,
      {beginNs: candidate.startNs, endNs: candidate.endNs, lagNs: lag},
      {
        path: path,
        curve: prepared.jointPath,
        distanceOffset: offset,
        feed: feed,
        authoredPolyline: referencePolyline,
        blendTolerance: blendTolerance
      },
      {
        opIndex: index,
        shaped: candidate.shaped,
        retimingBudget: retimingBudget
      });
    return result;
  }

  function accept(plan:ExecutionPlan):Void {
    final current = chunk;
    if (current == null) throw "Streaming chunk has already been retired";
    final state = plan.evaluate(plan.durationSeconds);
    buffer.retireCertified(current);
    startQ = state.positions;
    startV = state.velocities;
    startA = state.accelerations;
    current.dispose();
    chunk = null;
    final keep = buffer.retainedFrom();
    final localKeep = keep;
    laws.releaseBefore(Int64.compare(localKeep, Int64.ofInt(0)) < 0 ? Int64.ofInt(0) : localKeep);
    if (offeredFinal) dispose();
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    timing.dispose();
    buffer.dispose();
    chunk?.dispose();
    chunk = null;
    laws.dispose();
  }
}
