import archkit.Plan;
import archkit.ServiceReview;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
final change = Embed.text("../../examples/housing-t3.hxon");

function house(source:String):Plan return Plan.load(DocumentVariant.compose(change, source).unwrap()).unwrap();

function problems(plan:Plan):String {
  final found = [for (c in ServiceReview.clashes(plan).unwrap()) '${c.run} into ${c.other}'];
  for (r in RuleResult.all(plan).unwrap()) if (r.status == RuleStatus.Fail) found.push('${r.rule}: ${r.subject}');
  return found.join("; ");
}

@:test function threeBedroomHouseIsComplete():Void {
  final plan = house(base);
  Expect.equal(plan.label, "Casa Pátio T3");
  Expect.equal([for (s in plan.levels[0].spaces) if (s.use == "bedroom" || s.use == "bath") s.label].join(", "),
    "Bedroom 1, Bathroom, Bedroom 2, Bedroom 3, WC");
  Expect.equal(problems(plan), "");
  final frame = new framingkit.ResolvedFraming(plan.building);
  Expect.that(!new framingkit.ConnectionAudit(frame).findings.exists(f -> f.severity == "error"));
  for (s in plan.binding.value.sheet) Expect.equal(Sheets.compose(plan, s.header.id ?? "").unwrap().problem(), "");
}

@:test function addedRoomsFollowTheSharedOnes():Void {
  final deeper = Plan.load(base).unwrap().setLength("a2", "depth", 4500).unwrap().binding.document.source;
  final wider = Plan.load(deeper).unwrap().setLength("a2", "width", 3900).unwrap().binding.document.source;
  final plan = house(wider);
  final wc = plan.levels[0].spaces.find(s -> s.id == "a8") ?? throw new Exception("Missing WC");
  Expect.equal(wc.depth, 3000);
  final bedroom = plan.levels[0].spaces.find(s -> s.id == "a7") ?? throw new Exception("Missing bedroom 3");
  Expect.equal(bedroom.x, 8550);
  Expect.equal(problems(plan), "");
}
