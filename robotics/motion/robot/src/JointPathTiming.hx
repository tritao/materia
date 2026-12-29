package materia.motion.robot;

import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.trajectory.Trajectory;
import std.Int64;

/** Time certified straight joint edges with synchronized, jerk-limited stops. */
class JointPathTiming {
  final velocity:Array<Float>;
  final acceleration:Array<Float>;
  final jerk:Array<Float>;
  var edgeTimes:Map<String, Int64> = [];
  var lowerTimes:Map<String, Float> = [];
  var edgeTimeCount = 0;
  var lowerTimeCount = 0;
  public private(set) var durationCacheHits:Int = 0;
  public private(set) var lowerBoundCacheHits:Int = 0;

  public function new(rates:Array<JointMotionRates>) {
    if (rates == null || rates.length == 0) throw "Joint path timing needs joint rates";
    velocity = [for (rate in rates) rate.velocity];
    acceleration = [for (rate in rates) rate.acceleration];
    jerk = [for (rate in rates) rate.jerk];
  }

  public function trajectory(path:Array<Array<Float>>):Trajectory {
    if (path == null || path.length < 2) throw "Joint path timing needs its two endpoints";
    final zero = [for (_ in 0...velocity.length) 0.0];
    final segments:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> = [];
    var offset = Int64.ofInt(0);
    for (index in 1...path.length) {
      final edge = Trajectory.generateStateToState({position: path[index - 1], velocity: zero, acceleration: zero},
        path[index],
        {velocity: velocity, acceleration: acceleration, jerk: jerk},
        {phase: true});
      var last = Int64.ofInt(0);
      for (segment in edge.segments()) {
        segments.push({
          timeFromStartNs: segment.timeFromStartNs + offset,
          durationNs: segment.durationNs,
          coefficients: segment.coefficients
        });
        last = segment.timeFromStartNs + segment.durationNs;
      }
      offset = offset + last;
      edge.dispose();
    }
    return Trajectory.fromSegments(segments);
  }

  /**
   * Time a certified joint path passing its interior waypoints without stopping where `space`
   * proves the curved motion clear. Each waypoint gets a pass velocity: per joint, the slower
   * of its two edges' average speeds when both edges move it the same way, else zero. A segment
   * whose motion `space` cannot cover with clear boxes halves the pass speeds at its ends, down
   * to the certified straight edge stopped at both ends, so the result is never less clear than
   * `trajectory(path)`; it is used only when it is also faster.
   */
  public function blended(path:Array<Array<Float>>,
      space:materia.motion.planner.BoxClearanceSpace, depthLimit:Int = 14):Trajectory {
    if (path == null || path.length < 2) throw "Joint path timing needs its two endpoints";
    if (space.dimension() != velocity.length) throw "Blended joint timing needs a space of its joint dimension";
    final count = velocity.length;
    final last = path.length - 1;
    if (last < 2) return trajectory(path);
    final zero = [for (_ in 0...count) 0.0];
    final restSeconds = [for (index in 1...path.length) {
      final edge = Trajectory.generateStateToState({position: path[index - 1], velocity: zero, acceleration: zero},
        path[index],
        {velocity: velocity, acceleration: acceleration, jerk: jerk},
        {phase: true});
      final seconds = edge.durationSeconds();
      edge.dispose();
      seconds;
    }];
    final pass = [for (index in 0...path.length) {
      if (index == 0 || index == last || restSeconds[index - 1] <= 0 || restSeconds[index] <= 0) zero.copy();
      else [for (joint in 0...count) {
        final incoming = (path[index][joint] - path[index - 1][joint]) / restSeconds[index - 1];
        final outgoing = (path[index + 1][joint] - path[index][joint]) / restSeconds[index];
        if (incoming * outgoing <= 0)
          0.0 else (if (incoming > 0) 1.0 else -1.0) * Math.min(Math.min(Math.abs(incoming), Math.abs(outgoing)),
            velocity[joint]);
      }];
    }];
    final scale = [for (_ in 0...path.length) 1.0];
    function moving(index:Int):Bool {
      if (scale[index] == 0.0) return false;
      for (value in pass[index]) {
        if (value != 0.0) return true;
      }
      return false;
    }
    function velocityAt(index:Int):Array<Float> return [for (value in pass[index]) value * scale[index]];
    var timed:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> = [];
    var settled = false;
    while (!settled) {
      settled = true;
      timed = [];
      var offset = Int64.ofInt(0);
      // Each segment starts from the state the previous one actually ends in: a segment that
      // ends moving lands within a nanosecond's travel of its waypoint, and the joins must be exact.
      var position = path[0].copy();
      var current = zero.copy();
      var accelerationNow = zero.copy();
      for (index in 1...path.length) {
        final from = index - 1;
        final straight = !moving(from) && !moving(index);
        // Stopped at both ends, the segment is the certified straight edge itself.
        final motion = straight ? Trajectory.generateStateToState({
          position: position,
          velocity: zero,
          acceleration: zero
        },
          path[index],
          {velocity: velocity, acceleration: acceleration, jerk: jerk},
          {phase: true}) : Trajectory.generateStateToState({
            position: position,
            velocity: current,
            acceleration: accelerationNow
          },
          path[index],
          {velocity: velocity, acceleration: acceleration, jerk: jerk},
          {phase: false, targetVelocity: velocityAt(index)});
        if (!straight && !certified(space, motion, velocity, depthLimit)) {
          motion.dispose();
          settled = false;
          for (end in [from, index]) {
            if (scale[end] > 0.0) scale[end] = scale[end] > 0.125 ? scale[end] / 2 : 0.0;
          }
          break;
        }
        var end = Int64.ofInt(0);
        for (piece in motion.segments()) {
          timed.push({
            timeFromStartNs: piece.timeFromStartNs + offset,
            durationNs: piece.durationNs,
            coefficients: piece.coefficients
          });
          end = piece.timeFromStartNs + piece.durationNs;
        }
        offset = offset + end;
        final state = motion.evaluate(motion.durationSeconds());
        position = state.positions.copy();
        current = state.velocities.copy();
        accelerationNow = state.accelerations.copy();
        motion.dispose();
      }
    }
    final result = Trajectory.fromSegments(timed);
    final stopped = trajectory(path);
    if (result.durationSeconds() < stopped.durationSeconds()) {
      stopped.dispose();
      return result;
    }
    result.dispose();
    return stopped;
  }

  /**
   * Whether `space` proves every configuration `motion` passes clear: each time interval's box
   * encloses its actual polynomials, falling back to the speed bound if unrepresentable. Intervals that are
   * not proven are halved to `depthLimit`; one whose midpoint itself collides fails at once.
   */
  public static function certified(space:materia.motion.planner.BoxClearanceSpace,
      motion:Trajectory,
      speed:Array<Float>,
      depthLimit:Int,
      ?onFailure:(String) -> Void):Bool {
    if (space == null || motion == null || speed == null || depthLimit < 0
      || speed.length != space.dimension() || motion.jointCount() != speed.length) {
      throw "Motion certification requires matching space, trajectory and speed dimensions and a nonnegative depth";
    }
    for (value in speed) {
      if (!Math.isFinite(value) || value < 0)
        throw "Motion certification requires finite nonnegative joint speed bounds";
    }
    final count = speed.length;
    final lower = space.lower();
    final upper = space.upper();
    final durationNs = motion.durationNanoseconds();
    final two = Int64.ofInt(2);
    var pending:Array<{start:Int64, end:Int64, depth:Int}> = [{start: Int64.ofInt(0), end: durationNs, depth: 0}];
    while (pending.length > 0) {
      final centres:Array<Float> = [];
      final widths:Array<Float> = [];
      final middles:Array<Array<Float>> = [];
      for (interval in pending) {
        final span = interval.end - interval.start;
        final half = span / two;
        final middle = motion.evaluateNanoseconds(interval.start + half).positions.copy();
        middles.push(middle);
        // Integer windows partition the executor clock without gaps,
        // including at long epochs where Float cannot represent every ns.
        final bounds = motion.positionBounds(interval.start, interval.end);
        for (joint in 0...count) {
          var centre = middle[joint];
          var width = speed[joint] * Int64.toFloat(span - half) * 1e-9 * (1 + 1e-12) + 1e-15;
          if (bounds != null) {
            final low = bounds.lower[joint];
            final high = bounds.upper[joint];
            final boundedCentre = low * 0.5 + high * 0.5;
            final boundedWidth = Math.max(boundedCentre - low, high - boundedCentre) * (1 + 1e-12) + 1e-15;
            if (Math.isFinite(boundedCentre) && Math.isFinite(boundedWidth)) {
              centre = boundedCentre;
              width = boundedWidth;
            }
          }
          centres.push(centre);
          widths.push(width);
        }
      }
      final clear = space.boxesClear(centres, widths, pending.length);
      // A box must also stay within the joint limits, which the curve can overshoot.
      for (index in 0...pending.length) {
        for (joint in 0...count) {
          if (centres[index
            * count + joint] - widths[index * count + joint] < lower[joint]
            || centres[index * count + joint] + widths[index * count + joint] > upper[joint]) {
            clear[index] = false;
          }
        }
      }
      final next:Array<{start:Int64, end:Int64, depth:Int}> = [];
      for (index in 0...pending.length) {
        if (!clear[index]) {
          final interval = pending[index];
          final middle = middles[index];
          var outside = false;
          for (joint in 0...count) {
            if (middle[joint] < lower[joint] || middle[joint] > upper[joint]) outside = true;
          }
          final violation = outside ? "joint limit" : space.invalid(middle);
          if (interval.depth >= depthLimit || Int64.compare(interval.end - interval.start, Int64.ofInt(1)) <= 0
            || violation != null) {
            if (onFailure != null) {
              onFailure('interval ${interval.start}..${interval.end} ns: '
                + (violation ?? "clearance bound remains open"));
            }
            return false;
          }
          final half = interval.start + (interval.end - interval.start) / two;
          next.push({start: interval.start, end: half, depth: interval.depth + 1});
          next.push({start: half, end: interval.end, depth: interval.depth + 1});
        }
      }
      pending = next;
    }
    return true;
  }

  /** The same timing used for execution; release its temporary native trajectory. */
  public function duration(path:Array<Array<Float>>):Float {
    if (path == null || path.length < 2) throw "Joint path timing needs its two endpoints";
    var moving = false;
    for (point in path) {
      if (point.length
        != velocity.length) {
        throw "Joint path timing received the wrong joint dimension";
      }
    }
    for (index in 1...path.length) {
      for (joint in 0...velocity.length) {
        if (path[index - 1][joint]
          != path[index][joint]) {
          moving = true;
        }
      }
    }
    if (!moving) return 0.0;
    var total = Int64.ofInt(0);
    for (index in 1...path.length) {
      final from = path[index - 1];
      final to = path[index];
      final key = materia.motion.planner.PlannerQueryKey.of(from) + materia.motion.planner.PlannerQueryKey.of(to);
      var duration = edgeTimes.get(key);
      if (duration == null) {
        final zero = [for (_ in velocity) 0.0];
        final edge = Trajectory.generateStateToState({position: from, velocity: zero, acceleration: zero},
          to,
          {velocity: velocity, acceleration: acceleration, jerk: jerk},
          {phase: true});
        duration = edge.durationNanoseconds();
        edge.dispose();
        if (edgeTimeCount >= 8192) {
          edgeTimes = [];
          edgeTimeCount = 0;
        }
        edgeTimes.set(key, duration);
        edgeTimeCount++;
      } else {
        durationCacheHits++;
      }
      total = total + duration;
    }
    return Int64.toFloat(total) * 1e-9;
  }

  /**
   * Improve bends using executed edge time, while certifying every replacement edge. Null when an edge of
   * `path` itself is not clear in `space`: a sampled planner route the continuous check refuses is no
   * certificate, and its caller drops that candidate.
   */
  public function refine(space:materia.motion.planner.PlannerSpace,
      path:Array<Array<Float>>, passes:Int = 4):Null<Array<Array<Float>>> {
    if (path == null || path.length < 2 || passes < 0 || space.dimension()
      != velocity.length) {
      throw "Joint path refinement needs a path, matching space and nonnegative pass count";
    }
    final result = [for (point in path) point.copy()];
    final originalEdges:Array<Float> = [];
    for (point in result) {
      if (point.length != velocity.length
        || space.invalid(point) != null) {
        throw "Joint path refinement received an invalid configuration";
      }
    }
    for (index in 1...result.length) {
      for (value in result[index - 1]) originalEdges.push(value);
      for (value in result[index]) originalEdges.push(value);
    }
    for (clear in space.edgesClear(originalEdges, result.length - 1)) {
      if (!clear) return null;
    }
    for (pass in 0...passes) {
      var improved = false;
      for (offset in 1...result.length - 1) {
        final index = pass % 2 == 0 ? offset : result.length - 1 - offset;
        final before = result[index - 1];
        final current = result[index];
        final after = result[index + 1];
        var seconds = duration([before, current, after]);
        for (fraction in [1.0, 0.5, 0.25]) {
          final candidate = [for (joint in 0...current.length) current[joint]
            + fraction * ((before[joint] + after[joint]) / 2 - current[joint])];
          if (space.invalid(candidate) != null) continue;
          final proposed = duration([before, candidate, after]);
          if (proposed >= seconds - 1e-6) continue;
          final edges = before.concat(candidate).concat(candidate).concat(after);
          final clear = space.edgesClear(edges, 2);
          if (!clear[0] || !clear[1]) continue;
          result[index] = candidate;
          seconds = proposed;
          improved = true;
        }
      }
      // Moving a bend can make its neighbouring edge newly visible. Remove
      // the stop only when that complete edge is clear and actually faster.
      var index = 1;
      while (index < result.length - 1) {
        final before = result[index - 1];
        final current = result[index];
        final after = result[index + 1];
        if (duration([before, after]) < duration([before, current, after]) - 1e-6
          && space.edgesClear(before.concat(after),
          1)[0]) {
          result.splice(index, 1);
          improved = true;
        } else {
          index++;
        }
      }
      if (!improved) break;
    }
    return result;
  }

  /** Independent joint minima bound any rest-to-rest path, including detours. */
  public function lowerBound(from:Array<Float>, to:Array<Float>):Float {
    if (from.length != velocity.length
      || to.length != velocity.length) {
      throw "Joint timing endpoints must match the joint rates";
    }
    final key = materia.motion.planner.PlannerQueryKey.of(from) + materia.motion.planner.PlannerQueryKey.of(to);
    if (lowerTimes.exists(key)) {
      lowerBoundCacheHits++;
      return lowerTimes.get(key);
    }
    var seconds = 0.0;
    for (joint in 0...velocity.length) {
      final motion = Trajectory.generateStateToState({position: [from[joint]], velocity: [0.0], acceleration: [0.0]},
        [to[joint]],
        {velocity: [velocity[joint]], acceleration: [acceleration[joint]], jerk: [jerk[joint]]},
        {phase: true});
      seconds = Math.max(seconds, motion.durationSeconds());
      motion.dispose();
    }
    if (lowerTimeCount >= 8192) {
      lowerTimes = [];
      lowerTimeCount = 0;
    }
    lowerTimes.set(key, seconds);
    lowerTimeCount++;
    return seconds;
  }
}
