import materia.arch.Plan;
import materia.arch.ServiceReview;
import materia.building.delivery.BuildingCli;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.framing.ConnectionAudit;
import materia.framing.PurlinRoof;
import materia.framing.ResolvedFraming;
import materia.framing.ShopPanels.LorryLimits;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function openVariant(name:String):Plan {
  HouseFiles.ensureVirtualFs();
  return BuildingCli.loadHouse('../examples/$name').unwrap();
}

function problems(plan:Plan):String {
  final found = [for (c in ServiceReview.clashes(plan).unwrap()) '${c.run} into ${c.other}'];
  for (r in RuleResult.all(plan).unwrap()) {
    if (r.status == RuleStatus.Fail) found.push('${r.rule}: ${r.subject}');
  }
  return found.join("; ");
}

@:test function threeBedroomHouseIsComplete():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-t3.hxon", extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(plan.label, "Casa Pátio T3");
  Expect.equal([for (s in plan.levels[0].spaces) if (s.use == "bedroom" || s.use == "bath") s.label].join(", "),
    "Bedroom 3, Bedroom 1, Bathroom, WC, Bedroom 2");
  Expect.equal(problems(plan), "");
  final frame = ResolvedFraming(plan.building);
  Expect.that(!ConnectionAudit(frame).findings.exists(f -> f.severity == "error"));
}

@:test function addedRoomsFollowTheSharedOnes():Void {
  HouseFiles.ensureVirtualFs();
  final t3 = FramingPipeline.loadFile("../examples/housing-t3.hxon", extensions: MepAuthoring.extensions()).unwrap();
  final deeper = t3.setLength("a2", "depth", 4500).unwrap();
  final plan = deeper.setLength("a2", "width", 3900).unwrap();
  final wc = plan.levels[0].spaces.find(s -> s.id == "a8") ?? throw Exception("Missing WC");
  Expect.equal(wc.depth, 3000);
  final bedroom = plan.levels[0].spaces.find(s -> s.id == "a7") ?? throw Exception("Missing bedroom 3");
  Expect.equal(bedroom.x, 8550);
  Expect.equal(problems(plan), "");
}

@:test function threeBedroomWorkshopPanelsFitLorryWithNoClashes():Void {
  final plan = openVariant("housing-t3-panels.hxon");
  Expect.equal(plan.label, "Casa Pátio T3 · Workshop wall panels");
  Expect.equal(problems(plan), "");
  final frame = ResolvedFraming(plan.building);
  Expect.equal(ConnectionAudit(frame).errors, 0);
  final panels = ShopPanel.all(frame).unwrap();
  final lorry = LorryLimits();
  Expect.equal(panels.length, 29);
  Expect.that(!panels.exists(p -> lorry.carry(p.length, p.height, p.thickness) == "OVERSIZE"));
}

@:test function threeBedroomZRoofAndWorkshopCombineCleanly():Void {
  for (file in ["housing-t3-z-roof.hxon", "housing-t3-workshop.hxon"]) {
    final plan = openVariant(file);
    Expect.equal(problems(plan), "");
    final frame = ResolvedFraming(plan.building);
    Expect.equal(ConnectionAudit(frame).errors, 0);
    final steel = PurlinRoof.resolve(plan.building)[0];
    Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
    Expect.equal(steel.parts.count(p -> p.role == "girder"), 3);
    Expect.that(steel.parts.exists(p -> p.role == "girder" && p.section.profile == "IPE200"));
    Expect.equal(steel.parts.count(p -> p.role == "purlin"), 9);
    Expect.equal(steel.parts.count(p -> p.role == "post"), 9);
    Expect.equal(steel.parts.count(p -> p.role == "carrier"), 14);
  }
}
