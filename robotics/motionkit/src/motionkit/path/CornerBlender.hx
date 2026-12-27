package motionkit.path;

/** Planar blends with the continuity required by the timing law, bounded by authored deviation. */
class CornerBlender {
  /**
    Share of a blend tolerance the corner geometry may use. The rest bounds
    the error of timing the path and lowering it to joint motion, which is
    checked against the whole tolerance.
   **/
  public static inline final GEOMETRY_SHARE = 0.8;

  /**
    Share of the slower move's speed that a rounded corner must be able to keep to be worth rounding. A machine
    holds an arc of radius `r` at no more than `sqrt(a r)` (centripetal acceleration `v^2 / r` is bounded by the
    acceleration `a` it gives in the plane), so a corner between very short moves, which only a tiny arc can round
    within its tolerance, would be taken at next to no speed: stopping there costs about the same and spares the
    timing an arc it cannot resolve. See `minimumRadius`.
   **/
  public static inline final CORNER_SPEED_SHARE = 0.5;

  /**
    The tightest arc, metres, that a machine giving `acceleration` in the plane can take at `CORNER_SPEED_SHARE` of
    `speed`: `(share v)^2 / a`. Zero when the machine's acceleration is unknown (no minimum). A corner whose own
    tolerance asks for a tighter arc keeps it (`blendPerCorner`).
   **/
  public static function minimumRadius(speed:Float, acceleration:Float):Float {
    if (!(acceleration > 0.0) || !(speed > 0.0) || !Math.isFinite(speed) || !Math.isFinite(acceleration)) return 0.0;
    var kept = CORNER_SPEED_SHARE * speed;
    return kept * kept / acceleration;
  }

  public static function blend(path:GeometricPath,
      tolerance:Float,
      maxTurnAngleRadians:Float,
      minRadius:Float = 0.0,
      continuity:BlendContinuity = Curvature):BlendedGeometry {
    if (path == null || !Math.isFinite(tolerance) || tolerance < 0.0) throw "Invalid corner blend request";
    return blendPerCorner(path,
      [for (_ in 0...Math.max(0, path.primitives.length - 1).toInt()) tolerance],
      maxTurnAngleRadians,
      [for (_ in 0...Math.max(0, path.primitives.length - 1).toInt()) minRadius],
      continuity);
  }

  /**
    Each entry bounds deviation at the join after its authored primitive. `minRadii`, when given, is each corner's
    tightest worthwhile arc (`minimumRadius`); a corner whose arc would come out tighter, and under half of what its
    tolerance wanted, is stopped at.
   **/
  public static function blendPerCorner(path:GeometricPath,
      cornerTolerances:Array<Float>,
      maxTurnAngleRadians:Float,
      ?minRadii:Array<Float>,
      continuity:BlendContinuity = Curvature):BlendedGeometry {
    if (path == null || cornerTolerances == null
      || cornerTolerances.length != path.primitives.length - 1 || !Math.isFinite(maxTurnAngleRadians)
      || maxTurnAngleRadians <= 0.0 || maxTurnAngleRadians >= Math.PI) {
      throw "Invalid corner blend request";
    }
    for (tolerance in cornerTolerances) {
      if (!Math.isFinite(tolerance)
        || tolerance < 0.0) {
        throw "Invalid corner blend tolerance";
      }
    }
    if (minRadii != null
      && minRadii.length != cornerTolerances.length) {
      throw "Corner minimum radii must match the corners";
    }
    if (continuity == Tangent) return tangentBlends(path, cornerTolerances, maxTurnAngleRadians, minRadii);
    var count = path.primitives.length;
    var blends:Array<Null<PathPrimitive>> = [for (_ in 0...count) null];
    var startCuts = [for (_ in 0...count) 0.0];
    var endCuts = [for (_ in 0...count) 0.0];
    var diagnostics:Array<String> = [];
    var diagnosticCorners:Array<Int> = [];
    for (i in 0...(count - 1)) {
      var tolerance = cornerTolerances[i];
      var minRadius = minRadii == null ? 0.0 : minRadii[i];
      if (tolerance == 0.0) continue;
      var before = path.primitives[i], after = path.primitives[i + 1];
      var supported = (before.kind() == PathPrimitiveKind.Line || before.kind() == PathPrimitiveKind.Arc)
        && (after.kind() == PathPrimitiveKind.Line || after.kind() == PathPrimitiveKind.Arc);
      var corner = before.pointAt(before.length());
      if (corner.distanceTo(after.pointAt(0.0)) > 1e-8) throw 'Corner ${i + 1} is disconnected';
      var incoming = before.tangentAt(before.length()), outgoing = after.tangentAt(0.0);
      var dot = 0.0;
      for (axis in 0...3) dot += incoming[axis] * outgoing[axis];
      var turn = Math.acos(Math.max(-1.0, Math.min(1.0, dot)));
      // G1 is insufficient: a tangent line/arc junction still steps q''.
      var circular = before.kind() == PathPrimitiveKind.Circular || after.kind() == PathPrimitiveKind.Circular;
      if (GeometricPath.joinsC2(before, after)) continue;
      var reason:Null<String> = null;
      if (circular) reason = "circular primitive";
      else if (!supported) reason = "nonlinear primitive";
      else if (Math.abs(incoming[2]) > 1e-9 || Math.abs(outgoing[2]) > 1e-9
        || Math.abs(corner.z - after.pointAt(0.0).z) > 1e-9) {
        reason = "nonplanar primitive";
      }
      else if (turn >= maxTurnAngleRadians) reason = 'turn angle $turn exceeds blend limit';
      if (reason != null) {
        diagnostics.push('corner ${i + 1}: exact stop ($reason)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      var lines = before.kind() == PathPrimitiveKind.Line && after.kind() == PathPrimitiveKind.Line;
      // Symmetric zero-curvature quintic: midpoint setback is
      // 3/8 * cut * sin(turn/2). Reserve neighbouring trims independently.
      var cut = 0.45 * Math.min(before.length(), after.length());
      if (lines) cut = Math.min(cut, tolerance / (0.375 * Math.sin(turn * 0.5)));
      var accepted:Null<QuinticBlend> = null;
      for (_ in 0...16) {
        if (cut <= 1e-9) break;
        var candidate = new QuinticBlend(before, before.length() - cut, after, cut, 2.0 * cut);
        if (!candidate.isRegular()) {
          cut *= 0.5;
          continue;
        }
        var bound = 0.0;
        if (lines) {
          // Distance to a line segment is convex. Each half curve lies
          // in its Bezier control hull, which bounds distance continuously.
          for (point in candidate.controlHull(0.0, 0.5)) bound = Math.max(bound, distanceToPrimitive(point, before));
          for (point in candidate.controlHull(0.5, 1.0)) bound = Math.max(bound, distanceToPrimitive(point, after));
        } else {
          for (sample in 0...257) {
            var point = candidate.pointAtParameter(sample / 256.0);
            bound = Math.max(bound, Math.min(distanceToPrimitive(point, before), distanceToPrimitive(point, after)));
          }
          // Distance to the source union is 1-Lipschitz. The derivative
          // control hull bounds travel in parameter, without an arc-length
          // table's chord underestimate.
          bound += candidate.parameterSpeedBound() / 512.0;
        }
        if (bound <= tolerance) {
          // Admission heuristic only: continuous drive certification owns
          // acceleration/jerk feasibility after timing.
          var tightest = 0.0;
          for (sample in 0...65) {
            tightest = Math.max(tightest,
              Math.abs(candidate.curvatureAt(candidate.length() * sample / 64.0)));
          }
          var floor = Math.min(minRadius, 1.2 * tolerance);
          if (floor > 0.0 && tightest > 1.0 / floor) break;
          accepted = candidate;
          break;
        }
        cut *= Math.min(0.95, 0.95 * tolerance / bound);
      }
      if (accepted == null) {
        // A nonzero speed across a curvature step cannot have finite jerk.
        // Keep the authored geometry and require a rest boundary instead.
        diagnostics.push('corner ${i + 1}: exact stop (G2 blend tolerance unavailable)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      blends[i] = accepted;
      endCuts[i] = cut;
      startCuts[i + 1] = cut;
    }
    return finish(path, blends, startCuts, endCuts, diagnostics, diagnosticCorners);
  }

  /** Tangent continuity is sufficient for acceleration-limited timing. Circular
   * line fillets avoid imposing jerk-only stops on the TOPP-RA route. */
  static function tangentBlends(path:GeometricPath,
      cornerTolerances:Array<Float>,
      maxTurnAngleRadians:Float,
      minRadii:Null<Array<Float>>):BlendedGeometry {
    var count = path.primitives.length;
    var blends:Array<Null<PathPrimitive>> = [for (_ in 0...count) null];
    var startCuts = [for (_ in 0...count) 0.0];
    var endCuts = [for (_ in 0...count) 0.0];
    var diagnostics:Array<String> = [];
    var diagnosticCorners:Array<Int> = [];
    for (i in 0...(count - 1)) {
      var tolerance = cornerTolerances[i];
      var minRadius = minRadii == null ? 0.0 : minRadii[i];
      if (tolerance == 0.0) continue;
      var before = path.primitives[i];
      var after = path.primitives[i + 1];
      if (before.kind() == PathPrimitiveKind.Circular || after.kind() == PathPrimitiveKind.Circular) {
        diagnostics.push('corner ${i + 1}: exact stop (circular primitive)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      if (before.kind() != PathPrimitiveKind.Line || after.kind() != PathPrimitiveKind.Line) {
        if ((before.kind() == PathPrimitiveKind.Line || before.kind() == PathPrimitiveKind.Arc)
          && (after.kind() == PathPrimitiveKind.Line || after.kind() == PathPrimitiveKind.Arc)) {
          var corner = before.pointAt(before.length());
          if (corner.distanceTo(after.pointAt(0.0)) > 1e-8) throw 'Corner ${i + 1} is disconnected';
          var incoming = before.tangentAt(before.length());
          var outgoing = after.tangentAt(0.0);
          var dot = Math.max(-1.0, Math.min(1.0, incoming[0] * outgoing[0] + incoming[1] * outgoing[1]));
          var turn = Math.acos(dot);
          if (Math.abs(incoming[2]) > 1e-9
            || Math.abs(outgoing[2]) > 1e-9 || Math.abs(corner.z - after.pointAt(0.0).z) > 1e-9) {
            diagnostics.push('corner ${i + 1}: exact stop (nonplanar primitive)');
            diagnosticCorners.push(i + 1);
            continue;
          }
          if (turn < 1e-6) continue;
          if (turn >= maxTurnAngleRadians) {
            diagnostics.push('corner ${i + 1}: exact stop (turn angle $turn exceeds blend limit)');
            diagnosticCorners.push(i + 1);
            continue;
          }
          var cut = Math.min(tolerance * 1.5, 0.45 * Math.min(before.length(), after.length()));
          var accepted:Null<QuinticBlend> = null;
          for (_ in 0...12) {
            var candidate = new QuinticBlend(before, before.length() - cut, after, cut, 2.0 * cut);
            if (!candidate.isRegular()) {
              cut *= 0.5;
              continue;
            }
            var worst = 0.0;
            for (sample in 0...257) {
              var point = candidate.pointAtParameter(sample / 256.0);
              worst = Math.max(worst, Math.min(distanceToPrimitive(point, before), distanceToPrimitive(point, after)));
            }
            // Distance to a set is 1-Lipschitz. This half-sample travel
            // allowance bounds deviation between the checked points.
            if (worst + candidate.parameterSpeedBound() / 512.0 <= tolerance) {
              // Cutting less only tightens the blend, so a blend too tight to follow ends the search.
              var tightest = 0.0;
              for (sample in 0...65) {
                tightest = Math.max(tightest,
                  Math.abs(candidate.curvatureAt(candidate.length() * sample / 64.0)));
              }
              var floor = Math.min(minRadius, 1.2 * tolerance);
              if (floor > 0.0 && tightest > 1.0 / floor) break;
              accepted = candidate;
              break;
            }
            cut *= 0.5;
          }
          if (accepted == null || cut <= 1e-9) {
            diagnostics.push('corner ${i + 1}: exact stop (blend tolerance unavailable)');
            diagnosticCorners.push(i + 1);
            continue;
          }
          blends[i] = accepted;
          endCuts[i] = cut;
          startCuts[i + 1] = cut;
          continue;
        }
        var incoming = before.tangentAt(before.length());
        var outgoing = after.tangentAt(0.0);
        var alignment = 0.0;
        for (coordinate in 0...3) alignment += incoming[coordinate] * outgoing[coordinate];
        if (alignment < 0.99999) {
          diagnostics.push('corner ${i + 1}: exact stop (nonlinear primitive)');
          diagnosticCorners.push(i + 1);
        }
        continue;
      }
      var first = before as? LineSegment ?? throw new Exception('Corner ${i + 1} expected incoming line segment');
      var second = after as? LineSegment ?? throw new Exception('Corner ${i + 1} expected outgoing line segment');
      if (first.end.distanceTo(second.start) > 1e-8) throw 'Corner ${i + 1} is disconnected';
      var incoming = first.tangentAt(first.length());
      var outgoing = second.tangentAt(0.0);
      if (Math.abs(incoming[2]) > 1e-9 || Math.abs(outgoing[2]) > 1e-9 || Math.abs(first.end.z - second.end.z) > 1e-9) {
        diagnostics.push('corner ${i + 1}: exact stop (nonplanar line)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      var dot = Math.max(-1.0, Math.min(1.0, incoming[0] * outgoing[0] + incoming[1] * outgoing[1]));
      var cross = incoming[0] * outgoing[1] - incoming[1] * outgoing[0];
      var turn = Math.atan2(cross, dot);
      var magnitude = Math.abs(turn);
      if (magnitude < 1e-6) continue;
      if (magnitude >= maxTurnAngleRadians || magnitude >= Math.PI - 1e-6) {
        diagnostics.push('corner ${i + 1}: exact stop (turn angle $magnitude exceeds blend limit)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      var halfTangent = Math.tan(magnitude * 0.5);
      var radius = tolerance / (1.0 / Math.cos(magnitude * 0.5) - 1.0);
      var cut = Math.min(radius * halfTangent, 0.45 * Math.min(first.length(), second.length()));
      if (cut <= 1e-9) {
        diagnostics.push('corner ${i + 1}: exact stop (insufficient line length)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      var wanted = radius;
      radius = cut / halfTangent;
      if (radius < Math.min(minRadius, 0.5 * wanted)) {
        diagnostics.push('corner ${i + 1}: exact stop (blend radius below the minimum)');
        diagnosticCorners.push(i + 1);
        continue;
      }
      endCuts[i] = cut;
      startCuts[i + 1] = cut;
      var start = new PathPoint(first.end.x - incoming[0] * cut, first.end.y - incoming[1] * cut, first.end.z);
      var sign = turn < 0.0 ? -1.0 : 1.0;
      var center = new PathPoint(start.x - sign * incoming[1] * radius, start.y + sign * incoming[0] * radius, start.z);
      var startAngle = Math.atan2(start.y - center.y, start.x - center.x);
      blends[i] = new ArcSegment(center, radius, startAngle, turn);
    }
    return finish(path, blends, startCuts, endCuts, diagnostics, diagnosticCorners);
  }

  static function finish(path:GeometricPath,
      blends:Array<Null<PathPrimitive>>,
      startCuts:Array<Float>,
      endCuts:Array<Float>,
      diagnostics:Array<String>,
      diagnosticCorners:Array<Int>):BlendedGeometry {
    var count = path.primitives.length;
    var primitives:Array<PathPrimitive> = [];
    var sourcePrimitiveIndices:Array<Int> = [];
    for (i in 0...count) {
      var primitive = path.primitives[i];
      switch primitive {
        case line is LineSegment:
          primitives.push(new LineSegment(line.pointAt(startCuts[i]), line.pointAt(line.length() - endCuts[i])));
        case arc is ArcSegment:
          var direction = arc.sweepAngle < 0.0 ? -1.0 : 1.0;
          primitives.push(new ArcSegment(arc.center,
            arc.radius,
            arc.startAngle + direction * startCuts[i] / arc.radius,
            arc.sweepAngle - direction * (startCuts[i] + endCuts[i]) / arc.radius));
        case _:
          primitives.push(primitive);
      }
      sourcePrimitiveIndices.push(i);
      var blend = blends[i];
      if (blend != null) {
        primitives.push(blend);
        sourcePrimitiveIndices.push(i + 1);
      }
    }
    return new BlendedGeometry(new GeometricPath(primitives),
      diagnostics,
      sourcePrimitiveIndices,
      diagnosticCorners,
      startCuts,
      endCuts);
  }

  static function distanceToPrimitive(point:PathPoint, primitive:PathPrimitive):Float {
    final line = primitive as? LineSegment;
    if (line != null) {
      var tangent = line.tangentAt(0.0);
      var projection = (point.x
        - line.start.x) * tangent[0] + (point.y - line.start.y) * tangent[1] + (point.z - line.start.z) * tangent[2];
      return point.distanceTo(line.pointAt(Math.max(0.0, Math.min(line.length(), projection))));
    }
    var arc = primitive as? ArcSegment ?? throw new Exception("Expected ArcSegment primitive");
    var angle = Math.atan2(point.y - arc.center.y, point.x - arc.center.x);
    var best = Math.POSITIVE_INFINITY;
    for (shift in -2...3) {
      var candidate = angle + 2.0 * Math.PI * shift;
      var fraction = (candidate - arc.startAngle) / arc.sweepAngle;
      best = Math.min(best, point.distanceTo(arc.pointAt(arc.length() * Math.max(0.0, Math.min(1.0, fraction)))));
    }
    return best;
  }
}

class BlendedGeometry {
  public final path:GeometricPath;
  public final diagnostics:Array<String>;
  /** One-based authored corner index for each diagnostic. */
  public final diagnosticCorners:Array<Int>;
  /** Index of the authored primitive owning each output primitive. */
  public final sourcePrimitiveIndices:Array<Int>;
  /** Authored path distance removed at each source primitive's two ends. */
  public final startTrims:Array<Float>;
  public final endTrims:Array<Float>;
  public function new(path:GeometricPath,
      diagnostics:Array<String>,
      sourcePrimitiveIndices:Array<Int>,
      diagnosticCorners:Array<Int>,
      startTrims:Array<Float>,
      endTrims:Array<Float>) {
    this.path = path;
    this.diagnostics = diagnostics.copy();
    this.diagnosticCorners = diagnosticCorners.copy();
    this.sourcePrimitiveIndices = sourcePrimitiveIndices.copy();
    this.startTrims = startTrims.copy();
    this.endTrims = endTrims.copy();
  }
}
