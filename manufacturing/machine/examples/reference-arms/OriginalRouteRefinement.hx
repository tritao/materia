import CellRegistration.CurveProof;
import std.json.JsonObject;

/** A route through reviewed poses, null when none was proven, and the record of its search. */
typedef RefinedRoute = {
  var path:Null<Array<Array<Float>>>;
  var continuous:Null<CurveProof>;
  var planner:JsonObject;
}

/** Connect reviewed transfer poses and front-entry IK poses with continuous checks. */
class OriginalRouteRefinement {
  /** Whether each reviewed edge, and each pose at an edge's end, is clear in every world. */
  final cache:Map<String, Bool> = [];
  final nodes:Map<String, Bool> = [];
  public private(set) var nodeChecks:Int = 0;
  public private(set) var edgeChecks:Int = 0;
  public private(set) var cacheHits:Int = 0;
  public var maxEdgeChecks:Int = 640;
  public function new() {}
  static function key(q:Array<Float>):String return [for (v in q) '$v'].join(",");
  static function distance(a:Array<Float>, b:Array<Float>):Float {
    var value = 0.0;
    for (i in 0...a.length) value += (a[i] - b[i]) * (a[i] - b[i]);
    return Math.sqrt(value);
  }
  function edge(door:String,
      worlds:Array<materia.robot.collision.CollisionClearance>, a:Array<Float>, b:Array<Float>):Bool {
    final ak = key(a);
    final bk = key(b);
    final k = door + "/" + (ak < bk ? ak + "/" + bk : bk + "/" + ak);
    final known = cache.get(k);
    if (known != null) {
      cacheHits++;
      return known;
    }
    if (edgeChecks >= maxEdgeChecks) return false;
    for (q in [a, b]) {
      final nk = door + "/" + key(q);
      final reviewed = nodes.get(nk);
      var clear = reviewed ?? true;
      if (reviewed == null) {
        for (world in worlds) {
          nodeChecks++;
          if (world.violation(q) != null) {
            clear = false;
            break;
          }
        }
        nodes.set(nk, clear);
      }
      if (!clear) {
        cache.set(k, false);
        return false;
      }
    }
    edgeChecks++;
    final clear = CellRegistration.curveReview(worlds, [a, b]).clear;
    cache.set(k, clear);
    return clear;
  }
  public function refine(door:String,
      worlds:Array<materia.robot.collision.CollisionClearance>,
      start:Array<Float>,
      end:Array<Float>,
      pool:Array<Array<Float>>):RefinedRoute {
    final before = edgeChecks;
    final hitsBefore = cacheHits;
    final seen:Map<String, Bool> = [];
    seen.set(key(start), true);
    seen.set(key(end), true);
    final nodes:Array<Array<Float>> = [];
    for (q in pool) {
      if (!seen.exists(key(q))) {
        seen.set(key(q), true);
        nodes.push(q);
      }
    }
    nodes.sort((a, b) -> {
      final delta = distance(start, a) + distance(a, end) - distance(start, b) - distance(b, end);
      return if (delta < 0) -1 else if (delta > 0) 1 else 0;
    });
    final fromStart:Array<Array<Float>> = [];
    final toEnd:Array<Array<Float>> = [];
    for (q in nodes) {
      final a = edge(door, worlds, start, q);
      final b = edge(door, worlds, q, end);
      if (a) fromStart.push(q);
      if (b) toEnd.push(q);
      if (a && b) {
        return result(worlds,
          [start, q, end],
          before,
          hitsBefore,
          "one_reviewed_waypoint");
      }
      if (edgeChecks >= maxEdgeChecks) break;
    }
    // Bridge two observed poses when neither alone connects the endpoints.
    final bridges:Array<{a:Array<Float>, b:Array<Float>, cost:Float}> = [];
    for (a in fromStart) {
      for (b in toEnd) {
        bridges.push({
          a: a,
          b: b,
          cost: distance(start, a) + distance(a, b) + distance(b, end)
        });
      }
    }
    bridges.sort((a, b) -> std.Comparison.compare(a.cost, b.cost));
    for (pair in bridges.slice(0, 64)) {
      if (edge(door, worlds, pair.a, pair.b)) {
        return result(worlds,
          [start, pair.a, pair.b, end],
          before,
          hitsBefore,
          "two_reviewed_waypoints");
      }
      if (edgeChecks >= maxEdgeChecks) break;
    }
    return {
      path: null,
      continuous: null,
      planner: StudyReport.row([
        "method" => "observed_pose_roadmap",
        "edgeChecks" => edgeChecks - before,
        "cacheHits" => cacheHits - hitsBefore,
        "fromStart" => fromStart.length,
        "toEnd" => toEnd.length,
        "failure" => edgeChecks
          >= maxEdgeChecks ? "Roadmap edge budget exhausted" : "No bridge found within observed-pose roadmap"
      ])
    };
  }
  function result(worlds:Array<materia.robot.collision.CollisionClearance>,
      path:Array<Array<Float>>,
      before:Int,
      hitsBefore:Int,
      method:String):RefinedRoute {
    // Recheck the complete concatenated quintic in all four physical states.
    final proof = CellRegistration.curveReview(worlds, path);
    return {
      path: proof.clear ? path : null,
      continuous: proof,
      planner: StudyReport.row([
        "method" => method,
        "edgeChecks" => edgeChecks - before,
        "cacheHits" => cacheHits - hitsBefore,
        "failure" => proof.clear ? null : "Concatenated route failed continuous recheck"
      ])
    };
  }
}
