package deliverykit;

import archkit.Plan;
import archkit.ServiceReview;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import deliverykit.HousingCost.HousingPrices;
import framingkit.authoring.FramingAuthoring;

/** The questions to ask after every change to a house. All answers come from the house file, never from an export. */
class HouseCheck {
  /** What has to be put right. */
  public final problems:Array<String> = [];
  final lines:Array<String> = [];
  /** The headline of each section, for one line per house. */
  final headline:Array<String> = [];

  /** Costs are compared with `before` when it is given. */
  public static function read(plan:Plan, ?before:Plan):Result<HouseCheck, String> {
    final check = new HouseCheck();
    try check.clashes(plan);
    check.steel(plan);
    try check.rules(plan);
    try check.cost(plan, before);
    return Ok(check);
  }

  function new() {}

  function clashes(plan:Plan):Result<Void, String> {
    final found = try ServiceReview.clashes(plan, FramingAuthoring.extension());
    section("Clashes", found.length == 0 ? "none" : '${found.length}');
    headline.push('${found.length} clashes');
    for (c in found)
      problem(c.segment == 0 ? 'Box ${c.run} reaches ${c.overlap} mm into ${c.other}'
        : 'Run ${c.run}, segment ${c.segment}, reaches ${c.overlap} mm into ${c.other}');
    return Ok();
  }

  function steel(plan:Plan):Void {
    final audit = new framingkit.ConnectionAudit(new framingkit.ResolvedFraming(plan.building));
    section("Steel", audit.summary());
    headline.push('${audit.errors} steel errors');
    for (f in audit.findings) if (f.severity == "error")
      problem('${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}');
  }

  function rules(plan:Plan):Result<Void, String> {
    final results = try RuleResult.all(plan);
    final met = results.filter(r -> r.status == RuleStatus.Pass).length;
    section("Portuguese rules", '$met of ${results.length} met');
    headline.push('${results.filter(r -> r.status == RuleStatus.Fail).length} rules broken');
    for (r in results) {
      final text = '${r.rule}, ${r.subject}: ${r.found}, required ${r.required} (${r.law.title}, ${r.article})';
      if (r.status == RuleStatus.Fail) problem(text);
      else if (r.status == RuleStatus.Review) lines.push("  To decide: " + text);
    }
    return Ok();
  }

  function cost(plan:Plan, before:Null<Plan>):Result<Void, String> {
    final measures = HousingMeasures.read(plan);
    switch measures {
      case Err(_):
        final now = try BuildingBudget.compute(plan);
        final old = before == null ? now : try BuildingBudget.compute(before);
        final delta = now.grandTotalIncVat - old.grandTotalIncVat;
        final totalText = euros(now.grandTotalIncVat) + (before == null ? "" : ' (${signed(delta)})');
        section("Cost with VAT", '$totalText (BuildingBudget, ${now.account.unresolved().length} unresolved)');
        headline.push('$totalText budget');
        return Ok();
      case Ok(current):
        final prices = try HousingPrices.parse(HousingPrices.defaults());
        final now = new HousingCost(current, prices);
        final old = before == null ? now : new HousingCost(try HousingMeasures.read(before), prices);
        function total(key:String):String
          return euros(now.get(key)) + (before == null ? "" : ' (${signed(now.get(key) - old.get(key))})');
        section("Cost with VAT",
          '${total("self_house")} when the team assembles the frame, ${total("hired_house")} with a hired crew');
        headline.push('${euros(now.get("self_house"))} team, ${euros(now.get("hired_house"))} hired');
        // Groups 02 and 03 are the two ways to assemble the frame. Later groups are fees and equipment outside the house total.
        final counted = ["01", "02", "03", "04", "05", "06", "07", "08"];
        for (line in prices.rows) {
          final delta = line.amount(now.measures) - line.amount(old.measures);
          if (Math.abs(delta) >= 0.5 && counted.contains(line.group))
            lines.push('  ${signed(delta)}  ${line.label}');
        }
        return Ok();
    }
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
