package tests;

import materia.robot.manipulation.FasteningAcceptance;
import materia.robot.manipulation.FasteningMonitor;
import materia.robot.manipulation.FasteningObservation;
import materia.robot.manipulation.FasteningPhase;
import materia.robot.manipulation.FasteningPolicy;
import materia.robot.manipulation.FasteningPolicy.FasteningConfig;

private typedef FasteningObservationPatch = {
  ?sourceClock:String,
  ?fastenerId:String,
  ?angleRad:Float,
  ?advanceM:Float,
  ?angularSpeedRadps:Float,
  ?axialSpeedMps:Float,
  ?torqueNm:Float,
  ?clampForceN:Float
}

/** Observer boundary tests using synthetic observations; separate from physics. */
class FasteningMonitorTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function config():FasteningConfig return {
    pitchM: 0.001,
    advanceM: 0.001,
    depthToleranceM: 0.0001,
    leadToleranceM: 0.0001,
    driveSpeedRadps: 2,
    targetTorqueNm: 0.1,
    torqueToleranceNm: 0.01,
    maximumTorqueNm: 0.2,
    maximumRundownTorqueNm: 0.05,
    minimumClampN: 5,
    maximumClampN: 100,
    stableSeconds: 0.1,
    timeoutSeconds: 10,
    maximumSampleAgeSeconds: 0.02,
    restAngularSpeedRadps: 0.01,
    restAxialSpeedMps: 0.00001,
    reverseToleranceRad: 0.1
  };

  static function sample(t:Float):FasteningObservation return {
    sourceClock: "test",
    fastenerId: "test-screw",
    timeSeconds: t,
    present: true,
    driveStopped: false,
    angleRad: 0,
    advanceM: 0,
    angularSpeedRadps: 0,
    axialSpeedMps: 0,
    torqueNm: 0,
    clampForceN: 0
  };

  static function withConfig(c:FasteningConfig, ?pitchM:Float, ?maximumTorqueNm:Float, ?minimumClampN:Float,
      ?maximumSampleAgeSeconds:Float):FasteningConfig return {
        pitchM: pitchM ?? c.pitchM,
        advanceM: c.advanceM,
        depthToleranceM: c.depthToleranceM,
        leadToleranceM: c.leadToleranceM,
        driveSpeedRadps: c.driveSpeedRadps,
        targetTorqueNm: c.targetTorqueNm,
        torqueToleranceNm: c.torqueToleranceNm,
        maximumTorqueNm: maximumTorqueNm ?? c.maximumTorqueNm,
        maximumRundownTorqueNm: c.maximumRundownTorqueNm,
        minimumClampN: minimumClampN ?? c.minimumClampN,
        maximumClampN: c.maximumClampN,
        stableSeconds: c.stableSeconds,
        timeoutSeconds: c.timeoutSeconds,
        maximumSampleAgeSeconds: maximumSampleAgeSeconds ?? c.maximumSampleAgeSeconds,
        restAngularSpeedRadps: c.restAngularSpeedRadps,
        restAxialSpeedMps: c.restAxialSpeedMps,
        reverseToleranceRad: c.reverseToleranceRad
      };

  static function withObs(s:FasteningObservation, patch:FasteningObservationPatch):FasteningObservation return {
    sourceClock: patch.sourceClock ?? s.sourceClock,
    fastenerId: patch.fastenerId ?? s.fastenerId,
    timeSeconds: s.timeSeconds,
    present: s.present,
    driveStopped: s.driveStopped,
    angleRad: patch.angleRad ?? s.angleRad,
    advanceM: patch.advanceM ?? s.advanceM,
    angularSpeedRadps: patch.angularSpeedRadps ?? s.angularSpeedRadps,
    axialSpeedMps: patch.axialSpeedMps ?? s.axialSpeedMps,
    torqueNm: patch.torqueNm ?? s.torqueNm,
    clampForceN: patch.clampForceN ?? s.clampForceN
  };

  public static function run():Void {
    for (fault in [
      "stale",
      "future",
      "duplicate",
      "gap",
      "clock",
      "identity",
      "reverse",
      "nonfinite",
      "overclamp",
      "cancel"
    ]) {
      final monitor = FasteningAcceptance(FasteningPolicy(config()), "test-screw");
      monitor.observe(sample(0), 0);
      var s = sample(0.005);
      switch fault {
        case "stale": monitor.observe(s, 0.1);
        case "future": monitor.observe(s, 0);
        case "duplicate": monitor.observe(sample(0), 0);
        case "gap": monitor.observe(sample(0.03), 0.03);
        case "clock":
          s = withObs(s, {sourceClock: "other"});
          monitor.observe(s, s.timeSeconds);
        case "identity":
          s = withObs(s, {fastenerId: "other-screw"});
          monitor.observe(s, s.timeSeconds);
        case "reverse":
          s = withObs(s, {angleRad: -0.2});
          monitor.observe(s, s.timeSeconds);
        case "nonfinite":
          s = withObs(s, {torqueNm: Math.NaN});
          monitor.observe(s, s.timeSeconds);
        case "overclamp":
          s = withObs(s, {clampForceN: 101});
          monitor.observe(s, s.timeSeconds);
        case "cancel": monitor.cancel();
      }
      check(monitor.phase == Failed && monitor.observe(sample(0.01), 0.01) == Failed,
        fault + ": invalid observations must latch refusal and prevent completion");
    }
    for (fault in ["pitch", "band", "clamp", "clock"]) {
      var c = config();
      switch fault {
        case "pitch": c = withConfig(c, Math.NaN);
        case "band": c = withConfig(c, null, 0.1);
        case "clamp": c = withConfig(c, null, null, 101);
        case "clock": c = withConfig(c, null, null, null, 0.2);
      }
      var refused = false;
      try FasteningPolicy(c) catch (_:Exception) refused = true;
      check(refused, "Invalid fastening policy accepted: " + fault);
    }
    // A continuous tightening interval starts at the first qualifying sample;
    // the interval before that sample cannot contribute observed stable time.
    final monitor = FasteningAcceptance(FasteningPolicy(config()), "test-screw");
    var t = 0.0;
    monitor.observe(sample(t), t);
    for (i in 1...630) {
      t += 0.005;
      final angle = Math.min(2 * Math.PI, i * 0.01);
      final s = withObs(sample(t), {
        angleRad: angle,
        advanceM: angle * 0.001 / (2 * Math.PI),
        angularSpeedRadps: 2,
        axialSpeedMps: 0.001 / Math.PI
      });
      monitor.observe(s, t);
    }
    function tightened(time:Float):FasteningObservation
      return withObs(sample(time), {angleRad: 2 * Math.PI, advanceM: 0.001, torqueNm: 0.1, clampForceN: 20});
    t += 0.005;
    monitor.observe(tightened(t), t);
    check(monitor.stableSeconds == 0, "An unobserved interval was credited to tightening");
    for (_ in 0...15) {
      t += 0.005;
      monitor.observe(tightened(t), t);
    }
    final interrupted = withObs(tightened(t + 0.005), {torqueNm: 0.08});
    t += 0.005;
    monitor.observe(interrupted, t);
    check(monitor.stableSeconds == 0 && monitor.phase == Tightening, "Out-of-band torque retained old stable evidence");
    for (_ in 0...20) {
      t += 0.005;
      monitor.observe(tightened(t), t);
    }
    check(monitor.phase == Tightening, "Incomplete continuous tightening accepted");
    for (_ in 0...5) {
      t += 0.005;
      monitor.observe(tightened(t), t);
    }
    check(monitor.phase == Stopping, "A stable tightening interval failed to request drive stop");
    t += 0.005;
    final lost = withObs(tightened(t), {clampForceN: 0});
    check(monitor.observe(lost, t) == Failed && monitor.phase == Failed, "Loss of clamp after stopping was accepted");
    final adapter = FasteningMonitor(FasteningPolicy(config()), "test-screw");
    check(adapter.update(sample(0), 0) == 2, "The fixture adapter lost its bounded drive request");
    adapter.cancel();
    check(adapter.update(sample(0.005), 0.005) == 0, "The fixture adapter must stop after refusal");
    println("Fastening acceptance: clock, policy, continuous settling, retained clamp and terminal-state checks passed.");
  }
}
