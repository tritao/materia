import materia.process.WeldStationCandidates;
import materia.process.WeldStationPlanner;
import materia.process.WeldStationPlanner.WeldStationCandidate;
import materia.spatial.Pose2;
import materia.spatial.Vec3;

class WeldStationTests {
  static var checks:Int = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, expected:String):Void {
    var reason = "";
    try action() catch (error:Exception) reason = '$error';
    check(reason.contains(expected), 'Expected $expected, got $reason');
  }
  static function distance(from:Pose2,
      to:Pose2):Null<Float> return Math.sqrt(Math.pow(from.x - to.x, 2) + Math.pow(from.y - to.y,
    2));
  public static function main():Void {
    candidateGeometry();
    final seams = ["a", "b", "c", "d", "e", "f"];
    final candidates = [
      WeldStationCandidate("greedy", Pose2(10, 0)),
      WeldStationCandidate("left", Pose2(2, 0)),
      WeldStationCandidate("right", Pose2(1, 0))
    ];
    function access(station:WeldStationCandidate, seam:String):Null<String> {
      final names = if (station.id == "greedy") ["a", "b", "c", "d"] else if (station.id == "left") ["a", "b",
        "e"] else [
          "c",
          "d",
          "f"
        ];
      return names.contains(seam) ? null : "torch is out of reach";
    }
    final plan = WeldStationPlanner.plan(seams, candidates, Pose2(), access, distance);
    check(plan.stations.length == 2, "Exact cover beats greedy's three stations");
    check(plan.stations[0].id == "right" && plan.stations[1].id == "left", "Route uses the cheaper direction");
    check(plan.travelCost == 2, "Route includes travel from the initial pose");
    final assigned:Array<String> = [];
    for (group in plan.seams) {
      for (name in group) assigned.push(name);
    }
    check(assigned.length == seams.length, "Every seam assigned once");
    for (name in seams) check(assigned.contains(name), 'Required seam $name survives planning');
    final overlapping = WeldStationPlanner.plan(["a", "b", "c"], candidates, Pose2(), access, distance);
    check(overlapping.stations.length == 1 && overlapping.stations[0].id == "greedy",
      "Station count takes priority over travel cost");
    function blocked(from:Pose2, to:Pose2):Null<Float> return to.x == 10 ? null : distance(from, to);
    final navigable = WeldStationPlanner.plan(["a", "b", "c"], candidates, Pose2(), access, blocked);
    check(navigable.stations.length == 2,
      "An inaccessible one-station cover does not hide a navigable two-station cover");
    function directed(from:Pose2, to:Pose2):Null<Float> return from.x == 1 && to.x == 2 ? null : distance(from, to);
    final oneWay = WeldStationPlanner.plan(seams, candidates, Pose2(), access, directed);
    check(oneWay.stations[0].id == "left" && oneWay.travelCost == 3,
      "A blocked directed transition forces the feasible reverse order");
    function shared(station:WeldStationCandidate, seam:String):Null<String> {
      if (station.id == "greedy") return "arm clearance violation";
      return if ((if (station.id == "left") ["a", "b", "c"] else ["b", "c", "d"]).contains(seam)) null
        else "out of reach";
    }
    final overlap = WeldStationPlanner.plan(["a", "b", "c", "d"], candidates, Pose2(), shared, distance);
    final deposited:Array<String> = [];
    for (group in overlap.seams) {
      for (name in group) deposited.push(name);
    }
    check(deposited.length == 4 && overlap.stations.length == 2, "Overlapping coverage does not duplicate welds");
    final calls = Map<String, Int>();
    function counted(from:Pose2, to:Pose2):Null<Float> {
      final key = '${from.x}>${to.x}';
      final previous = calls.get(key);
      calls.set(key, previous == null ? 1 : previous + 1);
      return distance(from, to);
    }
    WeldStationPlanner.plan(seams, candidates, Pose2(), access, counted);
    for (count in calls) check(count == 1, "Each needed navigation edge is computed only once");
    check(!calls.exists("0>10"), "Navigation does not plan routes to candidates outside a minimum cover");
    final fullCalls = Map<String, Int>();
    function prove(station:WeldStationCandidate, seam:String):Null<String> {
      final key = station.id + ":" + seam;
      final before = fullCalls.get(key);
      fullCalls.set(key, before == null ? 1 : before + 1);
      return station.id == "greedy" ? "swept entry collision" : access(station, seam);
    }
    final proven = WeldStationPlanner.verified(["a", "b", "c"], candidates, Pose2(), access, prove, distance);
    check(proven.stations.length == 2, "Provisional one-station coverage is rejected after its swept entry fails");
    for (count in fullCalls) check(count == 1, "Full coverage checks are cached across selection retries");
    for (index in 0...proven.stations.length) {
      for (name in proven.seams[index]) {
        check(fullCalls.exists(proven.stations[index].id + ":" + name),
          "Every assigned seam has a full-motion proof");
      }
    }
    var sequenceChecks = 0;
    final scheduled = WeldStationPlanner.verified(["a", "b"], [
      WeldStationCandidate("bad-sequence", Pose2(1, 0)),
      WeldStationCandidate("good-sequence", Pose2(2, 0))
    ], Pose2(), (_,
      _) -> null, (_,
      _) -> null, distance, (candidatePlan) -> {
        sequenceChecks++;
        return candidatePlan.stations[0].id == "bad-sequence"
          ? materia.process.WeldStationPlanner.WeldStationPlanFailure("bad-sequence",
          ["a"],
          "ordered group cannot be executed") : null;
      });
    check(sequenceChecks == 2 && scheduled.stations.length == 1 && scheduled.stations[0].id == "good-sequence",
      "A whole-group motion failure removes its assigned edge and retries another complete cover");
    rejects(() -> {
      WeldStationPlanner.verified(["a"],
        candidates,
        Pose2(),
        (_, _) -> null,
        (_, _) -> "all entries collide",
        distance);
    }, "all entries collide");
    rejects(() -> {
      WeldStationPlanner.plan(["missing"], candidates, Pose2(), access, distance);
    }, "missing");
    rejects(() -> {
      WeldStationPlanner.plan(seams, candidates, Pose2(), access, (_, _) -> null);
    }, "no navigation route");
    rejects(() -> {
      WeldStationPlanner.plan(["a", "a"], candidates, Pose2(), access, distance);
    }, "unique");
    rejects(() -> {
      WeldStationPlanner.plan(seams, [candidates[0], candidates[0]], Pose2(), access, distance);
    }, "unique");
    rejects(() -> {
      WeldStationPlanner.plan(seams, candidates, Pose2(), access, (_, _) -> -1.0);
    }, "nonnegative");
    check(WeldStationPlanner.plan([], [], Pose2(), access, distance).stations.length == 0,
      "Empty work needs no stations");
    check(seams.length == 6 && candidates.length == 3, "Planning leaves its inputs unchanged");
    println('ProcessKit welding station tests passed ($checks checks)');
  }

  static function candidateGeometry():Void {
    final endpoints = [Vec3(-0.2, -0.1, 0.9), Vec3(0.2, 0.1, 1.1)];
    final mount = Vec3(0.925, 0.04, 0.328);
    final work = Pose2(2.0, -0.15, Math.PI / 2);
    final grid = WeldStationCandidates.around(endpoints, work, mount, 0.45, 0.65, 3, 12);
    check(grid.length == 36, "Documented heading/standoff grid produces every candidate");
    for (index in 0...grid.length) {
      final candidate = grid[index];
      final arm = candidate.pose.compose(Pose2(mount.x, mount.y));
      final dx = work.x - arm.x;
      final dy = work.y - arm.y;
      final standoff = 0.45 + 0.1 * (index % 3);
      check(Math.abs(Math.sqrt(dx * dx + dy * dy) - standoff) < 1e-9,
        "Standoff measures the mounted arm's position, not the long chassis centre");
      check(Math.abs(Pose2.wrapAngle(Math.atan2(dy, dx) - arm.yaw)) < 1e-9, "Mounted arm faces the work bounds");
    }
    final shift = Pose2(-1.2, 0.8, -0.3);
    final moved = WeldStationCandidates.around(endpoints, shift.compose(work), mount, 0.45, 0.65, 3, 12);
    for (index in 0...grid.length) {
      final expected = shift.compose(grid[index].pose);
      check(Math.abs(expected.x - moved[index].pose.x) < 1e-9 && Math.abs(expected.y - moved[index].pose.y) < 1e-9
        && Math.abs(Pose2.wrapAngle(expected.yaw - moved[index].pose.yaw)) < 1e-9,
        "A displaced CAD work frame displaces its stations without authored world coordinates");
    }
    final independent = WeldStationCandidates.aroundWithHeadings(endpoints, work, mount, 0.45, 0.65, {
      radialSteps: 3,
      positionSectors: 12,
      headingSamples: 4
    });
    check(independent.length == 144, "Independent position and base-heading grids enumerate every proposal");
    final ids = Map<String, Bool>();
    for (index in 0...independent.length) {
      final candidate = independent[index];
      final arm = candidate.pose.compose(Pose2(mount.x, mount.y)).relativeTo(work);
      final site = (index / 4).toInt();
      final radial = site % 3;
      final heading = index % 4;
      final standoff = 0.45 + 0.1 * radial;
      check(Math.abs(Math.sqrt(arm.x * arm.x + arm.y * arm.y) - standoff) < 1e-9,
        "Independent headings preserve the CAD-derived arm-mount position");
      check(Math.abs(Pose2.wrapAngle(arm.yaw - 2 * Math.PI * heading / 4)) < 1e-9,
        "Base heading samples vary independently of the polar position");
      check(!ids.exists(candidate.id), "Independent station proposals have unique ids");
      ids.set(candidate.id, true);
    }
    final independentMoved = WeldStationCandidates.aroundWithHeadings(endpoints,
      shift.compose(work),
      mount,
      0.45,
      0.65,
      {
        radialSteps: 3,
        positionSectors: 12,
        headingSamples: 4
      });
    for (index in 0...independent.length) {
      final expected = shift.compose(independent[index].pose);
      check(Math.abs(expected.x - independentMoved[index].pose.x) < 1e-9
        && Math.abs(expected.y - independentMoved[index].pose.y) < 1e-9
        && Math.abs(Pose2.wrapAngle(expected.yaw - independentMoved[index].pose.yaw)) < 1e-9,
        "Independent heading proposals transform with the live CAD work frame");
    }
    rejects(() -> {
      WeldStationCandidates.around([], work, mount, 0.4, 0.6);
    }, "seam endpoints");
    rejects(() -> {
      WeldStationCandidates.around(endpoints, work, mount, 0.6, 0.4);
    }, "standoffs");
    rejects(() -> {
      WeldStationCandidates.aroundWithHeadings(endpoints, work, mount, 0.4, 0.6, {
        radialSteps: 3,
        positionSectors: 12,
        headingSamples: 0
      });
    }, "at least one heading");
  }
}
