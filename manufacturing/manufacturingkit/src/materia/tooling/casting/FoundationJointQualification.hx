package materia.tooling.casting;

import materia.tooling.ToolingValidation;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.casting.FoundationJointAnalysis;
import materia.tooling.ToolingValidation.ToolingReadiness;

/** Source intent and recomputed nominal checks are separate from joint process
 * evidence. No material name or cure-reference string alone releases a joint.
 */
class FoundationJointQualification {
  public static function missingSource(input:CastingToolingInput):Null<ToolingValidation> {
    final missing:Array<String> = [];
    final context = input.interfaceContext;
    for (insert in input.inserts) {
      if (insert.role == materia.casting.InsertSpec.InsertRole.ColumnMount) {
        var found = false;
        if (context != null) {
          final bindings = context.inserts.filter(binding -> binding.id == insert.id);
          if (bindings.length
            == 1) {
            for (instance in context.foundationJoints) {
              for (seat in instance.joint.seats) {
                if (seat.lower.member
                  == bindings[0].member || seat.upper.member == bindings[0].member) {
                  found = true;
                }
              }
            }
          }
        }
        if (!found) missing.push(insert.id);
      }
    }
    if (missing.length == 0) return null;
    std.Comparison.sort(missing);
    return ToolingReadiness.pending("tooling.foundation-joint.source",
      missing,
      "Declare the assembly foundation joint for these source mounting interfaces, including gap, jacks, anchor holes and cure-before-final-torque: "
      + missing.join(", "));
  }
  public static function analyze(input:CastingToolingInput,
      processes:Array<CastingMoldPlan.FoundationJointProcess>):Array<ToolingValidation> {
    final context = input.interfaceContext;
    final result:Array<ToolingValidation> = [];
    for (process in processes) {
      if (context == null || context.foundationJoints.count(j -> j.id
        == process.jointId) != 1) {
        throw "Unknown source foundation joint process: " + process.jointId;
      }
    }
    if (context == null) return result;
    for (instance in context.foundationJoints) {
      final prefix = "tooling.foundation-joint."
        + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(instance.id)).toHex();
      final ids = [input.id];
      for (finding in FoundationJointAnalysis.check(context.jointSources, instance.joint)) {
        final status = finding.passed ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail;
        result.push({
          rule: prefix + "." + finding.code + "." + finding.subject,
          affectedIds: ids.copy(),
          status: status,
          severity: finding.passed ? ToolingSeverity.Info : ToolingSeverity.Error,
          message: instance.id + ": " + finding.message,
          evidence: []
        });
      }
      result.push({
        rule: prefix + ".contact-and-restraint",
        affectedIds: ids.copy(),
        status: ToolingCheckStatus.Unsupported,
        severity: ToolingSeverity.Error,
        message: instance.id
          + ": finite joint contact, jack restraint and the complete anchor/grout stack are not geometrically qualified.",
        evidence: []
      });
      final choices = processes.filter(process -> process.jointId == instance.id);
      result.push(ToolingReadiness.pending(prefix + ".process",
        ids,
        instance.id + ": " + (choices.length
        == 0 ? "Declare the joint compound and bind its cure-before-final-torque evidence to the actual joint."
        : "Joint process references are recorded; qualify the compound, cure and final torque against the actual joint geometry.")));
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }
  public static function source(input:CastingToolingInput):Array<ToolingValidation> {
    final result = analyze(input, []);
    final missing = missingSource(input);
    if (missing != null) result.push(missing);
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }
  public static function validate(input:CastingToolingInput,
      processes:Array<CastingMoldPlan.FoundationJointProcess>,
      actual:Array<ToolingValidation>):Void {
    final expected = analyze(input, processes);
    final missing = missingSource(input);
    if (missing != null) expected.push(missing);
    expected.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    final stored = actual.filter(check -> check.rule.startsWith("tooling.foundation-joint."));
    stored.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    if (materia.tooling.ToolingCodec.canonical(expected) != materia.tooling.ToolingCodec.canonical(stored)) {
      throw "Foundation joint validation differs from source and process choices";
    }
  }
}
