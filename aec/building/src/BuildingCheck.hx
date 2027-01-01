package materia.building;

import materia.arch.Plan;
import materia.arch.ServiceReview;
import materia.building.BuildingMillworkSummary.BuildingMillworkIssue;
import materia.building.BuildingReportView.IssueSeverity;
import materia.building.BuildingRules.BuildingRuleResult;
import materia.building.BuildingRules.BuildingRuleStatus;
import materia.building.BuildingSteel.BuildingSteelReport;

/** The part of a `BuildingCheck` a finding is from. */
enum BuildingCheckSection {
  Clashes;
  Millwork;
  Steel;
  Rules;
}

/** One finding of a `BuildingCheck`. */
struct BuildingFinding {
  public final section:BuildingCheckSection;
  /** True when it has to be put right and is in `BuildingCheck.problems`, false when it is only to be looked at. */
  public final blocking:Bool;
  public final message:String;
}

/** The questions to ask after every change to a building. All answers come from the building file, never from an export. */
class BuildingCheck {
  /** What has to be put right. */
  public final problems:Array<String> = [];
  /** Every problem, and every note to look at, with the section it is from. */
  public final findings:Array<BuildingFinding> = [];
  /** Cabinetry-vs-MEP coordination findings. */
  public final millworkIssues:Array<BuildingMillworkIssue> = [];
  /** What the cabinetry comes to. */
  public private(set) var millwork:BuildingMillworkSummary = BuildingMillworkSummary.empty();
  /** The steel connection audit, null before it has run. */
  public private(set) var steelAudit:Null<BuildingSteelReport> = null;
  /** Every building code rule the model was compared with. */
  public private(set) var ruleResults:Array<BuildingRuleResult> = [];
  /** The budget at the default rates, null before it has been computed. */
  public private(set) var budget:Null<BuildingBudget> = null;
  final lines:Array<String> = [];
  /** The headline of each section, for one line per house. */
  final headline:Array<String> = [];

  /** Costs are compared with `before` when it is given. `domains` brings the framing, codes and cabinetry. */
  public static function read(plan:Plan, ?before:Plan, ?domains:BuildingDomains):Result<BuildingCheck, String> {
    final check = BuildingCheck(domains ?? BuildingDomains());
    try check.clashes(plan);
    check.millworkAudit(plan);
    check.steel(plan);
    try check.rules(plan);
    try check.cost(plan, before);
    return Ok(check);
  }

  function new(final domains:BuildingDomains) {}

  function clashes(plan:Plan):Result<Void, String> {
    final found = try ServiceReview.clashes(plan, plan.framing ?? domains.framing, plan.mep ?? domains.mep);
    section("Clashes", found.length == 0 ? "none" : '${found.length}');
    headline.push('${found.length} clashes');
    for (c in found) {
      problem(Clashes, c.segment == 0 ? 'Box ${c.run} reaches ${c.overlap} mm into ${c.other}'
        : 'Run ${c.run}, segment ${c.segment}, reaches ${c.overlap} mm into ${c.other}');
    }
    return Ok();
  }

  function millworkAudit(plan:Plan):Void {
    final contributor = domains.millwork;
    if (contributor == null) return;
    final report = contributor.summarize(plan);
    millwork = report;
    if (!report.hasMillwork()) return;
    final errors = report.mepErrorCount();
    final warnings = report.mepWarningCount();
    final detail = if (errors == 0 && warnings == 0) {
      '${report.unitCount} units, ${report.sheetCount} sheets, 0 MEP issues';
    } else {
      '${report.unitCount} units, $errors MEP errors, $warnings warnings';
    };
    section("Millwork", detail);
    headline.push('$errors millwork MEP errors');
    for (issue in report.issues) {
      millworkIssues.push(issue);
      if (issue.severity == IssueSeverity.Error) {
        problem(Millwork, 'Millwork MEP [${issue.code}]: ${issue.message}');
      } else {
        note(Millwork, 'Warning [${issue.code}]: ${issue.message}');
      }
    }
  }

  function steel(plan:Plan):Void {
    final contributor = domains.steel;
    if (contributor == null) return;
    final audit = contributor.audit(plan.building);
    steelAudit = audit;
    section("Steel", audit.summary);
    headline.push('${audit.errors} steel errors');
    for (f in audit.findings) {
      if (f.severity == "error")
        problem(Steel, '${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}');
    }
  }

  function rules(plan:Plan):Result<Void, String> {
    var broken = 0;
    for (set in domains.rules) {
      final results = try set.evaluate(plan);
      ruleResults = ruleResults.concat(results);
      final met = results.count(r -> r.status == BuildingRuleStatus.Pass);
      section(set.title(), '$met of ${results.length} met');
      broken += results.count(r -> r.status == BuildingRuleStatus.Fail);
      for (r in results) {
        final text = '${r.rule}, ${r.subject}: ${r.found}, required ${r.required} (${r.lawTitle}, ${r.article})';
        if (r.status == BuildingRuleStatus.Fail) problem(Rules, text);
        else if (r.status == BuildingRuleStatus.Review) note(Rules, "To decide: " + text);
      }
    }
    if (domains.rules.length > 0) headline.push('$broken rules broken');
    return Ok();
  }

  function cost(plan:Plan, before:Null<Plan>):Result<Void, String> {
    final now = try BuildingBudget.compute(plan, domains:);
    budget = now;
    final old = before == null ? now : try BuildingBudget.compute(before, domains:);
    final delta = now.grandTotalIncVat - old.grandTotalIncVat;
    final budgetText = euros(now.grandTotalIncVat) + (before == null ? "" : ' (${signed(delta)})');
    final nowRates = now.rateSheet;
    if (nowRates != null) {
      final refRates = old.rateSheet ?? nowRates;
      function total(key:String):String
        return euros(nowRates.get(key)) + (before == null ? "" : ' (${signed(nowRates.get(key) - refRates.get(key))})');
      section("Cost with VAT",
        '${total("self_house")} when the team assembles the frame, ${total("hired_house")} with a hired crew '
        + '($budgetText BuildingBudget, ${now.account.unresolved().length} unresolved)');
      headline.push('${euros(nowRates.get("self_house"))} team, ${euros(nowRates.get("hired_house"))} hired');
      // Groups 02 and 03 are the two ways to assemble the frame. Later groups are fees and equipment outside the house total.
      final counted = ["01", "02", "03", "04", "05", "06", "07", "08"];
      for (line in nowRates.prices.rows) {
        final lineDelta = line.amount(nowRates.measures) - line.amount(refRates.measures);
        if (Math.abs(lineDelta) >= 0.5 && counted.contains(line.group))
          lines.push('  ${signed(lineDelta)}  ${line.label}');
      }
    } else {
      section("Cost with VAT", '$budgetText (BuildingBudget, ${now.account.unresolved().length} unresolved)');
      headline.push('$budgetText budget');
    }
    return Ok();
  }

  /** One line for the house, then what has to be put right. */
  public function brief(name:String):String
    return ['${problems.length == 0 ? "ok" : "PROBLEM"}  $name: ${headline.join(", ")}']
      .concat([for (p in problems) '  $p'])
      .join("\n");

  function section(name:String, result:String):Void lines.push('$name: $result');

  function note(section:BuildingCheckSection, text:String):Void {
    findings.push(BuildingFinding(section, false, text));
    lines.push("  " + text);
  }

  function problem(section:BuildingCheckSection, text:String):Void {
    findings.push(BuildingFinding(section, true, text));
    problems.push(text);
    lines.push("  PROBLEM: " + text);
  }

  static function euros(value:Float):String return '€${Math.round(value)}';
  static function signed(value:Float):String return (value < 0 ? "-" : "+") + euros(Math.abs(value));

  public function report():String {
    final end = switch problems.length {
      case 0: "No problems found.";
      case 1: "1 problem.";
      case n: '$n problems.';
    };
    return lines.concat([end]).join("\n");
  }
}
