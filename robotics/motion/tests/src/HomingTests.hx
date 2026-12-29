import materia.motion.robot.HomingAxis;
import materia.motion.robot.HomingCycle;
import materia.motion.robot.HomingDriver;
import materia.motion.robot.HomingDriver.HomingObservation;
import materia.motion.robot.HomingDriver.HomingSwitchObservation;
import materia.robot.model.JointSwitch;
import materia.robot.runtime.HomingControlReadiness;
import materia.robot.runtime.HomingSideControl;
import std.Int64;

/** Cycle sequencing and cleanup; physical endpoint behavior is covered by native simkit. */
class HomingTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function approach(driver:HomingFixture, cycle:HomingCycle):Void {
    cycle.start();
    driver.next(-0.001, true, false, 1, 0);
    cycle.update(0.01);
    driver.next(-0.001, true, false, 1, 0);
    cycle.update(0.01);
    for (_ in 0...6) {
      if (cycle.status() != "Backoff") break;
      driver.next(driver.moves[driver.moves.length - 1], false, false, 1, 0);
      cycle.update(0.01);
    }
    check(cycle.status() == "Approach", "Home must release and stop before slow approach");
    check(driver.moves.length > 0 && driver.speeds.length == 2 && driver.speeds[1] <= driver.speeds[0],
      "Cycle uses finite backoff plans between search and capture-aware approach");
    driver.events = [];
  }
  public static function run():Void {
    // Fast switch release must not create a long precision-speed return.
    final contact = JointSwitch("home", "z", "frame", "home", {
      side: -1,
      trip: -0.001,
      hysteresis: 0.0002,
      repeatability: 0.00002
    }, {seed: 1});
    final axis = HomingAxis("z", 0, [contact],
      {velocity: 1.0, acceleration: 2.0, lower: 0.0, upper: 0.5, overtravel: 0.01, home: 0.0}, 0.02);
    check(axis.positionTolerance == 0.00002 && axis.home == 0.0,
      "A homed axis rests at its authored home, the one coordinate the motion system knows as its home");
    final counted = HomingAxis("z", 0, [contact],
      {velocity: 1.0, acceleration: 2.0, lower: 0.0, upper: 0.5, overtravel: 0.01, home: 0.0}, 0.02,
      {positionResolution: 0.00005});
    check(Math.abs(counted.positionTolerance - 0.00007) < 1e-12 && counted.releaseDistance >= 0.0001
      && counted.latchSpeed == axis.latchSpeed,
      "Counter resolution bounds attainable home and backoff positions without relaxing switch capture speed");
    check(axis.dynamics.stoppingDistance(axis.seekSpeed) <= 0.009 + 1e-12,
      "Search speed accounts for latency, acceleration and jerk before the end stop");
    check(axis.capturedApproachSpeed > axis.latchSpeed,
      "Captured edges permit a faster approach than sampled positions");
    final capped = HomingAxis("z", 0, [contact],
      {velocity: 1.0, acceleration: 2.0, lower: 0.0, upper: 0.5, overtravel: 0.01, home: 0.0}, 0.02,
      {captureSpeedLimit: 0.0001});
    check(capped.capturedApproachSpeed == 0.0001
      && capped.seekSpeed == axis.seekSpeed && capped.positionTolerance == axis.positionTolerance,
      "Commissioned capture cap slows only the final pass and retains physical precision");
    for (limit in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      var rejected = false;
      try HomingAxis("z", 0, [contact],
        {velocity: 1.0, acceleration: 2.0, lower: 0.0, upper: 0.5, overtravel: 0.01, home: 0.0}, 0.02,
        {captureSpeedLimit: limit}) catch (_:Exception) rejected = true;
      check(rejected, "Invalid homing capture caps are rejected");
    }
    final slow = materia.motion.robot.HomingDynamics(2.0, 20.0, 0.1, 0.02);
    check(slow.speedForRoom(0.001, 1.0) < axis.dynamics.speedForRoom(0.001, 1.0),
      "A longer response and tighter jerk limit reduce safe switch approach speed");
    function home(id:String, after:Array<String>):HomingAxis {
      return HomingAxis("axis-" + id,
        if (id == "lift") 0 else if (id == "rail") 1 else 2,
        [JointSwitch("switch-" + id, id, "frame", "home", {
          side: -1,
          trip: -0.001,
          hysteresis: 0.0002,
          repeatability: 0.00002
        }, {
          seed: 1,
          homeAfter: after
        })],
        {velocity: 0.1, acceleration: 1.0, lower: 0.0, upper: 0.5, overtravel: 0.01, home: 0.0},
        0.01);
    }
    final ordered = materia.motion.robot.HomingSequence.order([home("rail", ["lift"]), home("lift", [])]);
    check(ordered[0].id == "axis-lift", "Authored dependencies determine order without XYZ naming");
    for (invalid in [[home("rail", ["missing"])], [home("rail", ["lift"]), home("lift", ["rail"])]]) {
      var rejected = false;
      try materia.motion.robot.HomingSequence.order(invalid) catch (_:Exception) rejected = true;
      check(rejected, "Homing rejects missing prerequisites and dependency cycles");
    }
    final active = HomingFixture();
    active.next(-0.001, true, true, 1, 1);
    active.cycle().start();
    check(active.moves.length == 1 && active.speeds.length == 0,
      "An already-active switch starts with a finite release plan");
    // The command endpoint and physical switch clearance are distinct:
    // finite drive steps/compliance need not settle at the held coordinate exactly.
    final following = HomingFixture();
    following.next(-0.001, true, true, 1, 1);
    final followingCycle = following.cycle();
    followingCycle.start();
    final followingTarget = following.moves[0];
    following.setpointPosition = followingTarget;
    following.next(followingTarget + 0.00003, false, false, 1, 1, true);
    followingCycle.update(0.01);
    check(followingCycle.status() == "Backoff" && following.moves.length > 1,
      "A released switch still needs physical clearance beyond its first released observation");
    for (_ in 0...6) {
      if (followingCycle.status() != "Backoff") break;
      final nextFollowingTarget = following.moves[following.moves.length - 1];
      following.setpointPosition = nextFollowingTarget;
      following.next(nextFollowingTarget + 0.00003, false, false, 1, 1, true);
      followingCycle.update(0.01);
    }
    check(followingCycle.status() == "Approach",
      "A correct held backoff and measured clearance tolerate a settled following offset");
    final wrongBackoff = HomingFixture();
    wrongBackoff.next(-0.001, true, true, 1, 1);
    final wrongBackoffCycle = wrongBackoff.cycle();
    wrongBackoffCycle.start();
    final wrongBackoffTarget = wrongBackoff.moves[0];
    wrongBackoff.setpointPosition = wrongBackoffTarget + 0.001;
    wrongBackoff.next(wrongBackoffTarget, false, false, 1, 1, true);
    var wrongBackoffRejected = false;
    try wrongBackoffCycle.update(0.01) catch (_:Exception) wrongBackoffRejected = true;
    check(wrongBackoffRejected && wrongBackoffCycle.status() == "Fault",
      "A measured position cannot hide the wrong held backoff endpoint");
    final sampled = HomingFixture();
    sampled.captured = false;
    final sampledCycle = sampled.cycle();
    approach(sampled, sampledCycle);
    check(sampled.speeds[1] <= 0.00001 / 0.01 * 0.25 + 1e-12,
      "Digital-only switches retain their sampled-position precision budget");
    sampled.next(-0.002, true, true, 2, 1);
    sampledCycle.update(0.01);
    check(sampledCycle.status() == "StopAfterLatch", "Sampled switches still latch from a fresh observed position");
    final omitted = HomingFixture();
    final omittedCycle = omitted.cycle();
    approach(omitted, omittedCycle);
    omitted.omitCapture = true;
    omitted.next(-0.002, true, true, 2, 1);
    var rejectedCapture = false;
    try omittedCycle.update(0.01) catch (_:Exception) rejectedCapture = true;
    check(rejectedCapture && omittedCycle.status() == "Fault",
      "A captured-edge source cannot silently fall back to sampled positions");
    final missing = HomingFixture();
    final missingCycle = missing.cycle();
    missingCycle.start();
    missing.next(-0.01, false, false, 0, 0, true);
    var missingRejected = false;
    try missingCycle.update(0.01) catch (_:Exception) missingRejected = true;
    check(missingRejected && missingCycle.status() == "Fault",
      "A search ending without a switch faults instead of waiting forever");
    final stuck = HomingFixture();
    stuck.next(-0.001, true, true, 1, 1);
    final stuckCycle = stuck.cycle();
    stuckCycle.start();
    for (_ in 0...2000) {
      if (!stuckCycle.isActive()) break;
      stuck.next(stuck.moves[stuck.moves.length - 1], true, true, 1, 1);
      try stuckCycle.update(0.01) catch (_:Exception) {
        // Stuck switch faults during release travel; fault status is checked after the loop.
      }
    }
    check(stuckCycle.status() == "Fault" && stuck.events.contains("end"),
      "A switch stuck active faults at bounded release travel and closes the squaring scope");
    final changed = HomingFixture();
    final changedCycle = changed.cycle();
    approach(changed, changedCycle);
    changed.captured = false;
    changed.next(-0.001, true, false, 2, 0);
    var changedRejected = false;
    try changedCycle.update(0.01) catch (_:Exception) changedRejected = true;
    check(changedRejected && changedCycle.status() == "Fault", "Capture capabilities cannot change during homing");
    final delayed = DelayedHomingFixture();
    final delayedCycle = delayed.cycle();
    approach(delayed, delayedCycle);
    delayed.delayHolds = true;
    delayed.next(-0.001, true, false, 2, 0);
    delayedCycle.update(0.01);
    delayedCycle.update(0.01);
    check(delayedCycle.status() == "Approach",
      "A pending control must wait without consuming the same cached capture twice");
    delayed.next(-0.0015, true, false, 2, 0);
    delayedCycle.update(0.01);
    check(delayed.holdPolls > 0 && delayedCycle.status() == "Approach",
      "First-side hold acknowledgment must progress while the second switch is open");
    delayed.next(-0.002, true, true, 2, 1);
    delayedCycle.update(0.01);
    check(delayedCycle.status() == "AwaitSideHolds" && !delayed.events.contains("stop"),
      "Slow approach must await both side hold acknowledgments before stopping");
    delayed.delayHolds = false;
    delayed.next(-0.002, true, true, 2, 1);
    delayedCycle.update(0.01);
    check(delayedCycle.status() == "StopAfterLatch" && delayed.events.contains("stop"),
      "Accepted side holds must allow the latch stop");

    var driver = HomingFixture();
    var cycle = driver.cycle();
    approach(driver, cycle);
    driver.next(-0.001, true, false, 2, 0);
    cycle.update(0.01);
    check(driver.events.join(",") == "hold:left", "First captured side must hold independently");
    driver.next(-0.002, true, true, 2, 1);
    cycle.update(0.01);
    driver.calibrationReady = false;
    driver.next(-0.002, true, true, 2, 1);
    cycle.update(0.01);
    check(driver.events.join(",") == "hold:left,hold:right,stop",
      "Home must keep side holds until the whole endpoint is ready for calibration");
    driver.calibrationReady = true;
    driver.next(-0.002, true, true, 2, 1);
    cycle.update(0.01);
    check(driver.events.join(",") == "hold:left,hold:right,stop,release,latch:left,latch:right,calibrate,end,return",
      "Home must stop, release, latch and calibrate all sides before returning");
    check(driver.leaderCaptureSeen == -0.002, "Leader latch must include travel after first side held");
    driver.next(-0.002, true, true, 2, 1);
    cycle.update(0.01);
    check(cycle.status() == "Return", "An idle snapshot before return-command admission does not falsely fault");
    driver.calibrationReady = false;
    driver.next(0.0, false, false, 2, 1);
    cycle.update(0.01);
    check(!cycle.isComplete(), "Home must wait for the return plan to drain before completion");
    driver.calibrationReady = true;
    driver.setpointPosition = 0;
    driver.next(0.0000264, false, false, 2, 1);
    cycle.update(0.01);
    check(cycle.isComplete(),
      "Referenced return finishes at its held counter target despite mechanical following error");
    check(driver.observe(0).position == 0.0000264,
      "Homing preserves measured following error without feeding it into the reference");

    final wrong = HomingFixture();
    final wrongCycle = wrong.cycle();
    approach(wrong, wrongCycle);
    wrong.next(-0.001, true, false, 2, 0);
    wrongCycle.update(0.01);
    wrong.next(-0.002, true, true, 2, 1);
    wrongCycle.update(0.01);
    wrong.next(-0.002, true, true, 2, 1);
    wrongCycle.update(0.01);
    check(wrongCycle.status() == "Return", "Wrong-target fixture reaches the final return");
    wrong.setpointPosition = 0.001;
    wrong.next(0, false, false, 2, 1);
    var wrongTarget = false;
    try wrongCycle.update(0.01) catch (error:Exception) wrongTarget = '$error'.contains("held coordinate");
    check(wrongTarget && wrongCycle.status() == "Fault",
      "A drained return at the wrong counter target faults instead of waiting forever");

    driver = HomingFixture();
    cycle = driver.cycle();
    approach(driver, cycle);
    driver.next(-0.001, true, false, 1, 0);
    var rejected = false;
    try cycle.update(0.01) catch (_:Exception) rejected = true;
    check(rejected && cycle.status() == "Fault" && driver.events.contains("end"),
      "An old edge capture must fault and close squaring");

    driver = HomingFixture();
    cycle = driver.cycle();
    cycle.start();
    driver.failStop = true;
    var cancelError:Null<String> = null;
    try cycle.cancel() catch (error:Exception) cancelError = '$error';
    check(cycle.status() == "Fault" && driver.events.contains("end")
      && cancelError != null && cancelError.contains("stop failed")
      && cycle.fault != null && cycle.fault.contains("stop failed"),
      "Cancellation must close squaring and surface stop failures");

    // Stop failure during fault handling in update() must not be swallowed.
    driver = HomingFixture();
    cycle = driver.cycle();
    approach(driver, cycle);
    driver.failStop = true;
    driver.omitCapture = true;
    driver.next(-0.002, true, true, 2, 1);
    var updateError:Null<String> = null;
    try cycle.update(0.01) catch (error:Exception) updateError = '$error';
    check(cycle.status() == "Fault" && driver.events.contains("end")
      && updateError != null && updateError.contains("stop failed")
      && cycle.fault != null && cycle.fault.contains("stop failed"),
      "Fault cleanup stop failure in update() must be preserved in fault and thrown error");

    println("homing: side hold order, compensated capture, stale edge and cancellation cleanup");
  }
}

class HomingFixture implements HomingDriver implements HomingSideControl {
  public var events:Array<String> = [];
  public var speeds:Array<Float> = [];
  public var moves:Array<Float> = [];
  public var captured:Bool = true;
  public var omitCapture:Bool = false;
  var moving:Bool = false;
  public var failStop:Bool = false;
  public var calibrationReady:Bool = true;
  public var setpointPosition:Null<Float> = null;
  public var leaderCaptureSeen:Float = 0.0;
  var tick:Int = 1;
  var position:Float = 0.0;
  var left:Bool = false;
  var right:Bool = false;
  var leftEdges:Int = 0;
  var rightEdges:Int = 0;
  public function new() {}
  public function cycle():HomingCycle {
    final contacts = [
      JointSwitch("left", "y", "leftFrame", "home", {
        side: -1,
        trip: -0.001,
        hysteresis: 0.0002,
        repeatability: 0.00001
      }, {
        seed: 1,
        driveJoint: "leftMotor"
      }),
      JointSwitch("right", "y", "rightFrame", "home", {
        side: -1,
        trip: -0.001,
        hysteresis: 0.0002,
        repeatability: 0.00001
      }, {
        seed: 2,
        driveJoint: "rightMotor"
      })
    ];
    return HomingCycle(this, [HomingAxis("y", 0, contacts,
      {velocity: 0.1, acceleration: 1.0, lower: 0.0, upper: 0.1, overtravel: 0.01, home: 0.0}, 0.01)], this);
  }
  public function next(position:Float, left:Bool, right:Bool, leftEdges:Int, rightEdges:Int, rest:Bool = false):Void {
    if (rest) moving = false;
    tick++;
    this.position = position;
    this.left = left;
    this.right = right;
    this.leftEdges = leftEdges;
    this.rightEdges = rightEdges;
  }
  public function observe(joint:Int):HomingObservation {
    final sequence = Int64.ofInt(tick);
    final time = Int64.ofInt(tick * 10000000);
    return HomingObservation(position,
      0.0,
      [
        HomingSwitchObservation("left",
          left,
          {sequence: sequence, timestampNs: time, clockId: "fixture"},
          {
            edgePosition: captured && !omitCapture && leftEdges > 0 ? -0.001 : null,
            closingEdges: captured ? leftEdges : null,
            capturesEdges: captured
          }),
        HomingSwitchObservation("right",
          right,
          {sequence: sequence, timestampNs: time, clockId: "fixture"},
          {
            edgePosition: captured && !omitCapture && rightEdges > 0 ? -0.002 : null,
            closingEdges: captured ? rightEdges : null,
            capturesEdges: captured
          })
      ],
      time,
      "fixture",
      calibrationReady && !moving,
      setpointPosition);
  }
  public function velocity(joint:Int, velocity:Float, acceleration:Float):Void {
    moving = true;
    speeds.push(Math.abs(velocity));
    events.push("velocity");
  }
  public function moveTo(joint:Int, position:Float, velocity:Float, acceleration:Float):Void {
    moves.push(position);
    events.push("move");
  }
  public function stop(joint:Int, acceleration:Float):Void {
    moving = false;
    events.push("stop");
    if (failStop) throw "stop failed";
  }
  public function latch(id:String, position:Float, leaderCounterPosition:Null<Float>):Void {
    events.push("latch:" + id);
    if (id == "left" && leaderCounterPosition != null) leaderCaptureSeen = leaderCounterPosition;
  }
  public function returnHome(joint:Int, position:Float, velocity:Float, acceleration:Float):Void events.push("return");
  public function beginSquaring(ids:Array<String>):Void events.push("begin");
  public function endSquaring():Void events.push("end");
  public function hold(id:String):Void events.push("hold:" + id);
  public function releaseAll():Void events.push("release");
  public function calibrate(ids:Array<String>):Void events.push("calibrate");
  public function leaderCapture(id:String,
      sideCapture:Float):Float return id == "left" ? sideCapture - 0.001 : sideCapture;
}

class DelayedHomingFixture extends HomingFixture implements HomingControlReadiness {
  public var delayHolds:Bool = false;
  public var holdPolls:Int = 0;
  var waiting:Bool = false;
  public function new() {
    super();
  }
  override public function hold(id:String):Void {
    super.hold(id);
    waiting = true;
  }
  public function controlsReady():Bool {
    if (waiting) {
      holdPolls++;
      if (delayHolds) return false;
      waiting = false;
    }
    return true;
  }
}

function main():Void HomingTests.run();
