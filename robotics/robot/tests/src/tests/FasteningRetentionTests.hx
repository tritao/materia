package tests;

import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningPhase;
import materia.robot.manipulation.FasteningPolicy;
import materia.robot.manipulation.FasteningRetentionEvidence;
import materia.robot.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import std.Int64;

private typedef FasteningObservationPatch = {
  ?sourceClock:String,
  ?fastenerId:String,
  ?timeSeconds:Float,
  ?driveStopped:Bool,
  ?angleRad:Float,
  ?advanceM:Float,
  ?clampForceN:Float
}

private typedef FasteningWithdrawalPatch = {
  ?sourceClock:String,
  ?timeSeconds:Float,
  ?sequence:String,
  ?fastenerId:String,
  ?toolId:String,
  ?socketReleased:Bool,
  ?clearanceM:Float
}

/** Synthetic evidence-boundary checks; these do not qualify physical withdrawal. */
class FasteningRetentionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, "Invalid withdrawal evidence was accepted");
  }

  static function accepted(timeout:Float = 10):FasteningEvidence {
    final policy = FasteningPolicy({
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
      timeoutSeconds: timeout,
      maximumSampleAgeSeconds: 0.02,
      restAngularSpeedRadps: 0.01,
      restAxialSpeedMps: 0.00001,
      reverseToleranceRad: 0.1
    });
    final result = FasteningEvidence(policy, "screw", Actuator, "simulation");
    for (i in 0...100) {
      final s:FasteningAcquisition = {
        domain: "simulation",
        sequence: Int64.toStr(Int64.parseString("9007199254740993") + Int64.ofInt(i)),
        receivedClock: "clock",
        receivedAt: i * 0.005,
        torqueSource: Actuator,
        observation: {
          sourceClock: "clock",
          timeSeconds: i * 0.005,
          fastenerId: "screw",
          present: true,
          driveStopped: i >= 30,
          angleRad: i == 0 ? 0 : 2 * Math.PI,
          advanceM: i == 0 ? 0 : 0.001,
          angularSpeedRadps: 0,
          axialSpeedMps: 0,
          torqueNm: i < 30 ? 0.1 : 0,
          clampForceN: i == 0 ? 0 : 20
        }
      };
      result.observe(s);
      if (result.phase == Complete) break;
    }
    check(result.phase == Complete, "Withdrawal fixture must first acquire accepted tightening and stop");
    return result;
  }

  static function withObs(o:materia.robot.manipulation.FasteningObservation,
      patch:FasteningObservationPatch):materia.robot.manipulation.FasteningObservation return {
        sourceClock: patch.sourceClock ?? o.sourceClock,
        fastenerId: patch.fastenerId ?? o.fastenerId,
        timeSeconds: patch.timeSeconds ?? o.timeSeconds,
        present: o.present,
        driveStopped: patch.driveStopped ?? o.driveStopped,
        angleRad: patch.angleRad ?? o.angleRad,
        advanceM: patch.advanceM ?? o.advanceM,
        angularSpeedRadps: o.angularSpeedRadps,
        axialSpeedMps: o.axialSpeedMps,
        torqueNm: o.torqueNm,
        clampForceN: patch.clampForceN ?? o.clampForceN
      };

  static function withAcq(a:FasteningAcquisition, ?sequence:String,
      ?domain:String, ?torqueSource:materia.robot.manipulation.FasteningEvidence.FasteningTorqueSource,
      ?receivedAt:Float, ?receivedClock:String,
      ?observation:materia.robot.manipulation.FasteningObservation):FasteningAcquisition return {
        domain: domain ?? a.domain,
        torqueSource: torqueSource ?? a.torqueSource,
        sequence: sequence ?? a.sequence,
        receivedClock: receivedClock ?? a.receivedClock,
        receivedAt: receivedAt ?? a.receivedAt,
        observation: observation ?? a.observation
      };

  static function withWithdrawal(w:materia.robot.manipulation.FasteningRetentionEvidence.FasteningWithdrawalObservation,
      patch:FasteningWithdrawalPatch):materia.robot
    .manipulation.FasteningRetentionEvidence.FasteningWithdrawalObservation return {
      sourceClock: patch.sourceClock ?? w.sourceClock,
      timeSeconds: patch.timeSeconds ?? w.timeSeconds,
      sequence: patch.sequence ?? w.sequence,
      fastenerId: patch.fastenerId ?? w.fastenerId,
      toolId: patch.toolId ?? w.toolId,
      socketReleased: patch.socketReleased ?? w.socketReleased,
      clearanceM: patch.clearanceM ?? w.clearanceM
    };

  static function sample(base:FasteningEvidence, index:Int):FasteningRetentionAcquisition {
    final all = base.snapshot();
    final last = FasteningEvidence.copy(all[all.length - 1]);
    final nextTime = last.observation.timeSeconds + index * 0.005;
    final a = withAcq(last, Int64.toStr(Int64.parseString(last.sequence) + Int64.ofInt(index)), null, null, nextTime,
      null, withObs(last.observation, {timeSeconds: nextTime}));
    return {
      acquisition: a,
      withdrawal: {
        sourceClock: a.observation.sourceClock,
        timeSeconds: a.observation.timeSeconds,
        sequence: a.sequence,
        fastenerId: "screw",
        toolId: "driver",
        socketReleased: true,
        clearanceM: 0.021
      }
    };
  }

  public static function run():Void {
    final base = accepted();
    final retained = FasteningRetentionEvidence(base, "driver", 0.02);
    for (i in 1...80) {
      var s = sample(base, i);
      if (i <= 25) {
        s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {socketReleased: false})
        };
      }
      if (i == 40) {
        s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {clearanceM: 0.019})
        };
      }
      retained.observe(s);
      if (i < 60) check(retained.phase != Complete, "Withdrawal cannot credit attached or interrupted-clearance time");
      if (retained.phase == Complete) break;
    }
    check(retained.phase == Complete && base.phase == Complete,
      "Withdrawal needs its own fresh stable interval without changing accepted drive evidence");
    final trace = retained.snapshot();
    final changed = retained.snapshot();
    changed[0] = {
      acquisition: withAcq(changed[0].acquisition, null, null, null, null, null,
        withObs(changed[0].acquisition.observation, {clampForceN: 0})),
      withdrawal: withWithdrawal(changed[0].withdrawal, {clearanceM: 999})
    };
    check(retained.snapshot()[0].withdrawal.clearanceM == 0.021
      && retained.snapshot()[0].acquisition.observation.clampForceN == 20,
      "Withdrawal snapshots must detach both tool and screw observations");
    check(FasteningRetentionEvidence.replay(base, "driver", 0.02, trace).phase == Complete,
      "Withdrawal live and replay gates must agree");
    final trailing = retained.snapshot();
    trailing.push(sample(base, 90));
    rejects(() -> {
      FasteningRetentionEvidence.replay(base, "driver", 0.02, trailing);
    });
    for (fault in [
      "gap",
      "sequence",
      "domain",
      "provenance",
      "receipt",
      "clock",
      "tool",
      "identity",
      "frame",
      "tool-sequence",
      "nonfinite",
      "clamp",
      "overclamp",
      "redrive",
      "depth",
      "rebase",
      "reversal"
    ]) {
      final gate = FasteningRetentionEvidence(base, "driver", 0.02);
      var s = sample(base, 1);
      switch fault {
        case "gap": s = sample(base, 10);
        case "sequence": s = {
          acquisition: withAcq(s.acquisition, base.snapshot()[base.snapshot().length - 1].sequence),
          withdrawal: s.withdrawal
        };
        case "domain": s = {acquisition: withAcq(s.acquisition, null, "physical"), withdrawal: s.withdrawal};
        case "provenance": s = {
          acquisition: withAcq(s.acquisition, null, null, MeasuredSpindle),
          withdrawal: s.withdrawal
        };
        case "receipt": s = {
          acquisition: withAcq(s.acquisition, null, null, null, s.acquisition.receivedAt + 0.1),
          withdrawal: s.withdrawal
        };
        case "clock": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, "other",
            withObs(s.acquisition.observation, {sourceClock: "other"})),
          withdrawal: withWithdrawal(s.withdrawal, {sourceClock: "other"})
        };
        case "tool": s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {toolId: "other"})
        };
        case "identity": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {fastenerId: "other"})),
          withdrawal: withWithdrawal(s.withdrawal, {fastenerId: "other"})
        };
        case "frame": s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {timeSeconds: s.withdrawal.timeSeconds + 0.001})
        };
        case "tool-sequence": s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {sequence: "123"})
        };
        case "nonfinite": s = {
          acquisition: s.acquisition,
          withdrawal: withWithdrawal(s.withdrawal, {clearanceM: Math.NaN})
        };
        case "clamp": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {clampForceN: 0})),
          withdrawal: s.withdrawal
        };
        case "overclamp": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {clampForceN: 101})),
          withdrawal: s.withdrawal
        };
        case "redrive": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {driveStopped: false})),
          withdrawal: s.withdrawal
        };
        case "depth": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {advanceM: 0.0012})),
          withdrawal: s.withdrawal
        };
        case "rebase": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {angleRad: 0, advanceM: 0})),
          withdrawal: s.withdrawal
        };
        case "reversal": s = {
          acquisition: withAcq(s.acquisition, null, null, null, null, null,
            withObs(s.acquisition.observation, {angleRad: s.acquisition.observation.angleRad - 0.2})),
          withdrawal: s.withdrawal
        };
      }
      check(gate.observe(s) == Failed && gate.observe(sample(base, 2)) == Failed,
        'Withdrawal must latch refusal for $fault');
    }
    final pending = FasteningEvidence(FasteningPolicy({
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
    }), "screw", Actuator, "simulation");
    rejects(() -> {
      FasteningRetentionEvidence(pending, "driver", 0.02);
    });
    rejects(() -> {
      FasteningRetentionEvidence(base, "driver", 0);
    });
    final short = accepted(0.3);
    final deadline = FasteningRetentionEvidence(short, "driver", 0.02);
    for (i in 1...30) {
      deadline.observe(sample(short, i));
      if (deadline.phase == Failed) break;
    }
    check(deadline.phase == Failed, "Withdrawal must preserve the original operation deadline");
    println("Fastening withdrawal: continuous provenance, measured release/clearance, retained geometry/clamp, zero drive and replay checks passed.");
  }
}
