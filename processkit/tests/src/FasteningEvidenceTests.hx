import processkit.screwdriving.ScrewFasteningEvidence;
import processkit.screwdriving.ScrewFasteningEvidence.ScrewJointAcquisition;
import processkit.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningPolicy;
import std.Int64;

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

  static function policy():FasteningPolicy return new FasteningPolicy({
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

  static function acquisition(i:Int):ScrewdriverAcquisition return {
    sequence: Int64.ofInt(i + 1),
    acquiredAt: i * 0.005,
    clockId: "test",
    values: [0, 0, 0, 1000, 0, 0, 0] // Deliberately unrelated feed stroke.
  };

  static function joint(i:Int):ScrewJointAcquisition return {
    acquiredAt: i * 0.005,
    clockId: "test",
    fastenerId: "screw",
    present: true,
    advanceM: 0,
    axialSpeedMps: 0,
    clampForceN: 0,
    driveStopped: false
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
      var evidence = new ScrewFasteningEvidence(policy(), "screw", MeasuredSpindle, "simulation");
      evidence.observe(acquisition(0), joint(0), MeasuredSpindle, {clockId: "test", receivedAt: 0});
      var a = acquisition(1);
      var j = joint(1);
      var source = MeasuredSpindle;
      var now = a.acquiredAt;
      var receiptClock = "test";
      var passedJoint:Null<ScrewJointAcquisition> = j;
      switch fault {
        case "missing-joint":
          passedJoint = null;
        case "missing-motion":
          j.advanceM = null;
        case "missing-clamp":
          j.clampForceN = null;
          a.values[5] = 1;
        case "missing-stop-ack":
          j.driveStopped = null;
        case "identity":
          j.fastenerId = "reserve-screw";
        case "stale":
          now = 0.1;
        case "future":
          now = 0;
        case "clock":
          j.clockId = "other";
        case "time":
          j.acquiredAt += 0.001;
        case "receipt-clock":
          receiptClock = "other";
        case "changed-clock":
          a.clockId = "other";
          j.clockId = "other";
          receiptClock = "other";
        case "gap":
          a.acquiredAt = 0.03;
          j.acquiredAt = 0.03;
          now = 0.03;
        case "sequence":
          a.sequence = Int64.ofInt(1);
        case "provenance":
          source = ProcessModel;
        case "nonfinite":
          j.clampForceN = Math.NaN;
        case "controller-nok":
          a.values[5] = 5;
        case "invalid-frame":
          a.values = [0];
        case "unspecified-clock":
          a.clockId = "unspecified";
          j.clockId = "unspecified";
      }
      check(evidence.observe(a, passedJoint, source, {clockId: receiptClock, receivedAt: now}) == Failed,
        fault + ": unavailable/incompatible evidence accepted");
      refusesTrace(evidence);
      var reason = evidence.failure;
      check(evidence.observe(acquisition(2), joint(2), MeasuredSpindle, {clockId: "test", receivedAt: 0.01}) == Failed
        && evidence.failure == reason,
        fault + ": refusal must latch until a new attempt");
    }

    var evidence = new ScrewFasteningEvidence(policy(), "screw", MeasuredSpindle, "simulation");
    refusesTrace(evidence);
    evidence.observe(acquisition(0), joint(0), MeasuredSpindle, {clockId: "test", receivedAt: 0.001});
    for (i in 1...630) {
      var a = acquisition(i);
      var j = joint(i);
      var angle = Math.min(2 * Math.PI, i * 0.01);
      a.values[1] = angle;
      a.values[2] = 2;
      j.advanceM = angle * 0.001 / (2 * Math.PI);
      j.axialSpeedMps = 0.001 / Math.PI;
      check(evidence.observe(a, j, MeasuredSpindle, {clockId: "test", receivedAt: a.acquiredAt + 0.001}) != Failed,
        "Valid rundown refused");
    }
    var i = 630;
    var stopObserved = false;
    var stoppingSamples = 0;
    while (evidence.phase != Complete && i < 750) {
      var a = acquisition(i);
      var j = joint(i);
      a.values[0] = 0.1;
      a.values[1] = 2 * Math.PI;
      // No OK flag is needed to establish the independently measured sequence.
      j.advanceM = 0.001;
      j.clampForceN = 20;
      if (evidence.phase == Stopping) stoppingSamples++;
      // A stationary but still-driven spindle cannot earn retained acceptance.
      // Hold that state longer than the complete settling interval, then supply
      // the owner's applied-zero acknowledgement and observe a fresh interval.
      j.driveStopped = stoppingSamples > 25;
      evidence.observe(a, j, MeasuredSpindle, {clockId: "test", receivedAt: a.acquiredAt + 0.001});
      if (stoppingSamples > 0 && stoppingSamples <= 25)
        check(evidence.phase == Stopping, "Measured rest was substituted for applied-zero drive acknowledgement");
      if (evidence.phase == Stopping) stopObserved = true;
      i++;
    }
    check(stopObserved && evidence.phase == Complete, "Valid synchronized tightening/retention refused");
    var replay = FasteningEvidence.replay(policy(), "screw", MeasuredSpindle, "simulation", evidence.snapshot());
    check(replay.phase == Complete, "The shared recipe replay boundary disagrees with live acceptance");
    var modelPhysicalRejected = false;
    try new FasteningEvidence(policy(), "screw", ProcessModel,
      "physical") catch (_:Exception) modelPhysicalRejected = true;
    check(modelPhysicalRejected, "A physical policy must not accept process-model torque");
    var accepted = evidence.acceptedObservations();
    accepted[0].fastenerId = "edited";
    check(evidence.acceptedObservations()[0].fastenerId == "screw", "Accepted recipe observations must be detached");
    var snapshot = evidence.snapshot();
    check(snapshot[0].receivedAt == 0.001 && snapshot[0].observation.timeSeconds == 0,
      "Live receipt time must remain distinct from acquisition time");
    snapshot[0].observation.fastenerId = "edited";
    snapshot[0].receivedAt = 100;
    check(evidence.snapshot()[0].observation.fastenerId == "screw" && evidence.snapshot()[0].receivedAt == 0.001,
      "Evidence snapshots must be detached");
    var changed = evidence.snapshot();
    changed.pop();
    check(evidence.snapshot().length == snapshot.length, "Consumers must not edit retained evidence");
    println("Fastening evidence: synchronized acquisition, relative motion, provenance, missing channels, faults and retained clamp passed.");
  }
}
