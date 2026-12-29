package materia.motion.planner;

/**
 * Bidirectional RRT-Connect in joint space, then shortcutting (COLLISION.md
 * CL-D7, CL7), over a `PlannerSpace`. Deterministic from its seed: the same
 * seed, space and endpoints give the same path.
 *
 * Each iteration samples a configuration, extends one tree toward it by at
 * most `step` (Euclidean, joint units), and tries to connect the other tree
 * to the new node: its nearest node's straight steps toward it are checked in
 * bounded batches, stopping at the first blocked edge and adding only the
 * clear prefix; reaching the node joins the
 * trees. Trees store nodes flat and find neighbours by k-d tree once they
 * grow (`PlannerTree`). Shortcutting then tries `shortcutRounds` random
 * direct edges between waypoints, in batches. A final visibility pass keeps
 * the farthest certified successor of each retained waypoint, so random
 * shortcutting leaves fewer avoidable stops in a rest-to-rest motion, within
 * a separate bounded collision-check budget.
 */
class RrtConnect implements MotionPlanner {
  public final space:PlannerSpace;
  public var seed:Int;
  /** Connect checked guide points first, then bias one sample in four; all collision checks remain active. */
  public var hints:Array<Array<Float>> = [];
  public var maxIterations:Int = 5000;
  public var step:Float = 0.3;
  public var shortcutRounds:Int = 64;
  /** Maximum edge checks in the final visibility pass; zero disables it. */
  public var visibilityCheckLimit:Int = 1024;
  public var kdThreshold:Int = 64;
  /** A plan uses one immutable scene/policy; exact repeated queries need not reach the checker twice. */
  public var cacheQueries:Bool = true;
  var checking:PlannerSpace;
  var checkSeconds = 0.0;
  var edgeChecks = 0;
  var profile = false;
  var profileBegan = 0.0;
  var lastReport = 0.0;
  var phase = "";
  var iterations = 0;
  var nodes = 0;

  public function new(space:PlannerSpace, seed:Int = 1) {
    if (space == null) throw "RRT-Connect needs a planner space";
    this.space = space;
    this.checking = space;
    this.seed = seed;
  }

  public function plan(start:Array<Float>, goal:Array<Float>):MotionPlan {
    // Never retain answers across plans: roots, geometry, attachments or
    // policy may have changed since the previous motion.
    checking = cacheQueries ? CachedPlannerSpace(space) : space;
    final began = std.time.Clock.unixTime();
    checkSeconds = 0.0;
    edgeChecks = 0;
    profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1";
    profileBegan = began;
    lastReport = began;
    iterations = 0;
    nodes = 0;
    progress("endpoints", true);
    final n = space.dimension();
    if (start == null || goal == null
      || start.length != n || goal.length != n) {
      throw 'RRT-Connect needs a start and a goal of $n joints';
    }
    final lower = space.lower();
    final upper = space.upper();
    // Runtime setpoints can land one ULP outside an exact stop after coupled
    // coordinates are reconstructed. Snap residue before collision checks;
    // keep the caller's arrays intact and reject physical overtravel.
    start = start.copy();
    goal = goal.copy();
    for (q in [start, goal]) {
      for (k in 0...n) {
        if (!(q[k] >= lower[k] && q[k] <= upper[k])) {
          final tolerance = 1e-12 * Math.max(1.0,
            Math.max(Math.isFinite(lower[k]) ? Math.abs(lower[k]) : 0.0,
            Math.isFinite(upper[k]) ? Math.abs(upper[k]) : 0.0));
          if (Math.isFinite(q[k]) && q[k] < lower[k] && lower[k] - q[k] <= tolerance) q[k] = lower[k];
          else if (Math.isFinite(q[k]) && q[k] > upper[k] && q[k] - upper[k] <= tolerance) q[k] = upper[k];
          else return failed('${q == start ? "start" : "goal"} outside the joint bounds: joint $k (${q[k]}), ${lower[k]}..${upper[k]}',
            0,
            0,
            began);
        }
      }
    }
    final startProblem = timed(() -> checking.invalid(start));
    if (startProblem != null) return failed('start in collision: $startProblem', 0, 0, began);
    final goalProblem = timed(() -> checking.invalid(goal));
    if (goalProblem != null) return failed('goal in collision: $goalProblem', 0, 0, began);
    nodes = 2;
    progress("direct", true);
    if (clear([start, goal])[0]) return done([start.copy(), goal.copy()], 0, 2, began);
    final guided:Array<Array<Float>> = [];
    for (hint in hints) {
      var valid = hint != null && hint.length == n;
      if (valid) {
        for (k in 0...n) {
          if (!Math.isFinite(hint[k]) || hint[k] < lower[k] || hint[k] > upper[k]) valid = false;
        }
      }
      if (valid && timed(() -> checking.invalid(hint)) == null) guided.push(hint.copy());
    }
    final rng = PlannerRandom(seed);
    if (guided.length > 0) {
      // At most 32 vertices bound this optional visibility pass to 496 edges.
      // Guides are proposals, not mandatory stops or cached collision answers.
      final vertices = [start, goal].concat(guided.slice(0, 30));
      final edges:Array<Float> = [];
      final first:Array<Int> = [];
      final second:Array<Int> = [];
      for (i in 0...vertices.length) {
        for (j in i + 1...vertices.length) {
          for (value in vertices[i]) edges.push(value);
          for (value in vertices[j]) edges.push(value);
          first.push(i);
          second.push(j);
        }
      }
      edgeChecks += first.length;
      final checkBegan = std.time.Clock.unixTime();
      final checked = checking.edgesClear(edges, first.length);
      checkSeconds += std.time.Clock.unixTime() - checkBegan;
      final neighbours = [for (_ in vertices) Array<Int>()];
      for (i in 0...checked.length) {
        if (checked[i]) {
          neighbours[first[i]].push(second[i]);
          neighbours[second[i]].push(first[i]);
        }
      }
      final parent = [for (_ in vertices) -1];
      final cost = [for (_ in vertices) Math.POSITIVE_INFINITY];
      final visited = [for (_ in vertices) false];
      parent[0] = 0;
      cost[0] = 0.0;
      for (_ in 0...vertices.length) {
        var at = -1;
        var nearest = Math.POSITIVE_INFINITY;
        for (i in 0...vertices.length) {
          if (!visited[i] && cost[i] < nearest) {
            at = i;
            nearest = cost[i];
          }
        }
        if (at < 0 || at == 1) break;
        visited[at] = true;
        for (neighbour in neighbours[at]) {
          if (!visited[neighbour]) {
            final proposed = cost[at] + PlannerTree.distance(vertices[at], vertices[neighbour]);
            if (proposed < cost[neighbour]) {
              parent[neighbour] = at;
              cost[neighbour] = proposed;
            }
          }
        }
      }
      if (parent[1] >= 0) {
        final proposal = [goal.copy()];
        var at = 1;
        while (at != 0) {
          at = parent[at];
          proposal.push(vertices[at].copy());
        }
        proposal.reverse();
        return done(shortcut(proposal, rng), 0, vertices.length, began);
      }
    }
    var a = PlannerTree(n, kdThreshold);
    var b = PlannerTree(n, kdThreshold);
    a.add(start, -1);
    b.add(goal, -1);
    var aIsStart = true;
    progress("search", true);
    for (iteration in 0...maxIterations) {
      iterations = iteration + 1;
      progress("search");
      final sample = guided.length > 0 && iteration % 4 == 0
        ? guided[(iteration / 4).toInt() % guided.length]
        : [for (k in 0...n) lower[k] + (upper[k] - lower[k]) * rng.next()];
      final near = a.nearest(sample);
      final from = a.node(near);
      final to = steer(from, sample);
      if (clear([from, to])[0]) {
        final added = a.add(to, near);
        nodes++;
        final reached = connect(b, to);
        if (reached >= 0) {
          final path = a.pathTo(added);
          final other = b.pathTo(reached);
          other.reverse();
          final joined = path.concat(other);
          if (!aIsStart) joined.reverse();
          return done(shortcut(joined, rng), iteration + 1, a.count + b.count, began);
        }
      }
      final swap = a;
      a = b;
      b = swap;
      aIsStart = !aIsStart;
    }
    final middle = [for (k in 0...n) 0.5 * (start[k] + goal[k])];
    final obstruction = timed(() -> checking.invalid(middle));
    final detail = obstruction == null ? "direct edge could not be certified" : 'direct midpoint: $obstruction';
    return failed('no path found in $maxIterations iterations ($detail)', maxIterations, a.count + b.count, began);
  }

  /** Grows `tree` from its node nearest `target` toward it in straight steps; returns the node reaching it, or -1. */
  function connect(tree:PlannerTree, target:Array<Float>):Int {
    final near = tree.nearest(target);
    final from = tree.node(near);
    final total = PlannerTree.distance(from, target);
    final steps = Math.max(1, Math.ceil(total / step)).toInt();
    var parent = near;
    var advanced = 0;
    while (advanced < steps) {
      final end = Math.min(steps, advanced + 8).toInt();
      final points = [tree.node(parent)];
      // Keep the original interpolation so batching changes neither nodes nor rounding.
      for (i in advanced + 1...end + 1) {
        final t = i / steps;
        points.push([for (k in 0...from.length) from[k] + (target[k] - from[k]) * t]);
      }
      final flags = clear(points);
      for (i in 0...end - advanced) {
        if (!flags[i]) return -1;
        parent = tree.add(points[i + 1], parent);
        nodes++;
      }
      advanced = end;
    }
    return parent;
  }

  /** Whether each consecutive edge of `points` is clear, in one batch. */
  function clear(points:Array<Array<Float>>):Array<Bool> {
    final edges:Array<Float> = [];
    for (i in 1...points.length) {
      for (value in points[i - 1]) edges.push(value);
      for (value in points[i]) edges.push(value);
    }
    edgeChecks += points.length - 1;
    final began = std.time.Clock.unixTime();
    progress(phase);
    final flags = checking.edgesClear(edges, points.length - 1);
    checkSeconds += std.time.Clock.unixTime() - began;
    return flags;
  }

  function timed(check:() -> Null<String>):Null<String> {
    final began = std.time.Clock.unixTime();
    progress(phase);
    final result = check();
    checkSeconds += std.time.Clock.unixTime() - began;
    return result;
  }

  function steer(from:Array<Float>, to:Array<Float>):Array<Float> {
    final d = PlannerTree.distance(from, to);
    if (d <= step) return to.copy();
    final t = step / d;
    return [for (k in 0...from.length) from[k] + (to[k] - from[k]) * t];
  }

  /** Random direct edges between waypoints, eight per batch, replacing what they skip when clear. */
  function shortcut(path:Array<Array<Float>>, rng:PlannerRandom):Array<Array<Float>> {
    progress("shortcut", true);
    var rounds = 0;
    while (rounds < shortcutRounds && path.length > 2) {
      final tries:Array<Array<Int>> = [];
      for (_ in 0...8) {
        final i = (rng.next() * (path.length - 2)).toInt();
        var j = i + 2 + (rng.next() * (path.length - i - 2)).toInt();
        if (j >= path.length) j = path.length - 1;
        tries.push([i, j]);
      }
      rounds += tries.length;
      final edges:Array<Float> = [];
      for (t in tries) {
        for (value in path[t[0]]) edges.push(value);
        for (value in path[t[1]]) edges.push(value);
      }
      edgeChecks += tries.length;
      final began = std.time.Clock.unixTime();
      progress(phase);
      final flags = checking.edgesClear(edges, tries.length);
      checkSeconds += std.time.Clock.unixTime() - began;
      // Apply the first clear one (later ones may index a changed path).
      for (k in 0...tries.length) {
        if (flags[k]) {
          final i = tries[k][0];
          final j = tries[k][1];
          path = path.slice(0, i + 1).concat(path.slice(j));
          break;
        }
      }
    }
    if (shortcutRounds <= 0 || visibilityCheckLimit <= 0 || path.length <= 2) return path;
    progress("visibility", true);
    final reduced = [path[0]];
    var from = 0;
    var remaining = visibilityCheckLimit;
    while (from < path.length - 1) {
      var next = from + 1;
      var candidate = path.length - 1;
      while (candidate > next && remaining > 0) {
        // Bound each native batch while checking farthest successors first.
        final indices:Array<Int> = [];
        final edges:Array<Float> = [];
        while (candidate > next && indices.length < 64 && indices.length < remaining) {
          indices.push(candidate);
          for (value in path[from]) edges.push(value);
          for (value in path[candidate]) edges.push(value);
          candidate--;
        }
        edgeChecks += indices.length;
        remaining -= indices.length;
        final began = std.time.Clock.unixTime();
        progress(phase);
        final flags = checking.edgesClear(edges, indices.length);
        checkSeconds += std.time.Clock.unixTime() - began;
        var found = false;
        for (index in 0...indices.length) {
          if (flags[index]) {
            next = indices[index];
            found = true;
            break;
          }
        }
        if (found) break;
      }
      reduced.push(path[next]);
      from = next;
    }
    return reduced;
  }

  /** Worker-side telemetry; it never changes the sampler, checker or selected path. */
  function progress(nextPhase:String, force:Bool = false):Void {
    phase = nextPhase;
    if (!profile) return;
    final now = std.time.Clock.unixTime();
    if (!force && now - lastReport < 5.0) return;
    lastReport = now;
    println("RRT_PROGRESS " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("phase", std.json.JsonValue.Text(phase)),
      std.json.JsonField("iterations", std.json.JsonValue.Integer(std.Int64.ofInt(iterations))),
      std.json.JsonField("maxIterations", std.json.JsonValue.Integer(std.Int64.ofInt(maxIterations))),
      std.json.JsonField("nodes", std.json.JsonValue.Integer(std.Int64.ofInt(nodes))),
      std.json.JsonField("edges", std.json.JsonValue.Integer(std.Int64.ofInt(edgeChecks))),
      std.json.JsonField("collisionSeconds", std.json.JsonValue.Number(checkSeconds)),
      std.json.JsonField("seconds", std.json.JsonValue.Number(now - profileBegan))
    ]))));
  }

  function done(path:Array<Array<Float>>, iterations:Int, nodes:Int, began:Float):MotionPlan {
    this.iterations = iterations;
    this.nodes = nodes;
    progress("complete", true);
    return MotionPlan(path, "", iterations, nodes, edgeChecks, checkSeconds, std.time.Clock.unixTime() - began);
  }

  function failed(why:String, iterations:Int, nodes:Int, began:Float):MotionPlan {
    this.iterations = iterations;
    this.nodes = nodes;
    progress("failed", true);
    return MotionPlan(null, why, iterations, nodes, edgeChecks, checkSeconds, std.time.Clock.unixTime() - began);
  }
}

/** A seeded generator (xorshift32), so plans repeat exactly. */
class PlannerRandom {
  var state:Int;

  public function new(seed:Int) {
    state = seed == 0 ? 0x9e3779b9 : seed;
  }

  /** Uniform in [0, 1). */
  public function next():Float {
    var x = state;
    x ^= x << 13;
    x ^= x >>> 17;
    x ^= x << 5;
    state = x;
    return (x >>> 1) / 2147483648.0;
  }
}
