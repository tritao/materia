import archkit.Plan;
import archkit.ServiceReview;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import framingkit.ConnectionAudit;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import framingkit.ShopPanels.LorryLimits;
import framingkit.ShopPanels.ShopPanel;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
final change = Embed.text("../../examples/housing-t3.hxon");

function house(source:String):Plan return FramingPipeline.load(DocumentVariant.compose(change,
  source).unwrap()).unwrap();

function openVariant(name:String):Plan {
  final files = [
    "housing-t2-m3.hxon" => base,
    "housing-t3.hxon" => change,
    "housing-panels.hxon" => Embed.text("../../examples/housing-panels.hxon"),
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "housing-t3-panels.hxon" => Embed.text("../../examples/housing-t3-panels.hxon"),
    "housing-t3-z-roof.hxon" => Embed.text("../../examples/housing-t3-z-roof.hxon"),
    "housing-t3-workshop.hxon" => Embed.text("../../examples/housing-t3-workshop.hxon")
  ];
  final composed = DocumentVariant.load(name, path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception('Missing variant $name');
  return FramingPipeline.load(composed.source).unwrap();
}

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
  final frame = new ResolvedFraming(plan.building);
  Expect.that(!new ConnectionAudit(frame).findings.exists(f -> f.severity == "error"));
  for (s in plan.binding.value.sheet) Expect.equal(Sheets.compose(plan, s.header.id ?? "").unwrap().problem(), "");
}

@:test function addedRoomsFollowTheSharedOnes():Void {
  final deeper = FramingPipeline.load(base).unwrap().setLength("a2", "depth", 4500).unwrap().binding.document.source;
  final wider = FramingPipeline.load(deeper).unwrap().setLength("a2", "width", 3900).unwrap().binding.document.source;
  final plan = house(wider);
  final wc = plan.levels[0].spaces.find(s -> s.id == "a8") ?? throw new Exception("Missing WC");
  Expect.equal(wc.depth, 3000);
  final bedroom = plan.levels[0].spaces.find(s -> s.id == "a7") ?? throw new Exception("Missing bedroom 3");
  Expect.equal(bedroom.x, 8550);
  Expect.equal(problems(plan), "");
}

@:test function threeBedroomWorkshopPanelsFitLorryWithNoClashes():Void {
  final plan = openVariant("housing-t3-panels.hxon");
  Expect.equal(plan.label, "Casa Pátio T3 · Workshop wall panels");
  Expect.equal(problems(plan), "");
  final frame = new ResolvedFraming(plan.building);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  final panels = ShopPanel.all(frame).unwrap();
  final lorry = new LorryLimits();
  Expect.equal(panels.length, 29);
  Expect.that(!panels.exists(p -> lorry.carry(p.length, p.height, p.thickness) == "OVERSIZE"));
}

@:test function threeBedroomZRoofAndWorkshopCombineCleanly():Void {
  for (file in ["housing-t3-z-roof.hxon", "housing-t3-workshop.hxon"]) {
    final plan = openVariant(file);
    Expect.equal(problems(plan), "");
    final frame = new ResolvedFraming(plan.building);
    Expect.equal(new ConnectionAudit(frame).errors, 0);
    final steel = PurlinRoof.resolve(plan.building)[0];
    Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
    Expect.equal(steel.parts.filter(p -> p.role == "girder").length, 3);
    Expect.that(steel.parts.exists(p -> p.role == "girder" && p.section.profile == "IPE200"));
    Expect.equal(steel.parts.filter(p -> p.role == "purlin").length, 9);
    Expect.equal(steel.parts.filter(p -> p.role == "post").length, 9);
    Expect.equal(steel.parts.filter(p -> p.role == "carrier").length, 14);
  }
}
