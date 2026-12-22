package robotkit.manipulation;

/**
 * Independent acceptance of one engaged-fastener observation stream.
 * This evaluator owns no actuator and emits no drive command. Its Stopping phase
 * requests the execution owner stop driving; completion still requires observed
 * rest and retained clamp. The owner independently supervises the actuator.
 */
class FasteningAcceptance {
  public final policy:FasteningPolicy;
  public final fastenerId:String;
  public var phase(default, null):FasteningPhase = Rundown;
  public var failure(default, null):Null<String>;
  public var observations(default, null):Int = 0;
  public var stableSeconds(default, null):Float = 0;
  public var tighteningStableSeconds(default, null):Float = 0;
  public var peakTorqueNm(default, null):Float = 0;
  public var advanceM(default, null):Float = 0;
  public var turns(default, null):Float = 0;
  public var retainedClampN(default, null):Float = 0;
  var clock:Null<String>;
  var start:Float = 0;
  var previousTime:Float = 0;
  var angle0:Float = 0;
  var depth0:Float = 0;
  var maximumAngle:Float = 0;
  var earlyTorqueSince:Null<Float>;
  var stableSince:Null<Float>;

  public function new(policy:FasteningPolicy, fastenerId:String) {
    if (policy == null) throw "Fastening needs an authored policy";
    if (fastenerId == null || fastenerId.length == 0) throw "Fastening needs an identified fastener";
    this.policy = policy;
    this.fastenerId = fastenerId;
  }

  public function stopped():Bool return phase == Complete || phase == Failed;
  public function cancel():Void fail("Fastening cancelled");

  /**
   * An acquisition adapter can refuse unavailable or incompatible evidence.
   * This never acknowledges a stop or emits an actuator command.
   */
  public function refuse(reason:String):FasteningPhase {
    if (reason == null || reason.length == 0) throw "Fastening refusal needs a reason";
    return fail(reason);
  }

  function fail(reason:String):FasteningPhase {
    if (!stopped()) {
      failure = reason;
      phase = Failed;
      stableSeconds = 0;
    }
    return phase;
  }

  function observeStable(stable:Bool, time:Float):Void {
    if (!stable) {
      stableSince = null;
      stableSeconds = 0;
    } else {
      var since = stableSince;
      if (since == null) {
        stableSince = time;
        since = time;
      }
      stableSeconds = time - since;
    }
  }

  /**
   * A separate retention window preserves the accepted screw's coordinates,
   * clock, reversal history and overall deadline. It never re-drives a joint.
   */
  public function retention():FasteningAcceptance {
    if (phase != Complete) throw "Retention needs accepted tightening and retained drive stop";
    var result = new FasteningAcceptance(policy, fastenerId);
    result.phase = Stopping;
    result.observations = observations;
    result.clock = clock;
    result.start = start;
    result.previousTime = previousTime;
    result.angle0 = angle0;
    result.depth0 = depth0;
    result.maximumAngle = maximumAngle;
    result.peakTorqueNm = peakTorqueNm;
    result.advanceM = advanceM;
    result.turns = turns;
    result.tighteningStableSeconds = tighteningStableSeconds;
    return result;
  }

  /**
   * completionReady gates the final stable interval on an independently
   * observed execution milestone. All motion/load checks continue while false.
   */
  public function observe(s:FasteningObservation, nowSeconds:Float, completionReady:Bool = true):FasteningPhase {
    if (stopped()) return phase;
    if (s == null || s.sourceClock == null || s.sourceClock.length == 0) return fail("Fastening feedback unavailable");
    for (v in [
      nowSeconds,
      s.timeSeconds,
      s.angleRad,
      s.advanceM,
      s.angularSpeedRadps,
      s.axialSpeedMps,
      s.torqueNm,
      s.clampForceN
    ]) if (!Math.isFinite(v)) return fail("Fastening feedback nonfinite");
    if (nowSeconds < s.timeSeconds || nowSeconds - s.timeSeconds > policy.maximumSampleAgeSeconds
      || s.clampForceN < 0) return fail("Fastening feedback stale or invalid");
    if (s.fastenerId != fastenerId) return fail("Fastening observation identifies a different fastener");
    if (!s.present) return fail("Fastener missing");
    if (observations == 0) {
      clock = s.sourceClock;
      start = s.timeSeconds;
      previousTime = s.timeSeconds;
      angle0 = s.angleRad;
      depth0 = s.advanceM;
    } else if (s.sourceClock != clock || s.timeSeconds <= previousTime
      || s.timeSeconds - previousTime > policy.maximumSampleAgeSeconds)
      return fail("Fastening feedback clock changed or discontinuous");
    previousTime = s.timeSeconds;
    observations++;
    var angle = s.angleRad - angle0;
    maximumAngle = Math.max(maximumAngle, angle);
    turns = angle / (2 * Math.PI);
    advanceM = s.advanceM - depth0;
    peakTorqueNm = Math.max(peakTorqueNm, Math.abs(s.torqueNm));
    if (s.clampForceN > policy.maximumClampN) return fail("Fastening clamp limit exceeded");
    if (peakTorqueNm > policy.maximumTorqueNm) return fail("Fastening torque limit exceeded");
    if (maximumAngle - angle > policy.reverseToleranceRad) return fail("Fastening unexpected reversal");
    if (s.timeSeconds - start > policy.timeoutSeconds) return fail("Fastening timed out");
    if (advanceM < -policy.depthToleranceM || advanceM > policy.advanceM + policy.depthToleranceM)
      return fail("Fastening depth outside envelope");
    if (Math.abs(advanceM - turns * policy.pitchM) > policy.leadToleranceM)
      return fail("Fastening rotation and axial advance disagree");
    var atDepth = Math.abs(advanceM - policy.advanceM) <= policy.depthToleranceM
      && turns * policy.pitchM >= policy.advanceM - policy.depthToleranceM - policy.leadToleranceM;
    var atRest = Math.abs(s.angularSpeedRadps) <= policy.restAngularSpeedRadps
      && Math.abs(s.axialSpeedMps) <= policy.restAxialSpeedMps;
    if (phase == Rundown) {
      if (s.torqueNm > policy.maximumRundownTorqueNm) {
        if (earlyTorqueSince == null) earlyTorqueSince = s.timeSeconds;
      } else earlyTorqueSince = null;
      var earlySince = earlyTorqueSince;
      if (atDepth) {
        phase = Tightening;
        observeStable(false, s.timeSeconds);
      } else if (earlySince != null && s.timeSeconds - earlySince >= policy.stableSeconds)
        return fail("Fastening torque rose before seating");
    }
    if (phase == Tightening) {
      var stable = atDepth && atRest && s.clampForceN >= policy.minimumClampN
        && Math.abs(s.torqueNm - policy.targetTorqueNm) <= policy.torqueToleranceNm;
      observeStable(stable, s.timeSeconds);
      if (stableSeconds >= policy.stableSeconds) {
        tighteningStableSeconds = stableSeconds;
        observeStable(false, s.timeSeconds);
        phase = Stopping;
        return phase;
      }
    } else if (phase == Stopping) {
      if (!atDepth || s.clampForceN < policy.minimumClampN) return fail("Fastening clamp lost after drive stop");
      observeStable(atRest && s.driveStopped == true && completionReady, s.timeSeconds);
      if (stableSeconds >= policy.stableSeconds) {
        retainedClampN = s.clampForceN;
        phase = Complete;
      }
      return phase;
    }
    return phase;
  }
}
