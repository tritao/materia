package motionkit.robot;

import haxe.Int64;
import motionkit.kinematics.Twist6;
import robotkit.manipulation.AxialAdmittance;
import robotkit.spatial.Vec3;
import robotkit.spatial.Transform3;

/** Force projected against the press direction, stamped in the robot's source clock. */
typedef AxialForceObservation = {available:Bool, sourceClockId:String, timeNs:Int64, forceN:Float};

/**
 * Continuous axial contact regulation after an approach has stopped. Uses the
 * existing exclusive Cartesian servo owner, including joint bounds and timed
 * command validity. Travel and lateral/orientation errors are checked against measured
 * FK and every position reference before submission. Acceptance requires
 * sustained load and measured low TCP speed, followed by an observed stop
 * and a fresh final load check.
 *
 * The caller supplies collision clearance and independent contact-load guards.
 * No tool outputs are changed here. Keep updating after cancel/failure until
 * stopped before handing motion ownership to another runner.
 */
class AxialForceRunner {
  public final servo:ServoSession;
  public var failure(default, null):Null<String>;
  public var stopped(default, null):Bool = false;
  public var observationCount(default, null):Int = 0;
  public var lastForceN(default, null):Null<Float>;
  public var stableSeconds(default, null):Float = 0;
  final law:AxialAdmittance;
  final observe:Void->AxialForceObservation;
  final axis:Vec3;
  final origin:Transform3;
  final sourceClock:String;
  final ageNs:Int64;
  final deadline:Int64;
  final requiredStable:Float;
  final forceTolerance:Float;
  final lateralTolerance:Float;
  final angleTolerance:Float;
  final restSpeed:Float;
  var previousNs:Int64;
  var previousForceNs:Null<Int64>;
  var previousPoint:Vec3;
  var sequence:Int = 0;
  var braking:Bool = false;
  var accepted:Bool = false;
  var stableSince:Null<Int64>;
  var clockFailed:Bool = false;
  var measuredFaultStop:Bool = false;

  /** Direction is in the arm reference frame; travel bounds are relative to measured entry FK. */
  public function new(servo:ServoSession, observe:Void->AxialForceObservation, direction:Vec3, tuning:AxialAdmittance,
      maxAgeSeconds:Float, timeoutSeconds:Float, forceToleranceN:Float, stableSeconds:Float,
      lateralToleranceM:Float, angleToleranceRad:Float, restSpeedMps:Float) {
    if (servo == null || observe == null || direction == null || tuning == null)
      throw "Force regulation needs a servo owner, feedback, direction and tuning";
    for (value in [maxAgeSeconds, timeoutSeconds, forceToleranceN, stableSeconds, lateralToleranceM, angleToleranceRad, restSpeedMps])
      if (!Math.isFinite(value) || value <= 0) throw "Force regulation needs finite positive observation, acceptance and motion bounds";
    if (maxAgeSeconds <= tuning.maxStepSeconds)
      throw "Force regulation command validity must exceed its largest sample interval";
    if (stableSeconds >= timeoutSeconds || angleToleranceRad > Math.PI || forceToleranceN >= tuning.targetForceN)
      throw "Force regulation needs a positive load band and a stable interval inside its deadline";
    var snapshot = servo.robot.snapshot();
    if (snapshot.sourceClockId == null || snapshot.sourceClockId.length == 0 || snapshot.sourceClockId == "unspecified")
      throw "Force regulation needs an identified robot source clock";
    if (snapshot.trajectoryActive) throw "Force regulation cannot take over active planned motion";
    for (index in servo.manipulator.jointIndices())
      if (Math.abs(snapshot.velocities.get(index)) > 1e-4) throw "Force regulation must begin from observed rest";
    this.servo = servo; this.observe = observe; this.axis = direction.normalized(); this.law = tuning.fresh();
    this.forceTolerance = forceToleranceN; this.requiredStable = stableSeconds;
    this.lateralTolerance = lateralToleranceM; this.angleTolerance = angleToleranceRad; this.restSpeed = restSpeedMps;
    sourceClock = snapshot.sourceClockId; previousNs = snapshot.sourceTimestampNs;
    // Keep floating-point conversion within an exactly representable nanosecond range.
    if (maxAgeSeconds*1e9 > 9007199254740991.0 || timeoutSeconds*1e9 > 9007199254740991.0)
      throw "Force regulation clock intervals exceed the exact nanosecond range";
    ageNs = Int64.fromFloat(maxAgeSeconds*1e9); deadline = previousNs+Int64.fromFloat(timeoutSeconds*1e9);
    if (ageNs <= Int64.ofInt(0) || deadline <= previousNs) throw "Force regulation needs representable positive clock intervals";
    origin = pose(snapshot); previousPoint = origin.translation;
    if (servo.tracksPosition()) servo.constrainPositionReferences(reference -> {
      // A fault may rebase the drive to measured position and brake. The failed
      // owner cannot resume regulation, even if that stop lies outside the
      // working envelope. Accepted stops must retain the envelope and preload.
      if (failure == null) checkEnvelope(reference, "position reference");
    });
    servo.update(); // Prime its source-clock period while the arm is still at rest.
  }
  function checkEnvelope(current:Transform3, kind:String):Void {
    var delta = current.translation.sub(origin.translation), travel = delta.dot(axis);
    if (travel < law.lowerM || travel > law.upperM || delta.sub(axis.scale(travel)).norm() > lateralTolerance ||
        current.rotation.angularDistance(origin.rotation) > angleTolerance)
      throw 'Force regulation exceeded its $kind pose envelope';
  }
  function pose(snapshot:robotkit.core.RobotSnapshot):Transform3 return servo.manipulator.tcpPose(
    [for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)]);
  function fail(reason:String, holdMeasuredPosition:Bool = true):Void {
    // Latch each stop transition. Repeated bad feedback must not rebase
    // the position drive on every tick while the physical stop is settling.
    var first = failure == null;
    if (first) failure = reason;
    accepted = false; braking = true;
    if (holdMeasuredPosition && !measuredFaultStop) {
      // A later feedback/command fault may escalate a reference-preserving
      // acquisition stop, once. It must not be hidden by the earlier timeout.
      if (!first) failure += '; stopping fault: $reason';
      measuredFaultStop = true; servo.stop(true);
    } else if (first) servo.stop(false);
  }
  public function cancel():Void fail("Force regulation cancelled");
  public function completed():Bool return stopped && accepted && failure == null;

  public function update():Void {
    if (stopped) return;
    var snapshot = servo.robot.snapshot(), now = snapshot.sourceTimestampNs;
    if (snapshot.sourceClockId != sourceClock || now < previousNs) clockFailed = true;
    if (clockFailed) {
      // An epoch change invalidates the old expiry and servo integration history.
      // Issue zeros without touching tool outputs; never resume that servo owner.
      fail("Force regulation joint clock changed epoch or regressed");
      servo.robot.submit(robotkit.core.RobotCommand.JointTargets([for (index in servo.manipulator.jointIndices())
        robotkit.core.JointTarget.velocity(index,0)],null));
      stopped = !snapshot.trajectoryActive;
      for (index in servo.manipulator.jointIndices()) if (Math.abs(snapshot.velocities.get(index)) > 1e-5) stopped = false;
      return;
    }
    if (snapshot.sourceClockId == sourceClock && now == previousNs) return; // Never renew a command on duplicate feedback.
    try {
      if (snapshot.sourceClockId != sourceClock || now < previousNs) throw "Force regulation joint clock changed epoch or regressed";
      var seconds = Int64.toFloat(now-previousNs)*1e-9;
      var current = pose(snapshot), delta = current.translation.sub(origin.translation);
      var speed = current.translation.sub(previousPoint).norm()/seconds;
      previousNs = now; previousPoint = current.translation;
      var travel = delta.dot(axis);
      checkEnvelope(current, "measured");
      var sample = observe();
      if (sample == null || !sample.available || sample.sourceClockId != sourceClock || !Math.isFinite(sample.forceN) ||
          sample.timeNs > now || now-sample.timeNs > ageNs || (previousForceNs != null && sample.timeNs <= cast(previousForceNs,Int64)))
        throw "Contact feedback: force regulation needs fresh finite force feedback on the robot clock";
      previousForceNs = sample.timeNs; lastForceN = sample.forceN; observationCount++;
      var inBand = Math.abs(sample.forceN-law.targetForceN) <= forceTolerance;
      if (!braking) {
        if (now >= deadline) {
          // Acquisition has ended, but feedback is still fresh and no independent
          // load guard has tripped. Brake the existing reference rather than
          // jumping every joint to its deflected measured pose. This retains
          // alignment and may retain load; it never authorizes release.
          fail("Force regulation exceeded its contact acquisition deadline",false);
        } else {
          law.advance(sample.forceN, seconds);
          if (inBand && speed <= restSpeed) {
            if (stableSince == null) stableSince = sample.timeNs;
            stableSeconds = Int64.toFloat(sample.timeNs-cast(stableSince,Int64))*1e-9;
          } else {stableSince = null; stableSeconds = 0;}
          if (stableSeconds >= requiredStable) {accepted = true; braking = true; servo.stop();}
          else {
            var velocity = law.velocityMps;
            var available = velocity >= 0 ? law.upperM-travel : travel-law.lowerM;
            var safe = kinematicskit.StepLimits.brakingSpeed(law.maxAccelerationMps2,
              seconds+Int64.toFloat(ageNs)*1e-9, available);
            velocity = Math.max(-safe,Math.min(safe,velocity));
            var v = axis.scale(velocity);
            var rejected = servo.command(new Twist6(v.x,v.y,v.z,0,0,0),++sequence,now+ageNs);
            if (rejected != null) throw 'Force regulation servo command rejected: $rejected';
          }
        }
      } else if (accepted && !inBand) fail("Force regulation lost its load band while stopping");
    } catch (error:Dynamic) fail(Std.string(error));
    try {
      var tick = servo.update();
      var rest = !snapshot.trajectoryActive;
      for (index in servo.manipulator.jointIndices()) if (Math.abs(snapshot.velocities.get(index)) > 1e-5) rest = false;
      if (braking && tick.atRest && rest) stopped = true;
    } catch (error:Dynamic) fail(Std.string(error));
  }
}
