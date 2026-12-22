import processkit.screwdriving.ScrewStartBinding;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningPolicy;

/** Boundary checks for measured drive-start travel binding. */
class ScrewStartBindingTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:Void->Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }

  static function nominalPolicy():FasteningPolicy return new FasteningPolicy({
    pitchM: 0.001,
    advanceM: 0.01,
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

  static function firstAcquisition():FasteningAcquisition return {
    domain: "simulation",
    sequence: "1",
    receivedClock: "test",
    receivedAt: 0.005,
    torqueSource: MeasuredSpindle,
    observation: {
      sourceClock: "test",
      fastenerId: "reference-screw",
      timeSeconds: 0.004,
      present: true,
      driveStopped: false,
      angleRad: 0,
      advanceM: 0,
      angularSpeedRadps: 0,
      axialSpeedMps: 0,
      torqueNm: 0,
      clampForceN: 0
    }
  };

  static function nominalStart():ScrewStartObservation return {
    fastenerId: "reference-screw",
    sourceClock: "test",
    timeSeconds: 0.004,
    sequence: "1",
    axisMember: [0, 0, -1],
    entryHeadMember: [0, 0, 0.01],
    seatHeadMember: [0, 0, 0],
    startHeadMember: [0.0001, 0, 0.0098]
  };

  public static function run():Void {
    var policy = nominalPolicy();
    var first = firstAcquisition();
    var start = nominalStart();
    var bound = ScrewStartBinding.policy(policy, 0.0005, start, first);
    check(Math.abs(bound.advanceM - 0.0098) < 1e-12,
      "Start binding adjusts remaining travel by the measured axial start offset");
    check(bound.targetTorqueNm == policy.targetTorqueNm && bound.minimumClampN == policy.minimumClampN
      && bound.maximumClampN == policy.maximumClampN && bound.depthToleranceM == policy.depthToleranceM
      && bound.leadToleranceM == policy.leadToleranceM,
      "Start binding cannot weaken authored force, torque or geometry limits");

    var copied = ScrewStartBinding.copy(start);
    copied.startHeadMember[2] = 999;
    check(start.startHeadMember[2] == 0.0098, "Start binding copy must detach geometry arrays");

    var wrongId = ScrewStartBinding.copy(start);
    wrongId.fastenerId = "reference-joint";
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongId, first),
      "Start binding rejects mismatched fastener identity");

    var wrongClock = ScrewStartBinding.copy(start);
    wrongClock.sourceClock = "other";
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongClock, first),
      "Start binding rejects mismatched source clock");

    var wrongSequence = ScrewStartBinding.copy(start);
    wrongSequence.sequence = "2";
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongSequence, first),
      "Start binding rejects mismatched acquisition sequence");

    var wrongSeat = ScrewStartBinding.copy(start);
    wrongSeat.seatHeadMember[2] += 0.001;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongSeat, first),
      "Start binding rejects altered entry/seat travel");

    var farAxial = ScrewStartBinding.copy(start);
    farAxial.startHeadMember[2] += 0.001;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, farAxial, first),
      "Start binding rejects axial offset outside lead-in");

    var farRadial = ScrewStartBinding.copy(start);
    farRadial.startHeadMember[0] = 0.0006;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, farRadial, first),
      "Start binding rejects radial offset outside lead-in");

    var badAxis = ScrewStartBinding.copy(start);
    badAxis.axisMember = [0, 0, -2];
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, badAxis, first),
      "Start binding rejects non-unit thread axis");

    var movedFirst = firstAcquisition();
    movedFirst.observation.angleRad = 0.01;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, start, movedFirst),
      "Start binding rejects a first acquisition that already advanced or rotated");

    rejects(() -> ScrewStartBinding.policy(policy, 0, start, first),
      "Start binding requires a positive lead-in bound");

    println("Screw start binding: travel adjustment, detached copies and invalid start refusals passed.");
  }
}
