package materia.building;

import materia.building.BuildingMillwork.BuildingMillworkReport;
import materia.cabinetry.CabinetMepAudit.CabinetMepIssue;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.codes.pt.Rule.RuleResult;
import materia.framing.ConnectionAudit.AuditFinding;

enum IssueSeverity implements Equatable {
  Error;
  Warning;
}

/** A finding of the steel or millwork audits, as a report lists it. */
struct BuildingIssue {
  public final severity:IssueSeverity;
  public final text:String;
  /** The ids it is about, the most specific first. */
  public final subjects:Array<String>;
}

enum RuleOutcome implements Equatable {
  Passed;
  Review;
  Failed;
}

/** A building code rule's result, as a report lists it. */
struct BuildingRule {
  public final rule:String;
  public final subject:String;
  public final outcome:RuleOutcome;
  public final text:String;
}

/** The audit and rule findings of a building, in the terms of a report rather than of the audits that made them. */
class BuildingReportView {
  public static function steelFindings(state:BuildingState):Array<BuildingIssue>
    return [for (finding in state.steelFindings) steelIssue(finding)];

  public static function millworkIssues(report:BuildingMillworkReport):Array<BuildingIssue>
    return [for (issue in report.mepIssues) millworkIssue(issue)];

  public static function rules(state:BuildingState):Array<BuildingRule>
    return [for (result in state.ruleResults) rule(result)];

  public static function steelIssue(f:AuditFinding):BuildingIssue
    return BuildingIssue(f.severity == "error" ? Error : Warning,
      '${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}', [f.host, f.member, f.connection]);

  public static function millworkIssue(issue:CabinetMepIssue):BuildingIssue {
    final severity:IssueSeverity = issue.severity == MepIssueSeverity.Error ? Error : Warning;
    final tag = severity == IssueSeverity.Error ? "Error" : "Warn";
    return BuildingIssue(severity, '[$tag] ${issue.code}: ${issue.message}', [issue.serviceId, issue.unitId]);
  }

  public static function rule(r:RuleResult):BuildingRule {
    final outcome:RuleOutcome = switch r.status {
      case Pass: Passed;
      case Fail: Failed;
      case Review: Review;
    };
    final tag = outcome == RuleOutcome.Failed ? "Fail" : "Review";
    return BuildingRule(r.rule, r.subject, outcome, '[$tag] ${r.rule}, ${r.subject}: ${r.found} (req. ${r.required})');
  }
}
