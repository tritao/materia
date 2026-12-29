import materia.process.screwdriving.ScrewFasteningEvidence;
import materia.process.screwdriving.ScrewFasteningEvidence.ScrewJointAcquisition;
import materia.process.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningPolicy;
import std.Int64;

private typedef JointOverrides = {
  ?clockId:String,
  ?acquiredAt:Float,
  ?fastenerId:String,
  ?advanceM:Float,
  ?axialSpeedMps:Float,
  ?clampForceN:Float,
  ?driveStopped:Bool,
  ?clearAdvance:Bool,
  ?clearClamp:Bool,
  ?clearStop:Bool
}

/** Synthetic boundary checks, not hardware or physical joint qualification. */
class FasteningEvidenceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function refusesTrace(evidence:ScrewFasteningEvidence):Void {
    var refused = false;
    try evidence.acceptedObservations() catch (_:Exception) refused = true;
    check(refused, "Incomplete or failed evidence must not produce accepted recipe observations");
  }

  static function policy():FasteningPolicy return FasteningPolicy({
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
  });

  static function acquisition(i:Int, ?clockId:String, ?acquiredAt:Float, ?sequence:Int64,
      ?values:Array<Float>):ScrewdriverAcquisition return {
        sequence: sequence ?? Int64.ofInt(i + 1),
        acquiredAt: acquiredAt ?? i * 0.005,
        clockId: clockId ?? "test",
        values: values ?? [0, 0, 0, 1000, 0, 0, 0] // Deliberately unrelated feed stroke.
      };

  static function joint(i:Int, ?overrides:JointOverrides):ScrewJointAcquisition return {
    acquiredAt: overrides?.acquiredAt ?? i * 0.005,
    clockId: overrides?.clockId ?? "test",
    fastenerId: overrides?.fastenerId ?? "screw",
    present: true,
    advanceM: (overrides?.clearAdvance ?? false) ? null : (overrides?.advanceM ?? 0.0),
    axialSpeedMps: overrides?.axialSpeedMps ?? 0.0,
    clampForceN: (overrides?.clearClamp ?? false) ? null : (overrides?.clampForceN ?? 0.0),
    driveStopped: (overrides?.clearStop ?? false) ? null : (overrides?.driveStopped ?? false)
  };

  public static function run():Void {
    for (fault in [
      "missing-joint",
      "missing-motion",
      "missing-clamp",
      "missing-stop-ack",
      "identity",
      "stale",
      "future",
      "clock",
      "time",
      "receipt-clock",
      "changed-clock",
      "gap",
      "sequence",
      "provenance",
      "nonfinite",
      "controller-nok",
      "invalid-frame",
      "unspecified-clock"
    ]) {
      final evidence = ScrewFasteningEvidence(policy(), "screw", MeasuredSpindle, "simulation");
      evidence.observe(acquisition(0), joint(0), MeasuredSpindle, {clockId: "test", receivedAt: 0});
      var a = acquisition(1);
      final j = joint(1);
      var source = MeasuredSpindle;
      var now = a.acquiredAt;
      var receiptClock = "test";
      var passedJoint:Null<ScrewJointAcquisition> = j;
      switch fault {
        case "missing-joint":
          passedJoint = null;
        case "missing-motion":
          passedJoint = joint(1, {clearAdvance: true});
        case "missing-clamp":
          passedJoint = joint(1, {clearClamp: true});
          a.values[5] = 1;
        case "missing-stop-ack":
          passedJoint = joint(1, {clearStop: true});
        case "identity":
          passedJoint = joint(1, {fastenerId: "reserve-screw"});
        case "stale":
          now = 0.1;
        case "future":
          now = 0;
        case "clock":
          passedJoint = joint(1, {clockId: "other"});
        case "time":
          passedJoint = joint(1, {acquiredAt: j.acquiredAt + 0.001});
        case "receipt-clock":
          receiptClock = "other";
        case "changed-clock":
          a = acquisition(1, clockId: "other");
          passedJoint = joint(1, {clockId: "other"});
          receiptClock = "other";
        case "gap":
          a = acquisition(1, acquiredAt: 0.03);
          passedJoint = joint(1, {acquiredAt: 0.03});
          now = 0.03;
        case "sequence":
          a = acquisition(1, sequence: Int64.ofInt(1));
        case "provenance":
          source = ProcessModel;
        case "nonfinite":
          passedJoint = joint(1, {clampForceN: Math.NaN});
        case "controller-nok":
          a.values[5] = 5;
        case "invalid-frame":
          a = acquisition(1, values: [0]);
        case "unspecified-clock":
          a = acquisition(1, clockId: "unspecified");
          passedJoint = joint(1, {clockId: "unspecified"});
      }
      check(evidence.observe(a, passedJoint, source, {clockId: receiptClock, receivedAt: now}) == Failed,
        fault + ": unavailable/incompatible evidence accepted");
      refusesTrace(evidence);
      final reason = evidence.failure;
      check(evidence.observe(acquisition(2), joint(2), MeasuredSpindle, {clockId: "test", receivedAt: 0.01}) == Failed
        && evidence.failure == reason,
        fault + ": refusal must latch until a new attempt");
    }

    final evidence = ScrewFasteningEvidence(policy(), "screw", MeasuredSpindle, "simulation");
    refusesTrace(evidence);
    evidence.observe(acquisition(0), joint(0), MeasuredSpindle, {clockId: "test", receivedAt: 0.001});
    for (i in 1...630) {
      final a = acquisition(i);
      final angle = Math.min(2 * Math.PI, i * 0.01);
      a.values[1] = angle;
      a.values[2] = 2;
      final j = joint(i, {advanceM: angle * 0.001 / (2 * Math.PI), axialSpeedMps: 0.001 / Math.PI});
      check(evidence.observe(a, j, MeasuredSpindle, {clockId: "test", receivedAt: a.acquiredAt + 0.001}) != Failed,
        "Valid rundown refused");
    }
    var i = 630;
    var stopObserved = false;
    var stoppingSamples = 0;
    while (evidence.phase != Complete && i < 750) {
      final a = acquisition(i);
      a.values[0] = 0.1;
      a.values[1] = 2 * Math.PI;
      if (evidence.phase == Stopping) stoppingSamples++;
      // A stationary but still-driven spindle cannot earn retained acceptance.
      // Hold that state longer than the complete settling interval, then supply
      // the owner's applied-zero acknowledgement and observe a fresh interval.
      // No OK flag is needed to establish the independently measured sequence.
      final j = joint(i, {advanceM: 0.001, clampForceN: 20, driveStopped: stoppingSamples > 25});
      evidence.observe(a, j, MeasuredSpindle, {clockId: "test", receivedAt: a.acquiredAt + 0.001});
      if (stoppingSamples > 0 && stoppingSamples <= 25)
        check(evidence.phase == Stopping, "Measured rest was substituted for applied-zero drive acknowledgement");
      if (evidence.phase == Stopping) stopObserved = true;
      i++;
    }
    check(stopObserved && evidence.phase == Complete, "Valid synchronized tightening/retention refused");
    final replay = FasteningEvidence.replay(policy(), "screw", MeasuredSpindle, "simulation", evidence.snapshot());
    check(replay.phase == Complete, "The shared recipe replay boundary disagrees with live acceptance");
    var modelPhysicalRejected = false;
    try FasteningEvidence(policy(), "screw", ProcessModel,
      "physical") catch (_:Exception) modelPhysicalRejected = true;
    check(modelPhysicalRejected, "A physical policy must not accept process-model torque");
    final accepted = evidence.acceptedObservations();
    accepted[0] = {
      sourceClock: accepted[0].sourceClock,
      fastenerId: "edited",
      timeSeconds: accepted[0].timeSeconds,
      present: accepted[0].present,
      driveStopped: accepted[0].driveStopped,
      angleRad: accepted[0].angleRad,
      advanceM: accepted[0].advanceM,
      angularSpeedRadps: accepted[0].angularSpeedRadps,
      axialSpeedMps: accepted[0].axialSpeedMps,
      torqueNm: accepted[0].torqueNm,
      clampForceN: accepted[0].clampForceN
    };
    check(evidence.acceptedObservations()[0].fastenerId == "screw", "Accepted recipe observations must be detached");
    final snapshot = evidence.snapshot();
    check(snapshot[0].receivedAt == 0.001 && snapshot[0].observation.timeSeconds == 0,
      "Live receipt time must remain distinct from acquisition time");
    snapshot[0] = {
      domain: snapshot[0].domain,
      sequence: snapshot[0].sequence,
      receivedClock: snapshot[0].receivedClock,
      receivedAt: 100,
      torqueSource: snapshot[0].torqueSource,
      observation: accepted[0]
    };
    check(evidence.snapshot()[0].observation.fastenerId == "screw" && evidence.snapshot()[0].receivedAt == 0.001,
      "Evidence snapshots must be detached");
    final changed = evidence.snapshot();
    changed.pop();
    check(evidence.snapshot().length == snapshot.length, "Consumers must not edit retained evidence");
    println("Fastening evidence: synchronized acquisition, relative motion, provenance, missing channels, faults and retained clamp passed.");
  }
}
