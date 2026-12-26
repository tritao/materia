import archkit.Plan;
import archkit.ServiceReview;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
final change = Embed.text("../../examples/housing-t1.hxon");

function house(source:String):Plan return FramingPipeline.load(DocumentVariant.compose(change,
  source).unwrap()).unwrap();

@:test function oneBedroomHouseIsComplete():Void {
  final plan = house(base);
  Expect.equal(plan.label, "Casa Pátio T1");
  Expect.equal([for (s in plan.levels[0].spaces) s.id].join(" "), "a1 a2 a3 a4 a5");
  Expect.equal(ServiceReview.clashes(plan).unwrap().length, 0);
  final frame = new framingkit.ResolvedFraming(plan.building);
  Expect.that(!new framingkit.ConnectionAudit(frame).findings.exists(f -> f.severity == "error"));
  Expect.that(!RuleResult.all(plan).unwrap().exists(r -> r.status == RuleStatus.Fail));
}

@:test function theTwoHousesShareTheirParts():Void {
  // One edit in the larger house reaches the smaller one.
  final deeper = house(FramingPipeline.load(base).unwrap().setLength("a1", "depth",
    4500).unwrap().binding.document.source);
  final bath = deeper.levels[0].spaces.find(s -> s.id == "a4") ?? throw new Exception("Missing bathroom");
  Expect.equal(bath.y, 6000);
  Expect.equal(ServiceReview.clashes(deeper).unwrap().length, 0);
  final thicker = house(base.replace('layer "Continuous insulation" #cb3 { face = "exterior" thickness = 80mm',
    'layer "Continuous insulation" #cb3 { face = "exterior" thickness = 100mm'));
  final wall = thicker.building.storeys[0].walls.find(w -> w.id == "b15") ?? throw new Exception("Missing hall wall");
  Expect.that(wall.assembly.layers.exists(l -> l.id == "cb3" && l.thickness == 100));
}
