package buildingkit;

import archkit.Plan;
import archkit.ServiceReview;
import buildingkit.BuildingMillwork.BuildingMillworkReport;
import cabinetrykit.CabinetMepAudit.CabinetMepIssue;
import cabinetrykit.CabinetMepAudit.MepIssueSeverity;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import framingkit.authoring.FramingAuthoring;

/** The questions to ask after every change to a house. All answers come from the house file, never from an export. */
class HouseCheck {
  /** What has to be put right. */
  public final problems:Array<String> = [];
  /** Cabinetry-vs-MEP coordination findings from `BuildingMillwork.analyze`. */
  public final millworkIssues:Array<CabinetMepIssue> = [];
  /** Full pure-data millwork analysis snapshot for this building. */
  public private(set) var millwork:BuildingMillworkReport = BuildingMillwork.empty();
  final lines:Array<String> = [];
  /** The headline of each section, for one line per house. */
  final headline:Array<String> = [];

  /** Costs are compared with `before` when it is given. */
  public static function read(plan:Plan, ?before:Plan):Result<HouseCheck, String> {
    final check = HouseCheck();
    try check.clashes(plan);
    check.millworkAudit(plan);
    check.steel(plan);
    try check.rules(plan);
    try check.cost(plan, before);
    return Ok(check);
  }

  function new() {}

  function clashes(plan:Plan):Result<Void, String> {
    final found = try ServiceReview.clashes(plan, plan.framing ?? FramingAuthoring.extension());
    section("Clashes", found.length == 0 ? "none" : '${found.length}');
    headline.push('${found.length} clashes');
    for (c in found) {
      problem(c.segment == 0 ? 'Box ${c.run} reaches ${c.overlap} mm into ${c.other}'
        : 'Run ${c.run}, segment ${c.segment}, reaches ${c.overlap} mm into ${c.other}');
    }
    return Ok();
  }

  function millworkAudit(plan:Plan):Void {
    final report = BuildingMillwork.analyze(plan);
    millwork = report;
    if (!report.hasMillwork()) return;
    final errors = report.mepErrorCount();
    final warnings = report.mepWarningCount();
    final detail = if (errors == 0 && warnings == 0) {
      '${report.units.length} units, ${report.sheetCount()} sheets, 0 MEP issues';
    } else {
      '${report.units.length} units, $errors MEP errors, $warnings warnings';
    };
    section("Millwork", detail);
    headline.push('$errors millwork MEP errors');
    for (issue in report.mepIssues) {
      millworkIssues.push(issue);
      if (issue.severity == MepIssueSeverity.Error) {
        problem('Millwork MEP [${issue.code}]: ${issue.message}');
      } else {
        lines.push('  Warning [${issue.code}]: ${issue.message}');
      }
    }
  }

  function steel(plan:Plan):Void {
    final audit = framingkit.ConnectionAudit(framingkit.ResolvedFraming(plan.building));
    section("Steel", audit.summary());
    headline.push('${audit.errors} steel errors');
    for (f in audit.findings) {
      if (f.severity == "error")
        problem('${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}');
    }
  }

  function rules(plan:Plan):Result<Void, String> {
    final results = try RuleResult.all(plan);
    final met = results.count(r -> r.status == RuleStatus.Pass);
    section("Portuguese rules", '$met of ${results.length} met');
    headline.push('${results.count(r -> r.status == RuleStatus.Fail)} rules broken');
    for (r in results) {
      final text = '${r.rule}, ${r.subject}: ${r.found}, required ${r.required} (${r.law.title}, ${r.article})';
      if (r.status == RuleStatus.Fail) problem(text);
      else if (r.status == RuleStatus.Review) lines.push("  To decide: " + text);
    }
    return Ok();
  }

  function cost(plan:Plan, before:Null<Plan>):Result<Void, String> {
    final now = try BuildingBudget.compute(plan);
    final old = before == null ? now : try BuildingBudget.compute(before);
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

  function problem(text:String):Void {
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
