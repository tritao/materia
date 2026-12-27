package motionkit.robot;

import motionkit.robot.TimedMotionTransforms.MotionFilterSettings;
import motionkit.trajectory.ShaperImpulses;
import motionkit.trajectory.Trajectory;
import std.Int64;

private class BufferRevision {
  public function new() {}
}

/** Independently owned output and speculative retained context. */
@:allow(motionkit.robot.TimedMotionBuffer) class TimedMotionChunk implements std.Disposable {
  public final trajectory:Trajectory;
  public final startNs:Int64;
  public final endNs:Int64;
  public final finalChunk:Bool;
  public final shaped:Bool;
  final revision:BufferRevision;
  final retainedFrom:Int64;
  var nextBuffer:Null<Trajectory>;
  var disposed = false;

  function new(trajectory:Trajectory,
      start:Int64,
      end:Int64,
      finalChunk:Bool,
      shaped:Bool,
      revision:BufferRevision,
      retainedFrom:Int64,
      nextBuffer:Null<Trajectory>) {
    this.trajectory = trajectory;
    startNs = start;
    endNs = end;
    this.finalChunk = finalChunk;
    this.shaped = shaped;
    this.revision = revision;
    this.retainedFrom = retainedFrom;
    this.nextBuffer = nextBuffer;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    trajectory.dispose();
    nextBuffer?.dispose();
    nextBuffer = null;
  }
}

/** Worker-owned continuous filter context. Accepting raw timing here never
 * publishes execution. Retire a preview only after the caller certifies its
 * transformed motion, joining state and events. No accepted output is retimed.
 */
class TimedMotionBuffer implements std.Disposable {
  final pressureAdvance:Float;
  final pressureWindow:Float;
  final drivenJoint:Null<Int>;
  final impulses:Null<Array<ShaperImpulses>>;
  final projection:Null<CouplingProjection>;
  final pastNs:Int64;
  final futureNs:Int64;
  final taperNs:Int64;
  final tailNs:Int64;
  final maximumNs:Null<Int64>;
  public final lagSeconds:Float;
  var buffer:Null<Trajectory>;
  var origin:Int64 = Int64.ofInt(0);
  var end:Int64 = Int64.ofInt(0);
  var published:Int64 = Int64.ofInt(0);
  var finalInput = false;
  var disposed = false;
  var done = false;
  var revision:Null<BufferRevision>;

  public function new(settings:MotionFilterSettings,
      projection:Null<CouplingProjection>,
      drivenJoint:Null<Int>,
      ?maximumChunkSeconds:Float,
      eventLeadSeconds:Float = 0.0) {
    if (settings == null || !Math.isFinite(settings.pressureAdvance) || settings.pressureAdvance < 0
      || !Math.isFinite(settings.pressureAdvanceWindow) || settings.pressureAdvanceWindow <= 0
      || !Math.isFinite(settings.shapingDelay) || settings.shapingDelay < 0 || !Math.isFinite(eventLeadSeconds)
      || eventLeadSeconds < 0) {
      throw "Motion filter settings must be finite with a positive pressure window";
    }
    this.projection = projection;
    this.drivenJoint = drivenJoint;
    pressureAdvance = settings.pressureAdvance;
    pressureWindow = settings.pressureAdvanceWindow;
    var authored = settings.shaping;
    impulses = authored == null ? null : [for (joint in authored) new ShaperImpulses(joint.delays, joint.amplitudes)];
    lagSeconds = impulses == null ? 0.0 : settings.shapingDelay;
    var tail = 0.0;
    if (impulses != null) {
      for (joint in impulses) tail = Math.max(tail, joint.tail());
    }
    tailNs = Trajectory.nanoseconds(tail);
    var half = Trajectory.nanoseconds(pressureWindow * 0.5);
    if (Int64.compare(half, Int64.ofInt(1)) < 0) half = Int64.ofInt(1);
    taperNs = drivenJoint != null && pressureAdvance > 0 ? Int64.add(half, half) : Int64.ofInt(0);
    // A yet-unknown true end can introduce a full-window pressure taper.
    // Half-window averaging alone is insufficient to prove a stable prefix.
    pastNs = Int64.add(tailNs, taperNs);
    // Event lead and shaper lag are quantized separately by the event scheduler.
    // Rounding their Float difference can undercount the required future by a tick.
    var eventFuture = Int64.sub(Trajectory.nanoseconds(eventLeadSeconds), Trajectory.nanoseconds(lagSeconds));
    if (Int64.compare(eventFuture, Int64.ofInt(0)) < 0) eventFuture = Int64.ofInt(0);
    futureNs = Int64.compare(eventFuture, taperNs) > 0 ? eventFuture : taperNs;
    maximumNs = maximumChunkSeconds == null ? null : Trajectory.nanoseconds(maximumChunkSeconds);
    if (maximumNs != null && Int64.compare(maximumNs,
      Int64.ofInt(0)) <= 0) {
      throw "A publication budget must contain an integer clock tick";
    }
  }

  public function publishedThrough():Int64 return published;
  public function retainedFrom():Int64 return origin;
  public function finished():Bool return done;

  /** Restore a retained raw prefix and append a rest-ending replacement.
   * Borrows both inputs; the returned buffer owns copies. The input splice and
   * output admission clocks are separate because pressure advance sees future
   * input. This does not certify the handover or publish any motion: the caller
   * still checks the resulting output against the executing certified state.
   */
  public static function forReplacement(history:TimedMotionHistory,
      inputAnchorNs:Int64,
      replacement:Trajectory,
      outputAnchorNs:Int64):TimedMotionBuffer {
    if (history == null || replacement == null || Int64.compare(outputAnchorNs, history.originNs) < 0
      || Int64.compare(inputAnchorNs,
      outputAnchorNs) < 0 || Int64.compare(inputAnchorNs,
      history.endNs) > 0) {
      throw "Replacement filter clocks lie outside retained source history";
    }
    var result = new TimedMotionBuffer(history.filters(), history.projection(), history.drivenJoint);
    if (Int64.compare(history.originNs, Int64.ofInt(0)) > 0
      && Int64.compare(Int64.sub(outputAnchorNs, history.originNs),
      result.pastNs) < 0) {
      throw "Replacement filter has insufficient retained past context";
    }
    var nextEnd = Int64.add(inputAnchorNs, replacement.durationNanoseconds());
    if (Int64.compare(nextEnd, inputAnchorNs) <= 0 || Int64.compare(Int64.add(nextEnd,
      result.tailNs), nextEnd) < 0) {
      throw "Replacement filter duration is empty or overflows the clock";
    }
    var begin = Int64.sub(outputAnchorNs, result.pastNs);
    if (Int64.compare(begin,
      history.originNs) < 0 || Int64.compare(begin, result.taperNs) < 0) {
      begin = history.originNs;
    }
    var prefix:Null<Trajectory> = null;
    try {
      if (Int64.compare(inputAnchorNs, begin) > 0) prefix = history.copyRange(begin, inputAnchorNs);
      result.buffer = prefix == null ? replacement.sliceTicks(Int64.ofInt(0),
        replacement.durationNanoseconds()) : Trajectory.concatenate([
          prefix,
          replacement
        ]);
      result.origin = begin;
      result.end = nextEnd;
      result.published = outputAnchorNs;
      result.finalInput = true;
      prefix?.dispose();
      return result;
    } catch (error:Exception) {
      prefix?.dispose();
      result.dispose();
      throw error;
    }
  }

  /** Continue a moving source from its retained filter halo. New raw windows
   * append at inputAnchorNs; the buffer publishes at outputAnchorNs through
   * the ordinary filters and waits for a real final-input witness to flush.
   */
  public static function forContinuation(history:TimedMotionHistory,
      inputAnchorNs:Int64,
      outputAnchorNs:Int64,
      maximumChunkSeconds:Float,
      eventLeadSeconds:Float = 0.0):TimedMotionBuffer {
    if (history == null || Int64.compare(outputAnchorNs, history.originNs) < 0 || Int64.compare(inputAnchorNs,
      outputAnchorNs) < 0 || Int64.compare(inputAnchorNs,
      history.endNs) > 0) {
      throw "Continuation clocks lie outside retained source history";
    }
    var result = new TimedMotionBuffer(history.filters(),
      history.projection(),
      history.drivenJoint,
      maximumChunkSeconds,
      eventLeadSeconds);
    if (Int64.compare(history.originNs, Int64.ofInt(0)) > 0
      && Int64.compare(Int64.sub(outputAnchorNs, history.originNs),
      result.pastNs) < 0) {
      throw "Continuation filter has insufficient retained past context";
    }
    var begin = Int64.sub(outputAnchorNs, result.pastNs);
    if (Int64.compare(begin,
      history.originNs) < 0 || Int64.compare(begin, result.taperNs) < 0) {
      begin = history.originNs;
    }
    if (Int64.compare(inputAnchorNs, begin) > 0) result.buffer = history.copyRange(begin, inputAnchorNs);
    result.origin = begin;
    result.end = inputAnchorNs;
    result.published = outputAnchorNs;
    return result;
  }

  /** Preserve a true final filter tail after its raw source has ended.
   * There is no new raw motion to splice: the retained final-input witness and
   * complete past halo determine the remaining output through exact rest.
   */
  public static function forFinalTail(history:TimedMotionHistory, outputAnchorNs:Int64):TimedMotionBuffer {
    if (history == null || !history.finalInput) throw "Final filter tail needs completed raw input";
    var result = new TimedMotionBuffer(history.filters(), history.projection(), history.drivenJoint);
    var finish = Int64.add(history.endNs, result.tailNs);
    if (Int64.compare(finish, history.endNs) <= 0 || Int64.compare(outputAnchorNs, history.endNs) < 0
      || Int64.compare(outputAnchorNs,
      finish) >= 0) {
      throw "Final filter-tail anchor lies outside its remaining output";
    }
    var begin = Int64.sub(outputAnchorNs, result.pastNs);
    if (Int64.compare(begin,
      history.originNs) < 0 || Int64.compare(begin, result.taperNs) < 0) {
      begin = history.originNs;
    }
    result.buffer = history.copyRange(begin, history.endNs);
    result.origin = begin;
    result.end = history.endNs;
    result.published = outputAnchorNs;
    result.finalInput = true;
    return result;
  }

  /** Independent source/filter ownership, captured only while certifying a
   * publication. Bounded producer windows bound this retained raw context.
   */
  public function retainHistory(beginNs:Int64, endNs:Int64):TimedMotionHistory {
    ensureLive();
    var source = buffer;
    if (source == null || Int64.compare(beginNs, endNs) >= 0 || Int64.compare(beginNs,
      published) != 0) {
      throw "Motion history needs the current unpublished interval";
    }
    var begin = Int64.sub(beginNs, pastNs), finish = Int64.add(endNs, futureNs);
    if (Int64.compare(begin, origin) < 0) begin = origin;
    if (Int64.compare(finish, endNs) < 0 || Int64.compare(finish, end) > 0) finish = end;
    if (Int64.compare(begin, finish) >= 0) throw "Publication has no retained raw filter context";
    // Retain this publication and its filter halo, not the entire ten-second
    // producer window in every one-second plan.
    var raw = source.sliceTicks(Int64.sub(begin, origin), Int64.sub(finish, origin));
    try return new TimedMotionHistory(raw,
      begin,
      finish,
      finalInput && finish == end,
      new MotionFilterSettings(pressureAdvance:,
      pressureAdvanceWindow: pressureWindow,
      shaping: impulses,
      shapingDelay: lagSeconds),
      projection,
      drivenJoint);
    catch (error:Exception) {
      raw.dispose();
      throw error;
    }
  }

  /** Copies raw polynomials; their timing/geometry certificate belongs to the caller. */
  public function append(raw:Trajectory, finalRange:Bool):Void {
    ensureLive();
    if (finalInput) throw "Cannot append after the final filter input";
    if (raw == null) throw "Motion filter input is required";
    var duration = raw.durationNanoseconds(), nextEnd = Int64.add(end, duration);
    if (Int64.compare(duration, Int64.ofInt(0)) <= 0 || Int64.compare(nextEnd, end) <= 0
      || Int64.compare(Int64.add(nextEnd, tailNs),
      nextEnd) < 0) {
      throw "Motion filter input duration is empty or overflows the clock";
    }
    var previous = buffer;
    var copied = previous == null ? raw.sliceTicks(Int64.ofInt(0), duration) : Trajectory.concatenate([previous, raw]);
    buffer = copied;
    end = nextEnd;
    finalInput = finalRange;
    revision = null;
    previous?.dispose();
  }

  public function preview():Null<TimedMotionChunk> {
    ensureLive();
    revision = null;
    var source = buffer;
    if (source == null || done) return null;
    var available = finalInput ? Int64.add(end, tailNs) : Int64.sub(end, futureNs);
    if (Int64.compare(available, published) <= 0) return null;
    var limit = maximumNs, wanted = available;
    // Future input can extend a short stable suffix. Publishing it now creates
    // a moving chunk shorter than the executor/device refill horizon. Keep it
    // until the configured publication budget is ready; the true final tail
    // may be shorter because its endpoint is independently certified at rest.
    if (!finalInput && limit != null && Int64.compare(Int64.sub(available, published), limit) < 0) return null;
    if (limit != null && Int64.compare(limit,
      Int64.sub(available, published)) < 0) {
      wanted = Int64.add(published, limit);
    }
    var current = new BufferRevision();
    var owned:Array<Trajectory> = [];
    var output:Null<Trajectory> = null, retained:Null<Trajectory> = null;
    try {
      var filtered = source;
      if (drivenJoint != null && pressureAdvance > 0) {
        filtered = filtered.advanceJointContext(drivenJoint, pressureAdvance, pressureWindow, origin, finalInput);
        owned.push(filtered);
      }
      if (projection != null) {
        filtered = projection.trajectory(filtered);
        owned.push(filtered);
      }
      if (impulses != null) {
        filtered = filtered.shape([for (joint in impulses) joint.delays], [for (joint in impulses) joint.amplitudes]);
        owned.push(filtered);
        if (projection != null) {
          filtered = projection.trajectory(filtered);
          owned.push(filtered);
        }
      }
      var complete = finalInput && Int64.compare(wanted, Int64.add(end, tailNs)) == 0;
      var cut = Int64.sub(wanted, origin);
      if (!complete) {
        var interior = filtered.interiorTimeAtOrBefore(cut);
        if (interior == null || Int64.compare(interior, Int64.sub(published, origin)) <= 0) {
          for (part in owned) part.dispose();
          return null;
        }
        cut = interior;
        wanted = Int64.add(origin, cut);
      }
      output = filtered.sliceTicks(Int64.sub(published, origin), cut);
      var keep = Int64.sub(wanted, pastNs);
      if (Int64.compare(keep, origin) < 0 || Int64.compare(keep, taperNs) < 0) keep = origin;
      if (complete) keep = end;
      else retained = source.sliceTicks(Int64.sub(keep, origin), source.durationNanoseconds());
      var result = new TimedMotionChunk(output, published, wanted, complete, impulses != null, current, keep, retained);
      revision = current;
      for (part in owned) part.dispose();
      return result;
    } catch (error:Exception) {
      for (part in owned) part.dispose();
      output?.dispose();
      retained?.dispose();
      throw error;
    }
  }

  /** The caller has certified output and owns its execution plan independently. */
  public function retireCertified(chunk:TimedMotionChunk):Void {
    ensureLive();
    if (chunk == null || chunk.disposed || revision == null || chunk.revision != revision
      || Int64.compare(chunk.startNs,
      published) != 0) {
      throw "Motion filter preview is stale or foreign";
    }
    var previous = buffer;
    buffer = chunk.nextBuffer;
    chunk.nextBuffer = null;
    origin = chunk.retainedFrom;
    published = chunk.endNs;
    done = chunk.finalChunk;
    revision = null;
    previous?.dispose();
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    revision = null;
    buffer?.dispose();
    buffer = null;
  }
  function ensureLive():Void {
    if (disposed) throw "Motion filter buffer has been disposed";
  }
}
