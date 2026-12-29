import materia.motion.robot.HomingAxis;
import materia.motion.robot.HomingDriver.HomingObservation;
import materia.motion.robot.HomingDriver.HomingSwitchObservation;
import materia.motion.robot.HomingGroupDriver;
import materia.motion.robot.HomingGroupDriver.HomingGroupTarget;
import materia.motion.robot.PairedHomingCycle;
import materia.robot.model.JointSwitch;
import std.Int64;

class PairedHomingTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function slow(f:PairedHomingFixture, c:PairedHomingCycle):Void {
    c.start();
    check(Math.abs((f.plan[0].position - 0.02) - (f.plan[1].position - 0.04)) < 1e-12,
      "Unequal initial positions receive equal seek displacement");
    f.next([-0.001, 0.019], [true, false], [1, 0], false);
    c.update(0.01);
    check(c.status() == "StopAfterSeek" && f.stops == 1, "First coarse contact stops the whole pair");
    f.next(f.positions, f.active, f.edges, true);
    c.update(0.01);
    for (_ in 0...5) {
      if (c.status() != "Backoff") break;
      f.finish();
      c.update(0.01);
    }
    check(c.status() == "Approach", "Both contacts release with measured clearance before slow approach");
  }

  static function finish(f:PairedHomingFixture, c:PairedHomingCycle):Void {
    f.next(f.positions, f.active, f.edges, true);
    c.update(0.01);
    check(c.status() == "Calibrate" && f.latches.length == 2, "Both captures latch only after the global stop");
    check(f.latches[0] == "h0:-0.001" && f.latches[1] == "h1:-0.001",
      "Independent raw captures establish each coordinate, without a shared leader");
    f.next(f.positions, f.active, f.edges, true);
    c.update(0.01);
    check(c.status() == "Return" && f.plan.length == 2, "Calibrated pair returns in one finite plan");
    f.finish();
    c.update(0.01);
    for (_ in 0...4) {
      if (c.isActive()) {
        f.finish();
        c.update(0.01);
      }
    }
    check(c.isComplete(), "Both held home coordinates complete the pair");
  }

  public static function run():Void {
    var f = PairedHomingFixture();
    var c = f.cycle();
    slow(f, c);
    f.next([-0.001, 0.019], [true, false], [2, 0], false);
    c.update(0.01);
    check(c.status() == "StopAfterCapture" && f.latches.length == 0,
      "First precision edge stops both before calibration");
    f.next(f.positions, f.active, f.edges, true);
    c.update(0.01);
    check(c.status() == "Approach" && f.plan.length == 1 && f.plan[0].joint == 1,
      "Only the uncaptured tower moves after the stop drains");
    final stops = f.stops;
    f.next([-0.001, 0.01], [true, false], [2, 0], false);
    c.update(0.01);
    check(c.status() == "Approach" && f.stops == stops, "An existing capture does not interrupt the remaining tower");
    f.next([-0.001, -0.001], [true, true], [2, 1], false);
    c.update(0.01);
    finish(f, c);

    f = PairedHomingFixture();
    c = f.cycle();
    slow(f, c);
    f.next([-0.001, 0.001], [true, false], [2, 0], false);
    c.update(0.01);
    f.next([-0.001, -0.001], [true, true], [2, 1], false);
    c.update(0.01);
    check(f.latches.length == 0, "A second edge during deceleration waits for rest");
    finish(f, c);

    f = PairedHomingFixture();
    f.positions = [-0.001, 0.019];
    f.active = [true, false];
    f.edges = [1, 0];
    c = f.cycle();
    c.start();
    check(c.status() == "Backoff" && f.plan.length == 2, "An initially pressed contact releases both towers together");
    c.cancel();
    check(c.status() == "Fault" && f.stops == 1, "Cancellation stops the complete pair");

    for (kind in 0...5) {
      f = PairedHomingFixture();
      c = f.cycle();
      slow(f, c);
      f.next([-0.001, 0.019], [true, false], if (kind == 2) [0, 0] else if (kind == 3) [1, 0] else [2, 0], false);
      if (kind == 0) f.tick--;
      if (kind == 1) f.clock = "changed";
      if (kind == 4) f.omitEdge = true;
      var rejected = false;
      try c.update(0.01) catch (_:Exception) rejected = true;
      check(rejected && c.status() == "Fault" && f.stops >= 2,
        "Stale state, changed clocks, reset/old edges and missing captures fault and stop both towers");
    }
    f = PairedHomingFixture();
    f.captured = false;
    c = f.cycle();
    slow(f, c);
    f.next([-0.001, 0.019], [true, false], [2, 0], false);
    var samplingRejected = false;
    try c.update(0.02) catch (_:Exception) samplingRejected = true;
    check(samplingRejected && c.status() == "Fault", "Sampled contacts retain their owner-period precision budget");
    final axes = PairedHomingFixture().axes();
    var rejected = false;
    try PairedHomingCycle(PairedHomingFixture(), [[axes[0], axes[0]]]) catch (_:Exception) rejected = true;
    check(rejected, "Paired homing refuses duplicate independent coordinates");
    final dependent = HomingAxis("dependent", 2,
      [JointSwitch("h2", "j2", "frame", "home", {
        side: -1,
        trip: -0.001,
        hysteresis: 0.0002,
        repeatability: 0.00001
      }, {
        seed: 3,
        homeAfter: ["j0"]
      })],
      {velocity: 0.1, acceleration: 1, lower: 0, upper: 0.1, overtravel: 0.01, home: 0}, 0.01);
    rejected = false;
    try PairedHomingCycle(PairedHomingFixture(), [[axes[0], dependent]]) catch (_:Exception) rejected = true;
    check(rejected, "A member cannot home concurrently with its prerequisite");
    rejected = false;
    try PairedHomingCycle(PairedHomingFixture(), [[dependent, axes[1]]]) catch (_:Exception) rejected = true;
    check(rejected, "A missing prerequisite cannot be silently reordered");
    {
      f = PairedHomingFixture();
      c = f.cycle();
      c.start();
      // Neither an asserted contact nor a closing counter may be reused as a
      // precision capture: both need release and a new slow-approach epoch.
      f.next([-0.001, 0.019], [true, false], [1, 0], false);
      c.update(0.01);
      f.next(f.positions, f.active, f.edges, true);
      c.update(0.01);
      final target = [for (t in f.plan) t.position];
      f.next([target[0] + 0.001, target[1] + 0.001], [false, false], f.edges, true);
      rejected = false;
      try c.update(0.01) catch (_:Exception) rejected = true;
      check(rejected, "A stopped backoff must reach its actual held plan endpoint");
    }
    println("paired homing: equal displacement, independent captures, stop barriers, freshness and cancellation passed");
  }
}

private class PairedHomingFixture implements HomingGroupDriver {
  public var positions:Array<Float> = [0.02, 0.04];
  public var active:Array<Bool> = [false, false];
  public var edges:Array<Int> = [0, 0];
  public var plan:Array<HomingGroupTarget> = [];
  public var stops:Int = 0;
  public var latches:Array<String> = [];
  public var tick:Int = 1;
  public var clock:String = "pair";
  public var omitEdge:Bool = false;
  public var captured:Bool = true;
  var ready:Bool = true;
  public function new() {}
  public function axes():Array<HomingAxis> return [
    for (i in 0...2) HomingAxis("a" + i, i,
      [JointSwitch("h" + i, "j" + i, "frame", "home", {
        side: -1,
        trip: -0.001,
        hysteresis: 0.0002,
        repeatability: 0.00001
      }, {seed: i + 1})],
      {velocity: 0.1, acceleration: 1, lower: 0, upper: 0.1, overtravel: 0.01, home: 0}, 0.01)
  ];
  public function cycle():PairedHomingCycle return PairedHomingCycle(this, [axes()]);
  public function next(p:Array<Float>, a:Array<Bool>, e:Array<Int>, rest:Bool):Void {
    tick++;
    positions = p.copy();
    active = a.copy();
    edges = e.copy();
    ready = rest;
  }
  public function finish():Void {
    final p = positions.copy();
    for (t in plan) p[t.joint] = t.position;
    next(p, [false, false], edges, true);
  }
  public function observe(joint:Int):HomingObservation {
    final time = Int64.ofInt(tick * 10000000);
    final seq = Int64.ofInt(tick);
    final edge:Null<Float> = captured && edges[joint] > 0 && !omitEdge ? -0.001 : null;
    final count:Null<Int> = captured ? edges[joint] : null;
    return HomingObservation(positions[joint], 0,
      [HomingSwitchObservation("h" + joint, active[joint],
      {sequence: seq, timestampNs: time, clockId: clock},
      {edgePosition: edge, closingEdges: count, capturesEdges: captured})],
      time, clock, ready);
  }
  public function moveGroup(targets:Array<HomingGroupTarget>, v:Float, a:Float):Void {
    plan = targets.copy();
    ready = false;
  }
  public function stopGroup(joints:Array<Int>, a:Float):Void {
    stops++;
  }
  public function latch(id:String, p:Float, leader:Null<Float>):Void {
    if (leader != null) throw "Independent tower cannot share another coordinate's capture";
    latches.push(id + ":" + p);
    positions[id == "h0" ? 0 : 1] = 0;
  }
  public function velocity(j:Int, v:Float, a:Float):Void throw "Expected coordinated finite homing plan";
  public function moveTo(j:Int, p:Float, v:Float, a:Float):Void throw "Expected coordinated finite homing plan";
  public function returnHome(j:Int, p:Float, v:Float, a:Float):Void throw "Expected coordinated finite homing plan";
  public function stop(j:Int, a:Float):Void stopGroup([0, 1], a);
}
