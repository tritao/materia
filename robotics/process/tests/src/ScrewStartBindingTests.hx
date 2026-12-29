import materia.process.screwdriving.ScrewStartBinding;
import materia.process.screwdriving.ScrewStartBinding.ScrewStartObservation;
import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningPolicy;

/** Boundary checks for measured drive-start travel binding. */
class ScrewStartBindingTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }

  static function nominalPolicy():FasteningPolicy return FasteningPolicy({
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
    final policy = nominalPolicy();
    final first = firstAcquisition();
    final start = nominalStart();
    final bound = ScrewStartBinding.policy(policy, 0.0005, start, first);
    check(Math.abs(bound.advanceM - 0.0098) < 1e-12,
      "Start binding adjusts remaining travel by the measured axial start offset");
    check(bound.targetTorqueNm == policy.targetTorqueNm && bound.minimumClampN == policy.minimumClampN
      && bound.maximumClampN == policy.maximumClampN && bound.depthToleranceM == policy.depthToleranceM
      && bound.leadToleranceM == policy.leadToleranceM,
      "Start binding cannot weaken authored force, torque or geometry limits");

    final copied = ScrewStartBinding.copy(start);
    copied.startHeadMember[2] = 999;
    check(start.startHeadMember[2] == 0.0098, "Start binding copy must detach geometry arrays");

    final wrongIdBase = ScrewStartBinding.copy(start);
    final wrongId:ScrewStartObservation = {
      fastenerId: "reference-joint",
      sourceClock: wrongIdBase.sourceClock,
      timeSeconds: wrongIdBase.timeSeconds,
      sequence: wrongIdBase.sequence,
      axisMember: wrongIdBase.axisMember,
      entryHeadMember: wrongIdBase.entryHeadMember,
      seatHeadMember: wrongIdBase.seatHeadMember,
      startHeadMember: wrongIdBase.startHeadMember
    };
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongId, first),
      "Start binding rejects mismatched fastener identity");

    final wrongClockBase = ScrewStartBinding.copy(start);
    final wrongClock:ScrewStartObservation = {
      fastenerId: wrongClockBase.fastenerId,
      sourceClock: "other",
      timeSeconds: wrongClockBase.timeSeconds,
      sequence: wrongClockBase.sequence,
      axisMember: wrongClockBase.axisMember,
      entryHeadMember: wrongClockBase.entryHeadMember,
      seatHeadMember: wrongClockBase.seatHeadMember,
      startHeadMember: wrongClockBase.startHeadMember
    };
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongClock, first),
      "Start binding rejects mismatched source clock");

    final wrongSeqBase = ScrewStartBinding.copy(start);
    final wrongSequence:ScrewStartObservation = {
      fastenerId: wrongSeqBase.fastenerId,
      sourceClock: wrongSeqBase.sourceClock,
      timeSeconds: wrongSeqBase.timeSeconds,
      sequence: "2",
      axisMember: wrongSeqBase.axisMember,
      entryHeadMember: wrongSeqBase.entryHeadMember,
      seatHeadMember: wrongSeqBase.seatHeadMember,
      startHeadMember: wrongSeqBase.startHeadMember
    };
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongSequence, first),
      "Start binding rejects mismatched acquisition sequence");

    final wrongSeat = ScrewStartBinding.copy(start);
    wrongSeat.seatHeadMember[2] += 0.001;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, wrongSeat, first),
      "Start binding rejects altered entry/seat travel");

    final farAxial = ScrewStartBinding.copy(start);
    farAxial.startHeadMember[2] += 0.001;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, farAxial, first),
      "Start binding rejects axial offset outside lead-in");

    final farRadial = ScrewStartBinding.copy(start);
    farRadial.startHeadMember[0] = 0.0006;
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, farRadial, first),
      "Start binding rejects radial offset outside lead-in");

    final badAxisBase = ScrewStartBinding.copy(start);
    final badAxis:ScrewStartObservation = {
      fastenerId: badAxisBase.fastenerId,
      sourceClock: badAxisBase.sourceClock,
      timeSeconds: badAxisBase.timeSeconds,
      sequence: badAxisBase.sequence,
      axisMember: [0, 0, -2],
      entryHeadMember: badAxisBase.entryHeadMember,
      seatHeadMember: badAxisBase.seatHeadMember,
      startHeadMember: badAxisBase.startHeadMember
    };
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, badAxis, first),
      "Start binding rejects non-unit thread axis");

    final firstBase = firstAcquisition();
    final obs = firstBase.observation;
    final movedFirst:FasteningAcquisition = {
      domain: firstBase.domain,
      sequence: firstBase.sequence,
      receivedClock: firstBase.receivedClock,
      receivedAt: firstBase.receivedAt,
      torqueSource: firstBase.torqueSource,
      observation: {
        sourceClock: obs.sourceClock,
        fastenerId: obs.fastenerId,
        timeSeconds: obs.timeSeconds,
        present: obs.present,
        driveStopped: obs.driveStopped,
        angleRad: 0.01,
        advanceM: obs.advanceM,
        angularSpeedRadps: obs.angularSpeedRadps,
        axialSpeedMps: obs.axialSpeedMps,
        torqueNm: obs.torqueNm,
        clampForceN: obs.clampForceN
      }
    };
    rejects(() -> ScrewStartBinding.policy(policy, 0.0005, start, movedFirst),
      "Start binding rejects a first acquisition that already advanced or rotated");

    rejects(() -> ScrewStartBinding.policy(policy, 0, start, first),
      "Start binding requires a positive lead-in bound");

    println("Screw start binding: travel adjustment, detached copies and invalid start refusals passed.");
  }
}
