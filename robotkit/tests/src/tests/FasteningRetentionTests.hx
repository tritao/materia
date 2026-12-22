package tests;

import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningPhase;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import robotkit.manipulation.FasteningRetentionEvidence;
import std.Int64;

/** Synthetic evidence-boundary checks; these do not qualify physical withdrawal. */
class FasteningRetentionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:Void->Void):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, "Invalid withdrawal evidence was accepted");
  }

  static function accepted(timeout:Float = 10):FasteningEvidence {
    var policy = new FasteningPolicy({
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
    var result = new FasteningEvidence(policy, "screw", Actuator, "simulation");
    for (i in 0...100) {
      var s:FasteningAcquisition = {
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

  static function sample(base:FasteningEvidence, index:Int):FasteningRetentionAcquisition {
    var all = base.snapshot(), a = FasteningEvidence.copy(all[all.length - 1]);
    a.sequence = Int64.toStr(Int64.parseString(a.sequence) + Int64.ofInt(index));
    a.observation.timeSeconds += index * 0.005;
    a.receivedAt = a.observation.timeSeconds;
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
    var base = accepted(), retained = new FasteningRetentionEvidence(base, "driver", 0.02);
    for (i in 1...80) {
      var s = sample(base, i);
      if (i <= 25) s.withdrawal.socketReleased = false;
      if (i == 40) s.withdrawal.clearanceM = 0.019;
      retained.observe(s);
      if (i < 60) check(retained.phase != Complete, "Withdrawal cannot credit attached or interrupted-clearance time");
      if (retained.phase == Complete) break;
    }
    check(retained.phase == Complete && base.phase == Complete,
      "Withdrawal needs its own fresh stable interval without changing accepted drive evidence");
    var trace = retained.snapshot(), changed = retained.snapshot();
    changed[0].withdrawal.clearanceM = 999;
    changed[0].acquisition.observation.clampForceN = 0;
    check(retained.snapshot()[0].withdrawal.clearanceM == 0.021
      && retained.snapshot()[0].acquisition.observation.clampForceN == 20,
      "Withdrawal snapshots must detach both tool and screw observations");
    check(FasteningRetentionEvidence.replay(base, "driver", 0.02, trace).phase == Complete,
      "Withdrawal live and replay gates must agree");
    var trailing = retained.snapshot();
    trailing.push(sample(base, 90));
    rejects(() -> {
      var ignored = FasteningRetentionEvidence.replay(base, "driver", 0.02, trailing);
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
      var gate = new FasteningRetentionEvidence(base, "driver", 0.02), s = sample(base, 1);
      switch fault {
        case "gap": s = sample(base, 10);
        case "sequence": s.acquisition.sequence = base.snapshot()[base.snapshot().length - 1].sequence;
        case "domain": s.acquisition.domain = "physical";
        case "provenance": s.acquisition.torqueSource = MeasuredSpindle;
        case "receipt": s.acquisition.receivedAt += 0.1;
        case "clock":
          s.acquisition.observation.sourceClock = "other";
          s.acquisition.receivedClock = "other";
          s.withdrawal.sourceClock = "other";
        case "tool": s.withdrawal.toolId = "other";
        case "identity":
          s.acquisition.observation.fastenerId = "other";
          s.withdrawal.fastenerId = "other";
        case "frame": s.withdrawal.timeSeconds += 0.001;
        case "tool-sequence": s.withdrawal.sequence = "123";
        case "nonfinite": s.withdrawal.clearanceM = Math.NaN;
        case "clamp": s.acquisition.observation.clampForceN = 0;
        case "overclamp": s.acquisition.observation.clampForceN = 101;
        case "redrive": s.acquisition.observation.driveStopped = false;
        case "depth": s.acquisition.observation.advanceM = 0.0012;
        case "rebase":
          s.acquisition.observation.advanceM = 0;
          s.acquisition.observation.angleRad = 0;
        case "reversal": s.acquisition.observation.angleRad -= 0.2;
      }
      check(gate.observe(s) == Failed && gate.observe(sample(base, 2)) == Failed,
        'Withdrawal must latch refusal for $fault');
    }
    var pending = new FasteningEvidence(new FasteningPolicy({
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
      var ignored = new FasteningRetentionEvidence(pending, "driver", 0.02);
    });
    rejects(() -> {
      var ignored = new FasteningRetentionEvidence(base, "driver", 0);
    });
    var short = accepted(0.3), deadline = new FasteningRetentionEvidence(short, "driver", 0.02);
    for (i in 1...30) {
      deadline.observe(sample(short, i));
      if (deadline.phase == Failed) break;
    }
    check(deadline.phase == Failed, "Withdrawal must preserve the original operation deadline");
    println("Fastening withdrawal: continuous provenance, measured release/clearance, retained geometry/clamp, zero drive and replay checks passed.");
  }
}
