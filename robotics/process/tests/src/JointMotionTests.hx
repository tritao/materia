import materia.process.screwdriving.simulation.JointScrewdrivingMotion;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class JointMotionTests {
  static function target(x:Float, y:Float):Transform3 return Transform3.from(Vec3(x, y, 0), Quat.identity());

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run():Void {
    var q = [0.0, 0.0];
    var certificates = 0;
    var writes = 0;
    final motion = JointScrewdrivingMotion(() -> q, (sample, _) -> {
      writes++;
      q = sample.copy();
      sample[0] = 1000;
    }, pose -> [pose.x, pose.y], (first, last, contact) -> {
      if (contact || last[0] > 3) throw "Unqualified joint edge";
      certificates++;
      first[0] = 1000;
      last[0] = 1000;
    }, [1, 1]);
    motion.move(target(1, 2), false);
    motion.update(1);
    check(q[0] == 0.5 && q[1] == 1 && certificates == 1 && writes == 1,
      "Playback must preserve the exact certified joint interpolation and each joint's speed bound");
    motion.update(1);
    check(motion.completed() && q[0] == 1 && q[1] == 2 && certificates == 1,
      "Playback must reach its certified endpoint without per-tick IK or recertification");
    var refused = false;
    try motion.move(target(4, 0), false) catch (_:Exception) refused = true;
    check(refused && q[0] == 1 && q[1] == 2, "A refused edge cannot move its joint owner");
    refused = false;
    try motion.move(target(Math.NaN, 0), false) catch (_:Exception) refused = true;
    check(refused && q[0] == 1, "Nonfinite IK endpoints must be refused before certification");
    motion.move(target(0, 0), false);
    motion.update(0.2);
    motion.stop();
    final stopped = q.copy();
    motion.update(1);
    check(motion.stopped() && q[0] == stopped[0] && q[1] == stopped[1],
      "Planning stop must preserve its accepted joint sample");
    motion.move(target(0, 0), false);
    q[0] += 0.01;
    final committed = writes;
    motion.update(0.1);
    check(motion.failure() != null && !motion.stopped() && writes == committed,
      "An external state change must invalidate the certified curve before another sample is written");
    final ignored = JointScrewdrivingMotion(() -> [0.0], (_, _) -> {}, _ -> [1.0], (_, _, _) -> {}, [1]);
    ignored.move(target(1, 0), false);
    ignored.update(1);
    check(ignored.failure() != null && !ignored.completed(),
      "An uncommitted joint sample cannot be reported as successful playback");
    var smoothQ = [0.0];
    var velocity = 0.0;
    var peakSpeed = 0.0;
    var peakAcceleration = 0.0;
    var seconds = 0.0;
    final smooth = JointScrewdrivingMotion(() -> smoothQ, (next, dt) -> {
      final speed = (next[0] - smoothQ[0]) / dt;
      peakSpeed = Math.max(peakSpeed, Math.abs(speed));
      peakAcceleration = Math.max(peakAcceleration, Math.abs(speed - velocity) / dt);
      velocity = speed;
      smoothQ = next;
      seconds += dt;
    }, _ -> [1.0], (_, _, _) -> {}, [1], {contactScale: 0.1, accelerations: [0.5]});
    smooth.move(target(1, 0), false);
    for (_ in 0...10000) {
      if (smooth.completed()) break;
      smooth.update(0.01);
    }
    check(smooth.completed() && smoothQ[0] == 1 && seconds > 3 && peakSpeed <= 1 && peakAcceleration <= 0.500001,
      "Smooth joint playback must preserve the same edge while bounding speed and acceleration from rest to rest");
    var offlineQ = [0.0];
    var offlineSeconds = 0.0;
    var offlineWrites = 0;
    final offline = JointScrewdrivingMotion(() -> offlineQ, (next, dt) -> {
      offlineQ = next;
      offlineSeconds += dt;
      offlineWrites++;
    }, pose -> [pose.x], (_, _, _) -> {}, [1], {contactScale: 0.1, accelerations: [0.5]});
    offline.move(target(1, 0), false);
    offline.update(0.1);
    offline.finishEdge();
    check(offline.completed() && offlineQ[0] == 1 && offlineWrites == 2
      && Math.abs(offlineSeconds - Math.sqrt(20 / Math.sqrt(3))) < 1e-12,
      "Offline edge completion must preserve the bounded profile duration after a partial sample");
    final before = offlineSeconds;
    offline.move(target(1, 0), false);
    offline.finishEdge();
    check(offline.completed() && offlineSeconds == before && offlineWrites == 2,
      "A zero-length certified edge must invent no time or motion");
    offline.move(target(0, 0), false);
    offlineQ[0] = 0.8;
    offline.finishEdge();
    check(offline.failure() != null && offlineWrites == 2 && offlineSeconds == before,
      "Offline completion must refuse an intervening state change before writing or advancing time");
    var blockedZero = false;
    final zero = JointScrewdrivingMotion(() -> [0.0], (_, _) -> {
      throw "Zero edge must not write";
    }, _ -> [0.0], (_, _, _) -> {
      if (blockedZero) throw "New obstruction";
    }, [1]);
    zero.move(target(0, 0), false);
    blockedZero = true;
    zero.finishEdge();
    check(zero.failure() != null, "A zero-length offline edge must still recheck its clearance before completion");
    var routedQ = [0.0, 0.0];
    var edges = 0;
    var routeWrites = 0;
    var path = [[0.0, 0.0], [0.0, 1.0], [1.0, 1.0], [1.0, 0.0]];
    final routed = JointScrewdrivingMotion(() -> routedQ, (next, _) -> {
      routedQ = next;
      routeWrites++;
    }, _ -> [1.0, 0.0], (a, b, contact) -> {
      if (contact || (a[1] == 0 && b[1] == 0 && a[0] != b[0])) throw "Blocked direct path";
      edges++;
      a[0] = 999;
      b[0] = 999;
    }, [1, 1], {contactScale: 0.1, route: (_, _, _) -> path});
    routed.move(target(1, 0), false);
    check(edges == 3 && routeWrites == 0, "An entire route must qualify before any prefix plays");
    path[1][0] = 999;
    routed.update(1);
    check(!routed.completed() && routedQ[0] == 0 && routedQ[1] == 1,
      "First checked detour edge must survive caller mutation");
    routed.update(1);
    check(!routed.completed() && routedQ[0] == 1 && routedQ[1] == 1,
      "Second detour edge must preserve the selected joint path");
    routed.update(1);
    check(routed.completed() && routedQ[0] == 1 && routedQ[1] == 0 && edges == 3,
      "Only the last route edge completes the requested move");
    for (fault in ["endpoint", "late-edge", "state-change"]) {
      var state = [0.0, 0.0];
      var count = 0;
      final refusedRoute = JointScrewdrivingMotion(() -> state, (next, _) -> {
        state = next;
        count++;
      }, _ -> [1.0, 0.0], (a, b, _) -> {
        if (fault == "late-edge" && b[0] == 1) throw "Blocked final edge";
        if (fault == "state-change") state[1] = 0.01;
      }, [1, 1], {
        contactScale: 0.1,
        route: (_, _, _) -> [[0.0, 0.0], [0.0, 1.0], fault == "endpoint" ? [2.0, 0.0] : [1.0, 0.0]]
      });
      var failed = false;
      try refusedRoute.move(target(1, 0), false) catch (_:Exception) failed = true;
      check(failed && count == 0,
        "Changed endpoints, blocked later edges and changed state must refuse before playback");
    }
    path = [[1.0, 0.0], [1.0, 1.0], [1.0, 0.0]];
    routed.move(target(1, 0), false);
    routed.update(0.2);
    routed.stop();
    final last = routedQ.copy();
    routed.update(10);
    check(routed.stopped() && routedQ[0] == last[0] && routedQ[1] == last[1],
      "Stopping must discard every pending route edge");
    println("Joint screwdriving motion: certified edge playback, smooth quintic timing, offline finish and routed detours passed.");
  }
}
