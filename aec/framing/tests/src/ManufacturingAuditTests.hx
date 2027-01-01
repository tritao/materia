import materia.arch.Plan;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.building.delivery.HousingTakeoff;
import materia.framing.AssemblyPlan;
import materia.framing.AssemblyPlan.KitLimits;
import materia.framing.AssemblyReport;
import materia.framing.ConnectionAudit;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ManufacturingAudit;
import materia.framing.ManufacturingAudit.ShopPart;
import materia.framing.ManufacturingReport;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ProductionReport;
import materia.framing.PurlinRoof;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.SteelFraming.CutMember;
import materia.framing.SteelReconciliation;
import materia.framing.SteelReconciliation.SteelLine;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function specimen(id:String, length:Float, station:Float, flip:Bool = false, axis:Float = 1):ShopPart {
  final component = WallComponent(id, "Stud", 0, 0, 41, length, 90, WallSection(1.5, 8, false, flip));
  final member = CutMember(component, "C90S41", length, "stud", 0, flip);
  final op = MachiningOperation(ConnectionHole, station, diameter: 5.1, bore: Bore(id, 0, 0, axis, 0));
  return ShopPart("ground", "east",
    MemberSchedule(member, [op, MachiningOperation(Chamfer, 0, length: 10)]));
}

@:test function familiesKeepHandAndBoreDirection():Void {
  final a = specimen("a", 1200, 45);
  final b = specimen("b", 1200.0000000001, 45);
  b.entry.operations.reverse();
  final audit = ManufacturingAudit([a, b, specimen("c", 1200, 45, true), specimen("d", 1200, 45, false, -1)]);
  Expect.equal(audit.families.length, 3);
  Expect.equal(audit.families[0].parts.length, 2);
  Expect.equal(audit.options.length, 0);
  Expect.equal(audit.blanks.get(audit.families[0].blank) ?? 0, 4);
  Expect.equal(b.entry.operations[0].kind, Chamfer);
}

@:test function comparisonsRespectBothLimitsAndDoNotChain():Void {
  final parts = [specimen("a", 1200, 40), specimen("b", 1210, 50), specimen("c", 1220, 60),
    specimen("d", 1200, 65)];
  final audit = ManufacturingAudit(parts, 10);
  Expect.equal(audit.options.length, 1);
  Expect.equal(audit.options[0].lengthChange(), -10.0);
  Expect.equal(audit.options[0].shift, 10.0);
  Expect.that(audit.options[0].stockChangeKg() < 0);
  Expect.equal(ManufacturingAudit(parts, 9).options.length, 0);
  parts.reverse();
  Expect.equal(ManufacturingAudit(parts, 10).comparisons(), audit.comparisons());
}

@:test function blockingAndClipsHaveStockMass():Void {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-blocking.hxon"),
    extensions: MepAuthoring.extensions()).unwrap().building);
  final audit = ManufacturingAudit.resolve(frame);
  for (role in ["blocking", "block-clip"])
    Expect.that(audit.families.exists(f -> f.parts[0].entry.member.role == role && f.kgPerMetre > 0));
}

@:test function m2AuditAndCentredSeatTrial():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final frame = ResolvedFraming(plan.building);
  final original = SteelFraming.machiningSchedule(plan.building, frame);
  final audit = ManufacturingAudit.resolve(frame);
  final measures = HousingTakeoff.read(plan).unwrap();
  Expect.equal(audit.members, 817);
  Expect.equal(audit.operations, 5780);
  Expect.that(Math.abs(audit.kg - measures.get("steel_kg")) < 1e-6);
  Expect.equal(audit.families.length, 113);
  Expect.equal(audit.families.count(f -> f.parts.length == 1), 57);
  Expect.equal(audit.options.length, 2);
  Expect.equal(audit.register().split("\n").length, 819);
  final trial = ResolvedFraming(plan.building, true);
  final comparison = ManufacturingAudit.resolve(trial);
  final check = ConnectionAudit(trial);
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

function t2House(zRoof:Bool):Plan
  return HouseFiles.load(zRoof ? "housing-t2-z-roof.hxon" : "housing-t2.hxon");

@:test function roofScheduleKeepsEachRoofWithOneHeader():Void {
  final first = ResolvedFraming(t2House(true).building).purlins[0];
  final source = HouseFiles.source("housing-t2-z-roof.hxon").replace("#f9 ", "#f900 ");
  final second = ResolvedFraming(FramingPipeline.load(source,
    extensions: MepAuthoring.extensions()).unwrap().building).purlins[0];
  Expect.that(first.roof.spec.id != second.roof.spec.id);
  final rows = second.report().split("\n").slice(1).join("\n");
  Expect.equal(PurlinRoof.schedule([first, second]), first.report() + rows);
}

@:test function zRoofSteelIsCountedOnceOutsideTheShop():Void {
  final plan = t2House(true);
  final frame = ResolvedFraming(plan.building);
  final audit = ManufacturingAudit.resolve(frame);
  final all = audit.reconciliation();
  final measures = HousingTakeoff.read(plan).unwrap();
  // Shop totals keep their meaning; bought-in roof steel reconciles beside them on ManufacturingAudit.
  Expect.equal(audit.members, 217);
  Expect.equal(audit.roofMembers, 28);
  Expect.equal(audit.totalMembers(), 245);
  Expect.equal(all.pieces(SteelReconciliation.SHOP), audit.members);
  Expect.that(Math.abs(all.kg(SteelReconciliation.SHOP) - measures.get("steel_kg")) < 1e-6);
  final roof = frame.purlins[0];
  final rows = roof.report().split("\n").filter(r -> r != "");
  Expect.equal(all.pieces(SteelReconciliation.ROOF), rows.length - 1);
  Expect.equal(all.pieces(), 245);
  Expect.that(Math.abs(all.kg() - audit.kg - all.kg(SteelReconciliation.ROOF)) < 1e-6);
  Expect.that(Math.abs(audit.roofKg - all.kg(SteelReconciliation.ROOF)) < 1e-6);
  Expect.that(Math.abs(audit.totalKg() - all.kg()) < 1e-6);
  Expect.equal(audit.pieceIds().length, 245);
  function line(role:String):SteelLine
    return all.lines.find(l -> l.role == role) ?? throw Exception('Missing $role');
  for (role => want in [
    "purlin" => {pieces: 8, profile: "Z150-2.0", route: "BOUGHT_Z"},
    "girder" => {pieces: 2, profile: "IPE160", route: "BOUGHT_ROLLED"},
    "post" => {pieces: 6, profile: "IPE160", route: "BOUGHT_ROLLED"},
    "carrier" => {pieces: 12, profile: "C90S41-0.838", route: "BOUGHT_CHANNEL"}
  ]) {
    final l = line(role);
    Expect.equal(l.pieces, want.pieces);
    Expect.equal(l.profile, want.profile);
    Expect.equal((l.route:String), want.route);
  }
  Expect.that(Math.abs(line("purlin").kg - measures.get("purlin_kg")) < 1e-6);
  Expect.that(Math.abs(line("girder").kg + line("post").kg - measures.get("roof_beam_kg")) < 1e-6);
  Expect.that(Math.abs(line("carrier").mm / 1000 - measures.get("ceiling_carrier_m")) < 1e-6);
  Expect.that(Math.abs(all.kg(SteelReconciliation.ROOF) - 578.55) < 0.01);

  final assembly = AssemblyPlan(frame, KitLimits(), ProductionLimits());
  Expect.equal(assembly.production.loads[0].pieces.length, 217);
  for (text in [
    ManufacturingReport.read(frame),
    ProductionReport.read(plan.label, assembly.production),
    AssemblyReport.read(assembly)
  ]) {
    Expect.equal(text.split("## Scope · shop-cut steel only").length, 2);
    Expect.that(text.contains("leaves out 28 bought-in roof members weighing 578.55 kg"));
    Expect.that(text.contains("| **All steel** | | | | 245 |"));
  }
}

@:test function latticeRoofStaysInTheShop():Void {
  final plan = t2House(false);
  final frame = ResolvedFraming(plan.building);
  final audit = ManufacturingAudit.resolve(frame);
  final all = audit.reconciliation();
  Expect.equal(audit.members, 821);
  Expect.equal(audit.roofMembers, 0);
  Expect.equal(audit.totalMembers(), 821);
  Expect.equal(all.pieces(), audit.members);
  Expect.equal(all.pieces(SteelReconciliation.ROOF), 0);
  Expect.that(Math.abs(all.kg() - HousingTakeoff.read(plan).unwrap().get("steel_kg")) < 1e-6);
  Expect.that(!ManufacturingReport.read(frame).contains("## Scope"));
}

@:test function buildingWithoutRoofNeedsNoScopeNote():Void {
  final building = FramingPipeline.load(Embed.text("../../examples/wall-blocking.hxon"),
    extensions: MepAuthoring.extensions()).unwrap().building;
  Expect.equal(building.roofs.length, 0);
  final audit = ManufacturingAudit.resolve(ResolvedFraming(building));
  final all = SteelReconciliation(audit);
  Expect.that(audit.members > 0);
  Expect.equal(all.pieces(), audit.members);
  Expect.that(Math.abs(all.kg() - audit.kg) < 1e-6);
  Expect.that(all.lines.exists(l -> l.route == ShopSheet) && all.lines.exists(l -> l.route == ShopChannel));
  Expect.equal(SteelReconciliation.section(audit), "");
}

@:test function repeatedMemberIsRejected():Void {
  final part = specimen("a", 1200, 45);
  var rejected = false;
  try SteelReconciliation(ManufacturingAudit([part, part])) catch (_:Exception) rejected = true;
  Expect.that(rejected);
}
