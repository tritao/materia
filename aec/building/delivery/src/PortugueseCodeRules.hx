package materia.building.delivery;

import materia.arch.Plan;
import materia.building.BuildingRules.BuildingCodeRuleSet;
import materia.building.BuildingRules.BuildingRuleResult;
import materia.building.BuildingRules.BuildingRuleStatus;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;

/** The Portuguese rules of `materia.codes.pt` as a building's code rule set. */
class PortugueseCodeRules implements BuildingCodeRuleSet {
  public function new() {}

  public function id():String return "codes-pt";

  public function title():String return "Portuguese rules";

  public function evaluate(plan:Plan):Result<Array<BuildingRuleResult>, String> {
    final results = try RuleResult.all(plan);
    return Ok([for (r in results) BuildingRuleResult(r.rule, r.subject, r.found, r.required, r.law.title, r.article,
      statusOf(r.status))]);
  }

  static function statusOf(status:RuleStatus):BuildingRuleStatus
    return switch status {
      case Pass: BuildingRuleStatus.Pass;
      case Fail: BuildingRuleStatus.Fail;
      case Review: BuildingRuleStatus.Review;
    };
}
