import archkit.HousingMeasures;
import archkit.Plan;
import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import framingkit.ConnectionAudit;
import framingkit.ConnectionPattern.Bore;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ManufacturingAudit;
import framingkit.ManufacturingAudit.ShopPart;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.SteelFraming.CutMember;
import std.test.Expect;

function specimen(id:String, length:Float, station:Float, flip:Bool = false, axis:Float = 1):ShopPart {
  final component = new WallComponent(id, "Stud", 0, 0, 41, length, 90, new WallSection(1.5, 8, false, flip));
  final member = new CutMember(component, "C90S41", length, "stud", 0, flip);
  final op = new MachiningOperation(ConnectionHole, station, diameter: 5.1, bore: new Bore(id, 0, 0, axis, 0));
  return new ShopPart("ground", "east",
    new MemberSchedule(member, [op, new MachiningOperation(Chamfer, 0, length: 10)]));
}

@:test function familiesKeepHandAndBoreDirection():Void {
  final a = specimen("a", 1200, 45);
  final b = specimen("b", 1200.0000000001, 45);
  b.entry.operations.reverse();
  final audit = new ManufacturingAudit([a, b, specimen("c", 1200, 45, true), specimen("d", 1200, 45, false, -1)]);
  Expect.equal(audit.families.length, 3);
  Expect.equal(audit.families[0].parts.length, 2);
  Expect.equal(audit.options.length, 0);
  Expect.equal(audit.blanks.get(audit.families[0].blank) ?? 0, 4);
  Expect.equal(b.entry.operations[0].kind, Chamfer);
}

@:test function comparisonsRespectBothLimitsAndDoNotChain():Void {
  final parts = [specimen("a", 1200, 40), specimen("b", 1210, 50), specimen("c", 1220, 60),
    specimen("d", 1200, 65)];
  final audit = new ManufacturingAudit(parts, 10);
  Expect.equal(audit.options.length, 1);
  Expect.equal(audit.options[0].lengthChange(), -10.0);
  Expect.equal(audit.options[0].shift, 10.0);
  Expect.that(audit.options[0].stockChangeKg() < 0);
  Expect.equal(new ManufacturingAudit(parts, 9).options.length, 0);
  parts.reverse();
  Expect.equal(new ManufacturingAudit(parts, 10).comparisons(), audit.comparisons());
}

@:test function blockingAndClipsHaveStockMass():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../examples/wall-blocking.hxon")).unwrap().building);
  final audit = ManufacturingAudit.resolve(frame);
  for (role in ["blocking", "block-clip"])
    Expect.that(audit.families.exists(f -> f.parts[0].entry.member.role == role && f.kgPerMetre > 0));
}

@:test function m2AuditAndCentredSeatTrial():Void {
  final plan = Plan.load(Embed.text("../../examples/housing-t2-m2.hxon")).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final original = SteelFraming.machiningSchedule(plan.building, frame);
  final audit = ManufacturingAudit.resolve(frame);
  final measures = HousingMeasures.read(plan).unwrap();
  Expect.equal(audit.members, 817);
  Expect.equal(audit.operations, 5780);
  Expect.that(Math.abs(audit.kg - measures.get("steel_kg")) < 1e-6);
  Expect.equal(audit.families.length, 113);
  Expect.equal(audit.families.filter(f -> f.parts.length == 1).length, 57);
  Expect.equal(audit.options.length, 2);
  Expect.equal(audit.register().split("\n").length, 819);
  final trial = new ResolvedFraming(plan.building, true);
  final comparison = ManufacturingAudit.resolve(trial);
  final check = new ConnectionAudit(trial);
  Expect.equal(check.verifiedPins, 1874);
  Expect.equal(check.errors, 0);
  Expect.equal(check.reviews, 0);
  Expect.equal(comparison.members, audit.members);
  Expect.equal(comparison.operations, audit.operations);
  Expect.equal(comparison.kg, audit.kg);
  Expect.equal(comparison.families.length, 112);
  Expect.that(comparison.families.exists(f -> f.parts[0].entry.member.role == "eave-seat" && f.parts.length == 40));
  Expect.equal(SteelFraming.machiningSchedule(plan.building, frame), original);
}
