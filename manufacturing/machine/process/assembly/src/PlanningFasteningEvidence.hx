package materia.machine.process.assembly;

import materia.process.screwdriving.ScrewdrivingRunner.TighteningResult;
import materia.project.CanonicalJson;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewDefinition.TighteningSettings;
import materia.robot.tool.ScrewdriverContract;

typedef PlanningFasteningPolicy = {
  var fastening:String;
  var member:String;
  var program:TighteningSettings;
  var maximumSeconds:Float;
};

/**
 * Controller/process result plus the executed attachment observation. This is
 * planning evidence, never a clamp-force or hardware-stop acquisition trace.
 */
typedef PlanningFasteningReceipt = {
  var fastener:String;
  var programSha256:String;
  var result:TighteningResult;
  var startedAt:Float;
  var finishedAt:Float;
  var socketReleased:Bool;
  var attachedTo:String;
  var generation:Int;
};

class PlanningFasteningEvidence {
  public static function validatePolicy(policy:PlanningFasteningPolicy):Void {
    if (policy == null || !named(policy.fastening) || !named(policy.member)
      || !Math.isFinite(policy.maximumSeconds) || policy.maximumSeconds <= 0) {
      throw "Planning fastening needs an identified connection/member and bounded duration";
    }
    SceneScrewDefinition.validateProgram(policy.program);
  }

  static function named(value:Null<String>):Bool
    return value != null && value.trim() != "" && value != "unspecified";

  public static function programHash(program:TighteningSettings):String
    return CanonicalJson.digest(SceneScrewDefinition.copyProgram(program));

  public static function validate(fastener:String,
      policy:PlanningFasteningPolicy,
      receipt:Null<PlanningFasteningReceipt>,
      generation:Int):Void {
    validatePolicy(policy);
    if (receipt == null || receipt.result == null || receipt.fastener != fastener
      || receipt.result.fastening != policy.fastening || receipt.programSha256 != programHash(policy.program)
      || receipt.generation != generation || receipt.attachedTo != policy.member || receipt.socketReleased != true) {
      throw "Planning fastening result, program, generation or released attachment does not match its recipe";
    }
    final result = receipt.result;
    final p = policy.program;
    for (v in [result.torqueNm, result.angle, receipt.startedAt, receipt.finishedAt]) {
      if (!Math.isFinite(v)) throw "Planning fastening result and times must be finite";
    }
    if (receipt.startedAt < 0 || receipt.finishedAt <= receipt.startedAt
      || receipt.finishedAt - receipt.startedAt > policy.maximumSeconds
      || result.outcome != ScrewdriverContract.OK || result.angle < p.minimumAngle
      || result.angle > p.maximumRunDownAngle + p.maximumAngle
      || Math.abs(result.torqueNm - p.targetTorque) > 1e-9 * Math.max(1, p.targetTorque)) {
      throw "Planning fastening process refused its outcome, torque/angle or duration";
    }
    // Angle is the shared runner's unwrapped cycle angle. The bound above is
    // total rundown + final travel; final-angle acceptance belongs to the
    // fingerprinted program's shared process model, not a second model here.
  }

  public static function copy(receipt:PlanningFasteningReceipt):PlanningFasteningReceipt {
    final r = receipt.result;
    return {
      fastener: receipt.fastener,
      programSha256: receipt.programSha256,
      result: {
        fastening: r.fastening,
        torqueNm: r.torqueNm,
        angle: r.angle,
        outcome: r.outcome,
        diagnostic: r.diagnostic
      },
      startedAt: receipt.startedAt,
      finishedAt: receipt.finishedAt,
      socketReleased: receipt.socketReleased,
      attachedTo: receipt.attachedTo,
      generation: receipt.generation
    };
  }
}
