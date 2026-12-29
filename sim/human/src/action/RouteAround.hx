package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanTargetBox;

/**
 * Bends a walking route around the platforms in its way. A platform is a box seen from above, grown by the body's half-width
 * (`padding`); a route is the shortest path that keeps out of every grown footprint, found on the visibility graph of the
 * route's ends and the footprints' corners. Boxes that do not reach the body's height (a floor slab, a part on the floor) are not
 * in the way. Where a route begins or ends beside a platform, as at a stance, the platform is only grown as far as that end
 * stands from it, so a worker standing at an edge can walk away from it without the edge ruling out the start. A route no path
 * satisfies is returned as it was.
 */
class RouteAround {
  /** Boxes whose vertical span lies wholly outside this band, in metres above the floor, are walked over or under. */
  public static inline final BODY_BOTTOM = 0.15;
  public static inline final BODY_TOP = 1.7;
  /** How far inside a footprint a route may graze its edge, and how far the corners are pushed out so a route round one clears it. */
  static inline final GRAZE = 1e-4;
  static inline final CLEAR = 2e-3;

  /** How far a footprint is grown for this body: its shoulder half-width and a hand's breadth. */
  public static function paddingFor(body:HumanBody):Float return body.description.shoulderWidth * 0.5 + 0.08;

  /** The boxes a standing body can collide with. */
  public static function blocking(boxes:Array<HumanTargetBox>):Array<HumanTargetBox> return [
    for (box in boxes) if (box.center[2] + box.halfExtents[2] > BODY_BOTTOM
      && box.center[2] - box.halfExtents[2] < BODY_TOP) box
  ];

  /** The route (floor points, each [x, y]) with every leg bent round the footprints in its way. */
  public static function route(points:Array<Array<Float>>,
      boxes:Array<HumanTargetBox>, padding:Float):Array<Array<Float>> {
    final obstacles = blocking(boxes);
    if (obstacles.length == 0 || points.length < 2) return points;
    final result = [points[0]];
    for (index in 1...points.length) {
      final leg = leg(result[result.length - 1], points[index], obstacles, padding);
      for (step in 1...leg.length) result.push(leg[step]);
    }
    return result;
  }

  /**
   * Where to step first when a walk sets off from closer to a platform than the padding and does not head away from it: a
   * point straight out from the nearest edge, clear of the padding, to be walked backwards. The body is wider and deeper than
   * its root, so turning to the heading there, or walking a route that hugs the edge, sweeps its front through the platform.
   */
  public static function stepBack(from:Array<Float>,
      next:Array<Float>, obstacles:Array<HumanTargetBox>, padding:Float):Null<Array<Float>> {
    var best:Null<Array<Float>> = null;
    var deepest = 0.0;
    for (box in obstacles) {
      final near = outside(from[0], from[1], box);
      if (near <= 0.0 || near >= padding - 0.01) continue;
      // The nearest point of the footprint, found from the gradient of the distance.
      var gx = (outside(from[0] + 1e-3, from[1], box) - outside(from[0] - 1e-3, from[1], box)) / 2e-3;
      var gy = (outside(from[0], from[1] + 1e-3, box) - outside(from[0], from[1] - 1e-3, box)) / 2e-3;
      final length = Math.sqrt(gx * gx + gy * gy);
      if (length < 1e-6) continue;
      gx /= length;
      gy /= length;
      final dx = next[0] - from[0];
      final dy = next[1] - from[1];
      final run = Math.sqrt(dx * dx + dy * dy);
      if (run > 1e-6 && (dx * gx + dy * gy) / run >= 0.5) continue;
      final step = padding - near + 0.02;
      if (step > deepest) {
        deepest = step;
        best = [from[0] + gx * step, from[1] + gy * step];
      }
    }
    return best;
  }

  /** Signed distance from a floor point to a box's footprint: negative inside. */
  public static function outside(x:Float, y:Float, box:HumanTargetBox):Float {
    final c = Math.cos(box.yaw);
    final s = Math.sin(box.yaw);
    final dx = x - box.center[0];
    final dy = y - box.center[1];
    final lx = Math.abs(c * dx + s * dy) - box.halfExtents[0];
    final ly = Math.abs(-s * dx + c * dy) - box.halfExtents[1];
    if (lx <= 0.0 && ly <= 0.0) return Math.max(lx, ly);
    return Math.sqrt(Math.max(lx, 0.0) * Math.max(lx, 0.0) + Math.max(ly, 0.0) * Math.max(ly, 0.0));
  }

  static function leg(from:Array<Float>,
      to:Array<Float>, obstacles:Array<HumanTargetBox>, padding:Float):Array<Array<Float>> {
    // Each footprint grown by the padding, or by less where an end stands closer than that; one an end stands inside is left out.
    final grown:Array<{box:HumanTargetBox, hx:Float, hy:Float}> = [];
    for (box in obstacles) {
      final near = Math.min(outside(from[0], from[1], box), outside(to[0], to[1], box));
      if (near <= 0.0) continue;
      final pad = Math.max(0.0, Math.min(padding, near - 0.005));
      grown.push({box: box, hx: box.halfExtents[0] + pad, hy: box.halfExtents[1] + pad});
    }
    if (grown.length == 0 || clear(from, to, grown)) return [from, to];
    final nodes:Array<Array<Float>> = [from, to];
    for (g in grown) {
      final c = Math.cos(g.box.yaw);
      final s = Math.sin(g.box.yaw);
      for (corner in [[1.0, 1.0], [1.0, -1.0], [-1.0, -1.0], [-1.0, 1.0]]) {
        final lx = corner[0] * (g.hx + CLEAR);
        final ly = corner[1] * (g.hy + CLEAR);
        final point = [g.box.center[0] + c * lx - s * ly, g.box.center[1] + s * lx + c * ly];
        var inside = false;
        for (other in grown) {
          if (within(point, other, 0.0)) {
            inside = true;
            break;
          }
        }
        if (!inside) nodes.push(point);
      }
    }
    // Dijkstra over the visibility graph; the graph is a few dozen nodes.
    final count = nodes.length;
    final best = [for (_ in 0...count) Math.POSITIVE_INFINITY];
    final came = [for (_ in 0...count) -1];
    final done = [for (_ in 0...count) false];
    best[0] = 0.0;
    for (_ in 0...count) {
      var at = -1;
      for (n in 0...count) {
        if (!done[n] && (at < 0 || best[n] < best[at])) at = n;
      }
      if (at < 0 || best[at] == Math.POSITIVE_INFINITY) break;
      done[at] = true;
      if (at == 1) break;
      for (n in 0...count) {
        if (done[n] || !clear(nodes[at], nodes[n], grown)) continue;
        final length = best[at] + Math.sqrt(Math.pow(nodes[n][0] - nodes[at][0],
          2) + Math.pow(nodes[n][1] - nodes[at][1], 2));
        if (length < best[n]) {
          best[n] = length;
          came[n] = at;
        }
      }
    }
    if (came[1] < 0) return [from, to];
    final path = [nodes[1]];
    var at = came[1];
    while (at > 0) {
      path.unshift(nodes[at]);
      at = came[at];
    }
    path.unshift(nodes[0]);
    return path;
  }

  static function within(point:Array<Float>, g:{box:HumanTargetBox, hx:Float, hy:Float}, margin:Float):Bool {
    final c = Math.cos(g.box.yaw), s = Math.sin(g.box.yaw);
    final dx = point[0] - g.box.center[0], dy = point[1] - g.box.center[1];
    return Math.abs(c * dx + s * dy) < g.hx - margin && Math.abs(-s * dx + c * dy) < g.hy - margin;
  }

  /** Whether the straight segment stays out of the interior of every grown footprint. */
  static function clear(a:Array<Float>,
      b:Array<Float>, grown:Array<{box:HumanTargetBox, hx:Float, hy:Float}>):Bool {
    for (g in grown) {
      final c = Math.cos(g.box.yaw), s = Math.sin(g.box.yaw);
      final ax = a[0] - g.box.center[0],
        ay = a[1] - g.box.center[1],
        bx = b[0] - g.box.center[0],
        by = b[1] - g.box.center[1];
      // Into the footprint's frame, then clip the segment to the (slightly shrunk) rectangle.
      final p = [c * ax + s * ay, -s * ax + c * ay], q = [c * bx + s * by, -s * bx + c * by];
      var low = 0.0, high = 1.0, hit = true;
      final limits = [g.hx - GRAZE, g.hy - GRAZE];
      for (axis in 0...2) {
        final delta = q[axis] - p[axis];
        if (Math.abs(delta) < 1e-12) {
          if (Math.abs(p[axis]) >= limits[axis]) {
            hit = false;
            break;
          }
          continue;
        }
        var t0 = (-limits[axis] - p[axis]) / delta, t1 = (limits[axis] - p[axis]) / delta;
        if (t0 > t1) {
          final swap = t0;
          t0 = t1;
          t1 = swap;
        }
        low = Math.max(low, t0);
        high = Math.min(high, t1);
        if (low >= high) {
          hit = false;
          break;
        }
      }
      if (hit) return false;
    }
    return true;
  }
}
