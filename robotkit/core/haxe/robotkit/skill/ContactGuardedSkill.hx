package robotkit.skill;

import robotkit.core.RobotSnapshot;

typedef ContactLoadObservation = {
  var timeSeconds:Float;
  var available:Bool;
  /** Largest per-counterpart sum of contact-force magnitudes. */
  var largestPairLoadN:Float;
  var netForceN:Float;
  /** Magnitude about the measured body's frame origin. */
  var torqueNm:Float;
}

/** Checks measured loads before starting and before every child update. Never changes tooling outputs. */
class ContactGuardedSkill implements Skill {
  final inner:Skill;
  final limits:ContactLoadLimits;
  final observe:Void->ContactLoadObservation;
  final now:Void->Float;
  final lifecycle = new SkillLifecycle();
  var childStarted = false;
  var lastObservationTime:Null<Float>;
  var lastClock:Null<Float>;
  var newObservation = false;
  var unchangedSeconds = 0.0;
  public var peakPairLoadN(default, null) = 0.0;
  public var observationCount(default, null) = 0;
  public var lastObservation(default, null):Null<ContactLoadObservation>;

  public function new(inner:Skill, limits:ContactLoadLimits, observe:Void->ContactLoadObservation, now:Void->Float) {
    if (inner == null || limits == null || observe == null || now == null) throw "Contact guard needs a skill, limits and clocked feedback";
    this.inner = inner; this.limits = limits; this.observe = observe; this.now = now;
  }
  public function start():Void {
    lifecycle.begin(); childStarted = false; lastObservationTime = null; lastClock = null; unchangedSeconds = 0;
    peakPairLoadN = 0; observationCount = 0;
    lastObservation = null;
    if (!check()) return;
    try {childStarted = true; inner.start(); accept(inner.status());}
    catch (error:Dynamic) stop('Contact-guarded skill: $error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return status();
    if (!Math.isFinite(durationSeconds) || durationSeconds <= 0) stop("Contact feedback: invalid control interval");
    else if (check()) {
      if (!newObservation) {
        unchangedSeconds += durationSeconds;
        if (unchangedSeconds > limits.maxObservationAgeSeconds + 1e-9) stop("Contact feedback: repeated observation or frozen clock");
      } else {
        unchangedSeconds = 0;
        try accept(inner.update(snapshot, durationSeconds)) catch (error:Dynamic) stop('Contact-guarded skill: $error');
      }
    }
    return status();
  }
  function check():Bool {
    try {
      var measured = observe(), time = now();
      if (measured == null || !measured.available) throw "unavailable load measurement";
      for (value in [time, measured.timeSeconds, measured.largestPairLoadN, measured.netForceN, measured.torqueNm])
        if (!Math.isFinite(value)) throw "nonfinite measurement or clock";
      if (measured.timeSeconds > time + 1e-9 || time - measured.timeSeconds > limits.maxObservationAgeSeconds + 1e-9 ||
          (lastObservationTime != null && measured.timeSeconds < lastObservationTime) ||
          (lastClock != null && time < lastClock)) throw "stale or nonmonotonic measurement";
      if (measured.largestPairLoadN < 0 || measured.netForceN < 0 || measured.torqueNm < 0) throw "negative load magnitude";
      lastObservation = {timeSeconds: measured.timeSeconds, available: true, largestPairLoadN: measured.largestPairLoadN,
        netForceN: measured.netForceN, torqueNm: measured.torqueNm};
      newObservation = lastObservationTime == null || measured.timeSeconds > lastObservationTime;
      lastObservationTime = measured.timeSeconds; lastClock = time;
      if (newObservation) observationCount++;
      peakPairLoadN = Math.max(peakPairLoadN, measured.largestPairLoadN);
      if (measured.largestPairLoadN > limits.maxPairLoadN || measured.netForceN > limits.maxNetForceN ||
          measured.torqueNm > limits.maxTorqueNm) {
        stop('Contact limit: contact=${measured.largestPairLoadN} N, net=${measured.netForceN} N, torque=${measured.torqueNm} N m');
        return false;
      }
      return true;
    } catch (error:Dynamic) {stop('Contact feedback: $error'); return false;}
  }
  function accept(value:SkillStatus):Void switch value {
    case Running:
    case Succeeded: lifecycle.succeed("Guarded operation completed within contact limits");
    case Failed(message): lifecycle.fail(message);
    case Cancelled: lifecycle.cancel();
    case Idle: stop("Contact-guarded skill returned to idle");
  }
  function stop(message:String):Void {
    if (childStarted) try inner.cancel() catch (error:Dynamic) message += '; child stop failed: $error';
    lifecycle.fail(message);
  }
  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    try {if (childStarted) inner.cancel(); lifecycle.cancel();}
    catch (error:Dynamic) lifecycle.fail('Contact-guarded child stop failed: $error');
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
