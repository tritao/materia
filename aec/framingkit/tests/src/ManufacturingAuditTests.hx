import deliverykit.HousingMeasures;
import archkit.Plan;
import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import framingkit.AssemblyPlan;
import framingkit.AssemblyPlan.KitLimits;
import framingkit.AssemblyReport;
import framingkit.ConnectionAudit;
import framingkit.ConnectionPattern.Bore;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ManufacturingAudit;
import framingkit.ManufacturingAudit.ShopPart;
import framingkit.ManufacturingReport;
import framingkit.ProductionPlan.ProductionLimits;
import framingkit.ProductionReport;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.SteelFraming.CutMember;
import framingkit.SteelReconciliation;
import framingkit.SteelReconciliation.SteelLine;
import projectkit.authoring.DocumentVariant;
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

function m3(zRoof:Bool, ?roofOverride:String):Plan {
  final base = Embed.text("../../examples/housing-t2-m3.hxon");
  if (!zRoof) return Plan.load(base).unwrap();
  final files = [
    "housing-t2-m3.hxon" => base,
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "z-roof.hxon" => roofOverride ?? Embed.text("../../examples/housing-t2-m3-z-roof.hxon")
  ];
  final variant = DocumentVariant.load("z-roof.hxon", path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected Z roof variant");
  return Plan.load(variant.source).unwrap();
}

@:test function roofScheduleKeepsEachRoofWithOneHeader():Void {
  final first = new ResolvedFraming(m3(true).building).purlins[0];
  final renamed = Embed.text("../../examples/housing-t2-m3.hxon").replace("#f9 ", "#f900 ");
  final files = [
    "housing-t2-m3.hxon" => renamed,
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon").replace('set "f9"', 'set "f900"')
      .replace('add "f9"', 'add "f900"'),
    "z-roof.hxon" => Embed.text("../../examples/housing-t2-m3-z-roof.hxon")
  ];
  final variant = DocumentVariant.load("z-roof.hxon", path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected renamed Z roof variant");
  final second = new ResolvedFraming(Plan.load(variant.source).unwrap().building).purlins[0];
  Expect.that(first.roof.spec.id != second.roof.spec.id);
  final rows = second.report().split("\n").slice(1).join("\n");
  Expect.equal(PurlinRoof.schedule([first, second]), first.report() + rows);
}

@:test function zRoofSteelIsCountedOnceOutsideTheShop():Void {
  final plan = m3(true), frame = new ResolvedFraming(plan.building);
  final audit = ManufacturingAudit.resolve(frame), all = audit.reconciliation();
  final measures = HousingMeasures.read(plan).unwrap();
  // Shop totals keep their meaning; bought-in roof steel reconciles beside them on ManufacturingAudit.
  Expect.equal(audit.members, 217);
  Expect.equal(audit.roofMembers, 28);
  Expect.equal(audit.totalMembers(), 245);
  Expect.equal(all.pieces(SteelReconciliation.SHOP), audit.members);
  Expect.that(Math.abs(all.kg(SteelReconciliation.SHOP) - measures.get("steel_kg")) < 1e-6);
  final roof = frame.purlins[0], rows = roof.report().split("\n").filter(r -> r != "");
  Expect.equal(all.pieces(SteelReconciliation.ROOF), rows.length - 1);
  Expect.equal(all.pieces(), 245);
  Expect.that(Math.abs(all.kg() - audit.kg - all.kg(SteelReconciliation.ROOF)) < 1e-6);
  Expect.that(Math.abs(audit.roofKg - all.kg(SteelReconciliation.ROOF)) < 1e-6);
  Expect.that(Math.abs(audit.totalKg() - all.kg()) < 1e-6);
  Expect.equal(audit.pieceIds().length, 245);
  function line(role:String):SteelLine
    return all.lines.find(l -> l.role == role) ?? throw new Exception('Missing $role');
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

  final assembly = new AssemblyPlan(frame, new KitLimits(), new ProductionLimits());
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
  final plan = m3(false), frame = new ResolvedFraming(plan.building);
  final audit = ManufacturingAudit.resolve(frame), all = audit.reconciliation();
  Expect.equal(audit.members, 821);
  Expect.equal(audit.roofMembers, 0);
  Expect.equal(audit.totalMembers(), 821);
  Expect.equal(all.pieces(), audit.members);
  Expect.equal(all.pieces(SteelReconciliation.ROOF), 0);
  Expect.that(Math.abs(all.kg() - HousingMeasures.read(plan).unwrap().get("steel_kg")) < 1e-6);
  Expect.that(!ManufacturingReport.read(frame).contains("## Scope"));
}

@:test function buildingWithoutRoofNeedsNoScopeNote():Void {
  final building = Plan.load(Embed.text("../../examples/wall-blocking.hxon")).unwrap().building;
  Expect.equal(building.roofs.length, 0);
  final audit = ManufacturingAudit.resolve(new ResolvedFraming(building)), all = new SteelReconciliation(audit);
  Expect.that(audit.members > 0);
  Expect.equal(all.pieces(), audit.members);
  Expect.that(Math.abs(all.kg() - audit.kg) < 1e-6);
  Expect.that(all.lines.exists(l -> l.route == ShopSheet) && all.lines.exists(l -> l.route == ShopChannel));
  Expect.equal(SteelReconciliation.section(audit), "");
}

@:test function repeatedMemberIsRejected():Void {
  final part = specimen("a", 1200, 45);
  var rejected = false;
  try new SteelReconciliation(new ManufacturingAudit([part, part])) catch (_:Exception) rejected = true;
  Expect.that(rejected);
}
