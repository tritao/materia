package motionkit.planner;

import motionkit.path.PathTimeLaw;
import std.Int64;

/** One independently owned law and its epoch in the streamed source clock. */
class RetainedPathLaw {

  public function new(public final law:PathTimeLaw, public final beginNs:Int64, public final endNs:Int64) {}
}

/** Bounded, independently disposable source timing captured before publication
 * retires it. This owns clock laws, not a certificate or runtime revision.
 * A replacement must additionally bind to its certified executing plan and
 * retain its scalar envelopes and delayed shaping/filter source context.
 */
@:allow(motionkit.planner.TimedPathSeries) class PathTimingSnapshot implements std.Disposable {
  var disposed = false;
  public final beginNs:Int64;
  public final endNs:Int64;

  function new(final windows:Array<RetainedPathLaw>) {
    beginNs = windows[0].beginNs;
    endNs = windows[windows.length - 1].endNs;
  }

  /** Takes ownership of one normalized clock law. */
  public static function single(law:PathTimeLaw, durationNs:Int64):PathTimingSnapshot {
    if (law == null || Int64.compare(durationNs,
      Int64.ofInt(0)) <= 0) {
      throw "A timing snapshot needs a positive law interval";
    }
    return PathTimingSnapshot([RetainedPathLaw(law, Int64.ofInt(0), durationNs)]);
  }

  public function retainGeometry():Null<motionkit.path.NativeJointPath> {
    live();
    return windows[0].law.retainGeometry();
  }

  /** Independent distance coefficients on a covered interval, rebased to zero
   * time. Flatten publication epochs before retiming progress/event metadata;
   * this does not own previous plans or preserve their execution claims.
   */
  public function copyTrajectory(fromNs:Int64, toNs:Int64):motionkit.trajectory.Trajectory {
    live();
    if (Int64.compare(fromNs, beginNs) < 0 || Int64.compare(toNs,
      endNs) > 0 || Int64.compare(fromNs, toNs) >= 0) {
      throw "Distance snapshot needs a positive covered clock interval";
    }
    final parts:Array<motionkit.trajectory.Trajectory> = [];
    var cursor = fromNs;
    defer {
      for (part in parts) part.dispose();
    }
    for (window in windows) {
      final low = Int64.compare(fromNs, window.beginNs) > 0 ? fromNs : window.beginNs;
      final high = Int64.compare(toNs, window.endNs) < 0 ? toNs : window.endNs;
      if (Int64.compare(low, high) >= 0) continue;
      if (Int64.compare(low, cursor) != 0) throw "Distance snapshot has a clock gap";
      final source = window.law.copyTrajectory();
      {
        defer source.dispose();
        parts.push(source.sliceTicks(Int64.sub(low, window.beginNs), Int64.sub(high, window.beginNs)));
      }
      cursor = high;
    }
    if (Int64.compare(cursor, toNs) != 0) throw "Distance snapshot lost its final clock interval";
    final result = motionkit.trajectory.Trajectory.concatenate(parts);
    return result;
  }

  public function retain():PathTimingSnapshot {
    live();
    final owned:Array<RetainedPathLaw> = [];
    try {
      for (window in windows) owned.push(RetainedPathLaw(window.law.retain(), window.beginNs, window.endNs));
      return PathTimingSnapshot(owned);
    } catch (error:Exception) {
      for (window in owned) window.law.dispose();
      throw error;
    }
  }

  /** Borrow a normalized replacement law and retain the original clock prefix.
   * The splice is right-continuous, including inside an existing window. This
   * owns timing only: continuity, physical limits and runtime revision admission
   * remain the caller's certification responsibilities.
   */
  public function replaceTail(anchorNs:Int64,
      replacement:PathTimeLaw, durationNs:Int64, maxWindows:Int):PathTimingSnapshot {
    live();
    if (replacement == null || maxWindows <= 0 || Int64.compare(anchorNs,
      beginNs) < 0 || Int64.compare(anchorNs, endNs) > 0 || Int64.compare(durationNs,
      Int64.ofInt(0)) <= 0) {
      throw "Replacement timing needs covered clock bounds and a positive window budget";
    }
    final replacementEnd = Int64.add(anchorNs, durationNs);
    if (Int64.compare(replacementEnd, anchorNs) <= 0) throw "Replacement timing overflows the clock";
    final prefix:Array<RetainedPathLaw> = [];
    for (window in windows) {
      if (Int64.compare(window.beginNs, anchorNs) >= 0) break;
      if (prefix.length + 1 >= maxWindows) throw "Replacement timing exceeds its retained window budget";
      prefix.push(window);
    }
    final owned:Array<RetainedPathLaw> = [];
    try {
      for (window in prefix) {
        owned.push(RetainedPathLaw(window.law.retain(),
          window.beginNs,
          Int64.compare(window.endNs, anchorNs) < 0 ? window.endNs : anchorNs));
      }
      owned.push(RetainedPathLaw(replacement.retain(), anchorNs, replacementEnd));
      return PathTimingSnapshot(owned);
    } catch (error:Exception) {
      for (window in owned) window.law.dispose();
      throw error;
    }
  }

  /** Translate normalized suffix windows into the retained input clock.
   * Law-local time stays unchanged; this returns independent law ownership.
   */
  public function withEpochOffset(offsetNs:Int64):PathTimingSnapshot {
    live();
    if (Int64.compare(offsetNs, Int64.ofInt(0)) < 0) throw "Timing epoch offset must be nonnegative";
    final owned:Array<RetainedPathLaw> = [];
    try {
      for (window in windows) {
        final begin = Int64.add(window.beginNs, offsetNs);
        final end = Int64.add(window.endNs, offsetNs);
        if (Int64.compare(begin,
          window.beginNs) < 0 || Int64.compare(end, begin) <= 0) {
          throw "Timing epoch offset overflows the clock";
        }
        owned.push(RetainedPathLaw(window.law.retain(), begin, end));
      }
      return PathTimingSnapshot(owned);
    } catch (error:Exception) {
      for (window in owned) window.law.dispose();
      throw error;
    }
  }

  /** Keep the old prefix and a bounded multi-window suffix, right-continuous
   * at the admission clock. Borrows both snapshots and owns all returned laws.
   */
  public function replaceTailWith(anchorNs:Int64, suffix:PathTimingSnapshot, maxWindows:Int):PathTimingSnapshot {
    live();
    if (suffix == null) throw "Timing splice needs a retained suffix";
    suffix.live();
    if (maxWindows <= 0 || Int64.compare(anchorNs, beginNs) < 0 || Int64.compare(anchorNs, endNs) > 0
      || Int64.compare(suffix.beginNs,
      anchorNs) != 0) {
      throw "Timing splice needs covered matching clock epochs and a positive window budget";
    }
    final prefix:Array<RetainedPathLaw> = [];
    for (window in windows) {
      if (Int64.compare(window.beginNs, anchorNs) >= 0) break;
      prefix.push(window);
    }
    if (prefix.length + suffix.windows.length > maxWindows) throw "Timing splice exceeds its retained window budget";
    final owned:Array<RetainedPathLaw> = [];
    try {
      for (window in prefix) {
        owned.push(RetainedPathLaw(window.law.retain(),
          window.beginNs,
          Int64.compare(window.endNs, anchorNs) < 0 ? window.endNs : anchorNs));
      }
      for (window in suffix.windows) owned.push(RetainedPathLaw(window.law.retain(), window.beginNs, window.endNs));
      return PathTimingSnapshot(owned);
    } catch (error:Exception) {
      for (window in owned) window.law.dispose();
      throw error;
    }
  }

  /** Right-continuous at window boundaries, matching polynomial execution.
   * The returned law is independently owned by the caller.
   */
  public function retainAt(clockNs:Int64):{law:PathTimeLaw, localNs:Int64} {
    live();
    final window = windows[windowIndex(clockNs)];
    return {law: window.law.retain(), localNs: Int64.sub(clockNs, window.beginNs)};
  }

  /** One inverse call per window, preserving caller order and exact epochs. */
  public function distancesAt(clocks:Array<Int64>):Array<Float> {
    live();
    final groups:Array<Array<Float>> = [for (_ in windows) []];
    final indices:Array<Array<Int>> = [for (_ in windows) []];
    for (i in 0...clocks.length) {
      final index = windowIndex(clocks[i]);
      groups[index].push(Int64.toFloat(Int64.sub(clocks[i], windows[index].beginNs)) * 1e-9);
      indices[index].push(i);
    }
    final result = [for (_ in clocks) 0.0];
    for (index in 0...windows.length) {
      if (groups[index].length > 0) {
        final values = windows[index].law.timesToDistances(groups[index]);
        for (i in 0...values.length) result[indices[index][i]] = values[i];
      }
    }
    return result;
  }

  function windowIndex(clockNs:Int64):Int {
    if (Int64.compare(clockNs,
      beginNs) < 0 || Int64.compare(clockNs, endNs) > 0) {
      throw "Requested clock lies outside retained path timing";
    }
    var low = 0;
    var high = windows.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (Int64.compare(windows[middle].beginNs, clockNs) <= 0) low = middle + 1;
      else high = middle;
    }
    return low - 1;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (window in windows) window.law.dispose();
  }

  function live():Void {
    if (disposed) throw "Path timing snapshot has been disposed";
  }
}
