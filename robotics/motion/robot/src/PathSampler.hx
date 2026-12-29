package materia.motion.robot;

import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.path.RuledPathPrimitive;

/** A joint-space sample of a path: where, on which primitive, and the primitive arriving there. */
struct PathSample {
  public final distance:Float;
  public final primitive:PosePrimitive;
  public final local:Float;
  public final arriving:Null<{primitive:PosePrimitive, local:Float}>;
}

/** Geometry-only sampling before inverse kinematics and timing. No compiler or solver state is retained. */
class PathSampler {
  /**
    Most samples one timed section holds. An arm's samples each cost an inverse-kinematics search, so its budget is
    small; on a machine whose joints are an exact affine map a straight piece is one sample, and what a section costs is
    native memory (a sample is 2 KB).
   **/
  public static inline final MAX_SECTION_SAMPLES = 10000;
  public static inline final MAX_AFFINE_SECTION_SAMPLES = 100000;

  /** Check the number of spans, excluding the initial sample, against the solver's sampling budget. */
  public static function requireBudget(spans:Int, affine:Bool, opIndex:Int):Void {
    if (spans > (affine ? MAX_AFFINE_SECTION_SAMPLES
      : MAX_SECTION_SAMPLES)) {
      throw 'Motion program op $opIndex exceeds Cartesian sample budget';
    }
  }

  /**
    `path` split at its sharp corners, where one primitive's end tangent is not the next one's start tangent (authored
    task-velocity discontinuities, each timed from rest to rest), with each section's distance along it.
   **/
  public static function timingSections(path:PosePath):Array<{path:PosePath, offset:Float}> {
    final result:Array<{path:PosePath, offset:Float}> = [];
    final cursor = TimingSectionCursor(path);
    while (cursor.hasNext()) {
      final section = cursor.next();
      result.push({path: section.path, offset: section.offset});
    }
    return result;
  }

  /**
    Where to sample a path in joint space: every primitive boundary, so that
    each span lies on one primitive, and inside each primitive at most
    `cartesianResolution` apart and a quarter radian of turning apart. A
    boundary sample also names the primitive arriving at it.
   **/
  public static function samples(path:PosePath,
      cartesianResolution:Float, angularResolution:Float, exact:Bool):Array<PathSample> {
    final first = path.primitives[0];
    // On a machine whose joints are an exact affine map of the pose a straight piece needs no samples inside it.
    final samples:Array<PathSample> = [PathSample(distance: 0.0, primitive: first, local: 0.0, arriving: null)];
    var start = 0.0;
    // A distance-driven joint changes its rate's slope at its stations: they are sampled too.
    final stations = path.drive?.stations() ?? [];
    var stationAt = 0;
    for (k in 0...path.primitives.length) {
      final primitive = path.primitives[k];
      final length = primitive.length();
      final pieces = materia.motion.path.PoseSampling.pieces(primitive, cartesianResolution, angularResolution, exact);
      final locals = [for (piece in 1...pieces) length * piece / pieces];
      while (stationAt < stations.length && stations[stationAt] <= start + 1e-12) stationAt++;
      var extra = stationAt;
      while (extra < stations.length && stations[extra] < start + length - 1e-12) {
        locals.push(stations[extra] - start);
        extra++;
      }
      if (extra > stationAt) std.Comparison.sort(locals);
      // Exactly the end: `length * pieces / pieces` can round one ulp past it.
      locals.push(length);
      var previous = 0.0;
      for (index in 0...locals.length) {
        final local = locals[index];
        final last = index == locals.length - 1;
        if (!last && local - previous <= 1e-12) continue;
        previous = local;
        final next = last && k + 1 < path.primitives.length ? path.primitives[k + 1] : null;
        samples.push(next == null ? PathSample(distance: start + local, primitive:, local:,
          arriving: null)
          : PathSample(distance: start + length, primitive: next, local: 0.0, arriving: {
            primitive: primitive,
            local: length
          }));
      }
      start += length;
    }
    final tail = samples[samples.length - 1];
    samples[samples.length - 1] = PathSample(distance: path.length(),
      primitive: tail.primitive,
      local: tail.local,
      arriving: tail.arriving);
    return samples;
  }

  /** A path has one coordinate domain throughout. */
  public static function ruled(path:PosePath):Bool {
    final value = (path.primitives[0] is RuledPathPrimitive);
    for (primitive in path.primitives) {
      if ((primitive is RuledPathPrimitive) != value)
        throw "A path cannot mix tool-point and ruled-station coordinates";
    }
    return value;
  }

  public static function stationValues(values:Array<Float>):Array<Float> {
    if (values == null || values.length != 6) throw "Ruled coordinates need both three-dimensional station points";
    for (value in values) {
      if (!Math.isFinite(value)) throw "Ruled coordinates must be finite";
    }
    return values;
  }

  /**
   * Velocity changes on either face require a stop, including a change in
   * the slower face's speed ratio with no change of its direction.
   */
  public static function stationTurn(before:PosePrimitive, after:PosePrimitive):Float {
    if (!(before is RuledPathPrimitive) || !(after is RuledPathPrimitive)) return 0;
    final a = before;
    final b = after;
    final arriving = stationValues(a.stationRatesAt(a.length()));
    final leaving = stationValues(b.stationRatesAt(0));
    var turn = 0.0;
    for (i in 0...6) turn = Math.max(turn, Math.abs(arriving[i] - leaving[i]));
    return turn;
  }

  /**
   * Feed bounds the faster station. This also covers an authored ruled
   * primitive using a different common-distance scale.
   */
  public static function stationFeed(primitive:PosePrimitive, distance:Float, feed:Float):Float {
    if (!(primitive is RuledPathPrimitive)) return feed;
    final wire = primitive;
    final rates = stationValues(wire.stationRatesAt(distance));
    final a = rates[0] * rates[0] + rates[1] * rates[1] + rates[2] * rates[2];
    final b = rates[3] * rates[3] + rates[4] * rates[4] + rates[5] * rates[5];
    final fastest = Math.sqrt(Math.max(a, b));
    if (!(fastest > 0) || !Math.isFinite(fastest)) throw "Ruled motion needs a finite nonzero station speed";
    return feed / fastest;
  }
}

/** Lazily constructs only the current exact-stop section and its local drive. */
class TimingSectionCursor {
  final source:PosePath;
  var first:Int = 0;
  public function new(source:PosePath) this.source = source;
  public function hasNext():Bool return first < source.primitives.length;
  public function next():{path:PosePath, offset:Float, last:Bool} {
    if (!hasNext()) throw "Timing section cursor is finished";
    var begin = first, end = source.primitives.length;
    for (k in (begin + 1)...source.primitives.length) {
      if (source.requiresRestBefore(k)) {
        end = k;
        break;
      }
      final before = source.primitives[k - 1], after = source.primitives[k];
      final arriving = before.derivativesAt(before.length()), leaving = after.derivativesAt(0.0);
      final beforeAngular = ToolFreedom.requiredAngular(before.endWaypoint().pose,
        arriving.angular,
        before.orientationPolicy());
      final afterAngular = ToolFreedom.requiredAngular(after.startWaypoint().pose,
        leaving.angular,
        after.orientationPolicy());
      var turn = PathSampler.stationTurn(before, after);
      for (axis in 0...3) {
        turn = Math.max(turn,
          Math.max(Math.abs(arriving.linear[axis] - leaving.linear[axis]),
          Math.abs(beforeAngular[axis] - afterAngular[axis])));
      }
      if (turn > 1e-6) {
        end = k;
        break;
      }
    }
    first = end;
    return {
      path: begin == 0 && end == source.primitives.length ? source : source.sub(begin, end),
      offset: source.startOf(begin),
      last: end == source.primitives.length
    };
  }
}
