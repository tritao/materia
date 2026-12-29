package materia.toolpath.motion;

import materia.motion.math.QuinticPolynomial;
import materia.motion.path.CornerBlender;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseDerivatives;
import materia.motion.path.PoseWaypoint;
import materia.motion.path.RuledPathPrimitive;

private struct WireCorner {
  public final allowed:Float;
  /** The half-width at which this corner alone would use its whole allowance, metres of path; infinite if straight. */
  public final reach:Float;
}

private struct FittedBlend {
  public final reach:Float;
  public final blend:RuledWireBlend;
}

struct RoundedWirePath {
  /** As long as the moves they replace, and each point at the same distance, so distances along the moves still hold. */
  public final primitives:Array<RuledPathPrimitive>;
  /** The corners that had a tolerance and still need a stop: `i` is where move `i` meets `i + 1`. */
  public final stops:Array<Int>;
}

/**
 * Rounds the corners of a wire path within a tolerance, so that a hot wire need not stop, and melt a pocket, at every
 * facet of a curved surface. Both stations share one curve parameter: the wire stays straight and neither face is
 * rounded on its own. Foam between the stations is at a weighted mean of the two, so it moves no further than they do.
 */
class WireCornerBlender {
  /** The change of station rate that the path timing takes without a stop. */
  static inline final STRAIGHT = 1e-6;
  /** Moves shorter than this share of the rounding around them join it, with the corners at both their ends. */
  static inline final JOIN_SHARE = 0.25;
  /** How far the curve of one corner leaves it, as a share of its half-width times the change of station rate: 3/16. */
  static inline final CORNER_DEVIATION = 0.19;
  static inline final MAX_SHRINKS = 24;

  /**
   * `tolerances[i]` is how far, in metres, either station may leave the corner where move `i` meets `i + 1`; zero
   * keeps it exact. Straight moves are rounded where they turn by at most `maxTurn` radians.
   */
  public static function round(moves:Array<RuledWirePrimitive>, tolerances:Array<Float>,
      maxTurn:Float):RoundedWirePath {
    if (moves.length == 0 || tolerances.length != moves.length - 1)
      throw "Wire rounding needs a tolerance for every corner";
    final stops:Array<Int> = [];
    final corners = [for (i in 0...tolerances.length) corner(moves, i, tolerances[i], maxTurn, stops)];
    final primitives:Array<RuledPathPrimitive> = [];
    var move = 0;
    var from = 0.0;
    while (move < moves.length) {
      var last = move;
      var fitted:Null<FittedBlend> = null;
      if (move < corners.length && corners[move] != null) {
        last = groupEnd(moves, corners, move);
        if (turns(corners, move, last)) fitted = fit(moves, corners, move, last);
        if (fitted == null && last > move) {
          last = move;
          if (turns(corners, move, last)) fitted = fit(moves, corners, move, last);
        }
        if (fitted == null && turns(corners, move, last)) stops.push(move);
      }
      final length = moves[move].length();
      final to = fitted == null ? length : length - fitted.reach;
      // Two corners can use up the whole of the move between them.
      if (to - from > 1e-9) primitives.push(moves[move].slice(from, to));
      if (fitted == null) {
        move++;
        from = 0;
      } else {
        primitives.push(fitted.blend);
        move = last + 1;
        from = fitted.reach;
      }
    }
    stops.sort((a, b) -> std.Comparison.compare(a, b));
    return RoundedWirePath(primitives:, stops:);
  }

  static function corner(moves:Array<RuledWirePrimitive>, index:Int, tolerance:Float, maxTurn:Float,
      stops:Array<Int>):Null<WireCorner> {
    if (!Math.isFinite(tolerance) || tolerance < 0) throw "Wire rounding needs a nonnegative finite tolerance";
    final before = moves[index];
    final after = moves[index + 1];
    final incoming = before.stationRatesAt(before.length());
    final outgoing = after.stationRatesAt(0);
    final change = faster([for (axis in 0...6) outgoing[axis] - incoming[axis]]);
    if (tolerance == 0) return null;
    // Halfway round, each station has the mean of its two rates, which a reversal would bring to rest.
    final middle = faster([for (axis in 0...6)(outgoing[axis] + incoming[axis]) / 2]);
    if (!before.stationsLinear() || !after.stationsLinear() || middle < Math.cos(maxTurn / 2)) {
      if (change > STRAIGHT) stops.push(index);
      return null;
    }
    final allowed = tolerance * CornerBlender.GEOMETRY_SHARE;
    return WireCorner(allowed:,
      reach: change <= STRAIGHT ? Math.POSITIVE_INFINITY : allowed / (CORNER_DEVIATION * change));
  }

  static function turns(corners:Array<Null<WireCorner>>, first:Int, last:Int):Bool {
    for (i in first...last + 1) {
      final corner = corners[i];
      if (corner != null && corner.reach < Math.POSITIVE_INFINITY) return true;
    }
    return false;
  }

  /**
   * The last corner that is rounded together with `first`. Kerf compensation turns one convex corner into several,
   * joined by moves of a few micrometres or less. A run of short chords is a curve and not one corner, so the moves on either
   * side have to dwarf the group too.
   */
  static function groupEnd(moves:Array<RuledWirePrimitive>, corners:Array<Null<WireCorner>>, first:Int):Int {
    var end = first;
    var joined = 0.0;
    for (i in first + 1...corners.length) {
      final here = corners[i - 1];
      final next = corners[i];
      final length = moves[i].length();
      if (here == null || next == null || length > JOIN_SHARE * Math.min(here.reach, next.reach)) break;
      joined += length;
      if (joined > JOIN_SHARE * moves[first].length()) break;
      // The move after this corner can be one more of the short ones: the group ends before a long one.
      if (joined <= JOIN_SHARE * moves[i + 1].length()) end = i;
    }
    return end;
  }

  static function fit(moves:Array<RuledWirePrimitive>, corners:Array<Null<WireCorner>>, first:Int,
      last:Int):Null<FittedBlend> {
    final before = moves[first];
    final after = moves[last + 1];
    var allowed = Math.POSITIVE_INFINITY;
    // Half of each neighbour is left for the corner at its other end.
    var reach = Math.min(before.length(), after.length()) / 2;
    for (i in first...last + 1) {
      final corner = corners[i];
      if (corner == null) return null;
      allowed = Math.min(allowed, corner.allowed);
      reach = Math.min(reach, corner.reach);
    }
    for (_ in 0...MAX_SHRINKS) {
      final path = [before.slice(before.length() - reach, before.length())];
      for (i in first + 1...last + 1) path.push(moves[i]);
      path.push(after.slice(0, reach));
      final blend = RuledWireBlend(path);
      if (blend.deviation <= allowed) return FittedBlend(reach:, blend:);
      reach *= 0.7;
    }
    return null;
  }

  /** The larger of the two stations' magnitudes of a vector over both. */
  public static function faster(value:Array<Float>):Float
    return Math.sqrt(Math.max(value[0] * value[0] + value[1] * value[1] + value[2] * value[2],
      value[3] * value[3] + value[4] * value[4] + value[5] * value[5]));
}

/**
 * A quintic in the six station coordinates that replaces a run of straight wire moves. It leaves and joins them with
 * their station rates and no acceleration, so the timing passes through without a stop.
 */
class RuledWireBlend implements RuledPathPrimitive {
  /** Proven bound on how far either station is from the moves replaced, metres. */
  public final deviation:Float;
  final spanLength:Float;
  /** Keeps the authored duration of the moves replaced. */
  final feed:Float;
  final positionTolerance:Float;
  final orientationTolerance:Float;
  final power:Array<Array<Float>>;
  final control:Array<Array<Float>>;

  public function new(path:Array<RuledWirePrimitive>) {
    if (path.length < 2) throw "A wire blend replaces at least two moves";
    final first = path[0];
    final last = path[path.length - 1];
    var length = 0.0;
    var seconds = 0.0;
    for (move in path) {
      if (!move.stationsLinear()) throw "A wire blend replaces straight station moves";
      length += move.length();
      seconds += move.length() / move.speedLimit();
    }
    spanLength = length;
    feed = length / seconds;
    positionTolerance = first.positionTolerance;
    orientationTolerance = first.orientationTolerance;
    final rest = [for (_ in 0...6) 0.0];
    power = QuinticPolynomial.hermite(first.stationCoordinatesAt(0), last.stationCoordinatesAt(last.length()),
      first.stationRatesAt(0), last.stationRatesAt(last.length()), rest, rest, length);
    // Points at equal distance can only overstate how far apart the curves are. Along one move their difference is
    // itself a quintic, inside the hull of its control points.
    control = QuinticPolynomial.bernstein(power);
    var worst = 0.0;
    var from = 0.0;
    for (index in 0...path.length) {
      final move = path[index];
      final to = index == path.length - 1 ? 1.0 : from + move.length() / length;
      worst = Math.max(worst, move.stationErrorBound(QuinticPolynomial.slice(control, from, to), 0, move.length()));
      from = to;
    }
    deviation = worst;
  }

  public function length():Float return spanLength;
  public function speedLimit():Float return feed;
  public function orientationPolicy():OrientationPolicy return FreeAboutTool;
  public function stationsLinear():Bool return false;
  public function stationErrorBound(curve:Array<Array<Float>>, from:Float, to:Float):Float
    return RuledWirePrimitive.stationHull(curve, QuinticPolynomial.slice(control, from / spanLength, to / spanLength));

  public function startWaypoint():PoseWaypoint return waypointAt(0);
  public function endWaypoint():PoseWaypoint return waypointAt(spanLength);
  public function stationCoordinatesAt(distance:Float):Array<Float> return derivative(distance, 0);
  public function stationRatesAt(distance:Float):Array<Float> return derivative(distance, 1);
  public function stationSecondAt(distance:Float):Array<Float> return derivative(distance, 2);

  public function waypointAt(distance:Float):PoseWaypoint
    return RuledWirePrimitive.stationWaypoint(stationCoordinatesAt(distance), positionTolerance, orientationTolerance);

  public function derivativesAt(distance:Float):PoseDerivatives
    return RuledWirePrimitive.stationDerivatives(stationCoordinatesAt(distance), stationRatesAt(distance),
      stationSecondAt(distance));

  function derivative(distance:Float, order:Int):Array<Float> {
    if (!Math.isFinite(distance) || distance < 0 || distance > spanLength)
      throw "Wire blend distance is outside its span";
    final fraction = distance / spanLength;
    final scale = Math.pow(spanLength, order);
    return [for (row in power) {
      var value = 0.0;
      for (k in 0...row.length - order) {
        final degree = row.length - 1 - k;
        var factor = 1.0;
        for (i in 0...order) factor *= degree - i;
        value = value * fraction + row[degree] * factor;
      }
      value / scale;
    }];
  }
}
