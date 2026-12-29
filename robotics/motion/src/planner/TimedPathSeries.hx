package materia.motion.planner;

import materia.motion.planner.PathTimingSnapshot.RetainedPathLaw;
import materia.motion.trajectory.Trajectory;
import std.Int64;

private struct TimedRange {
  public final timed:TimedPath;
  public final begin:Int64;
  public final end:Int64;
  public final firstDistance:Float;
  public final lastDistance:Float;
  public final firstStage:Int;
}

/** One owner's retained clock laws. Streaming keeps only filter/event context;
 * a whole-path request drains the same laws and joins their polynomial output.
 */
class TimedPathSeries implements std.Disposable {
  final ranges:Array<TimedRange> = [];
  var end = Int64.ofInt(0);
  var disposed = false;

  public function new() {}
  public function durationTicks():Int64 return end;
  public function retainedWindows():Int {
    live();
    return ranges.length;
  }
  public function firstDistance():Float {
    live();
    return ranges[0].firstDistance;
  }
  public function lastDistance():Float {
    live();
    return ranges[ranges.length - 1].lastDistance;
  }

  /** Takes ownership; the caller may borrow the result until it retires. */
  public function append(timed:TimedPath, firstDistance:Float, lastDistance:Float, firstStage:Int):Void {
    if (disposed || timed == null || !Math.isFinite(firstDistance) || !Math.isFinite(lastDistance)
      || lastDistance <= firstDistance || firstStage < 0) {
      throw "Invalid retained timing range";
    }
    final next = Int64.add(end, timed.trajectory.durationNanoseconds());
    if (Int64.compare(next, end) <= 0) throw "Retained timing duration is empty or overflows";
    ranges.push(TimedRange(timed:,
      begin: end,
      end: next,
      firstDistance:,
      lastDistance:,
      firstStage:));
    end = next;
  }

  public function distanceToTime(distance:Float):Float {
    live();
    var low = 0;
    var high = ranges.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (distance <= ranges[middle].lastDistance) high = middle;
      else low = middle + 1;
    }
    final range = ranges[low];
    return Int64.toFloat(range.begin) * 1e-9 + range.timed.distanceToTime(distance);
  }

  /** One bulk inverse call per retained law, preserving arbitrary caller order. */
  public function timesToDistances(seconds:Array<Float>):Array<Float> {
    live();
    final groups:Array<Array<Float>> = [for (_ in ranges) []];
    final indices:Array<Array<Int>> = [for (_ in ranges) []];
    for (i in 0...seconds.length) {
      if (!Math.isFinite(seconds[i])) throw "Timing inverse needs finite clock values";
      var low = 0;
      var high = ranges.length - 1;
      while (low < high) {
        final middle = (low + high) >> 1;
        if (seconds[i] <= Int64.toFloat(ranges[middle].end) * 1e-9) high = middle;
        else low = middle + 1;
      }
      groups[low].push(seconds[i] - Int64.toFloat(ranges[low].begin) * 1e-9);
      indices[low].push(i);
    }
    final distances = [for (_ in seconds) 0.0];
    for (range in 0...ranges.length) {
      if (groups[range].length > 0) {
        final mapped = ranges[range].timed.timesToDistances(groups[range]);
        for (i in 0...mapped.length) distances[indices[range][i]] = mapped[i];
      }
    }
    return distances;
  }

  public function releaseBefore(tick:Int64):Void {
    live();
    while (ranges.length > 1 && Int64.compare(ranges[0].end, tick) < 0) {
      final range = ranges.shift();
      if (range == null) throw "Missing timed path range";
      range.timed.releaseDistanceMap();
      range.timed.trajectory.dispose();
    }
  }

  /** Capture only windows touching the requested closed clock interval. The
   * caller supplies the range budget; exhaustion refuses before allocating
   * any retained law. Retirement of this series cannot invalidate the result.
   */
  public function snapshot(beginNs:Int64, endNs:Int64, maxRanges:Int):PathTimingSnapshot {
    live();
    if (maxRanges <= 0 || Int64.compare(beginNs,
      endNs) > 0 || Int64.compare(beginNs, ranges[0].begin) < 0 || Int64.compare(endNs,
      end) > 0) {
      throw "Path timing snapshot needs covered clock bounds and a positive range budget";
    }
    final selected:Array<TimedRange> = [];
    for (index => range in ranges) {
      if ((Int64.compare(range.end,
        beginNs) > 0 || (index == ranges.length - 1 && Int64.compare(range.end,
        beginNs) == 0)) && Int64.compare(range.begin,
        endNs) <= 0) {
        if (selected.length == maxRanges) throw "Path timing snapshot exceeds its retained range budget";
        selected.push(range);
      }
    }
    final owned:Array<RetainedPathLaw> = [];
    try {
      for (range in selected) owned.push(RetainedPathLaw(range.timed.retainLaw(), range.begin, range.end));
      return PathTimingSnapshot(owned);
    } catch (error:Exception) {
      for (window in owned) window.law.dispose();
      throw error;
    }
  }

  /** Transfers the joined output; its distance-law lifetime becomes the result's. */
  public function finish():TimedPath {
    live();
    if (ranges.length == 1) {
      final range = ranges.shift();
      if (range == null) throw "Missing timed path range";
      final result = range.timed;
      disposed = true;
      return result;
    }
    final joined = Trajectory.concatenate([for (range in ranges) range.timed.trajectory]);
    try {
      final result = TimedPath(joined,
        distanceToTime, [], dispose, timesToDistances, () -> {
          final bindings:Array<BindingConstraint> = [];
          for (range in ranges) {
            for (binding in range.timed.bindingConstraints) {
              bindings.push(BindingConstraint(range.firstStage + binding.spanIndex,
                binding.jointIndex,
                binding.kind,
                binding.limit));
            }
          }
          return bindings;
        }, () -> snapshot(Int64.ofInt(0), end, ranges.length));
      result.selectedJoints = ranges[0].timed.outputJoints();
      for (range in ranges) range.timed.trajectory.dispose();
      return result;
    } catch (error:Exception) {
      joined.dispose();
      throw error;
    }
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (range in ranges) {
      range.timed.releaseDistanceMap();
      range.timed.trajectory.dispose();
    }
    ranges.splice(0, ranges.length);
  }
  function live():Void {
    if (disposed || ranges.length == 0) throw "Timing series has no retained law";
  }
}
