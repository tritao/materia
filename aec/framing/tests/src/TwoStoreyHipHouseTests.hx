import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.building.BuildingBudget;
import materia.building.KitLockfile;
import materia.building.delivery.AecBuildingDefaults;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.drawing.SheetDxf;
import materia.framing.ConnectionAudit;
import materia.framing.FabricationSheets;
import materia.framing.GeneralRoofFraming.RoofConnectionKind;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.ManufacturingAudit;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.schema.HxonDocument;
import std.test.Expect;

final twoStoreyHousePath = "../examples/housing-two-storey-hip.hxon";

function clashSummary(plan:Plan):String
  return [for (c in ServiceReview.clashes(plan, FramingPipeline.extension()).unwrap())
    '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");

function codeFailureSummary(plan:Plan):String {
  final rules = RuleResult.all(plan).unwrap();
  return [for (r in rules) if (r.status == RuleStatus.Fail) '${r.rule} (${r.subject}): ${r.found}'].join("; ");
}

@:test function twoStoreyHipHouseResolvesFullAecPipeline():Void {
  HouseFiles.ensureVirtualFs();
  final diskText = Files.readText(Path.of(twoStoreyHousePath)).unwrap();
  final lineCount = diskText.trim().split("\n").length;
  Expect.that(lineCount >= 250 && lineCount <= 560, 'Expected compact clean HXON, got $lineCount lines');
  Expect.that(diskText.contains('../../arch/examples/kits/casa-patio-lgs.hxon'));
  Expect.that(diskText.contains("mepCircuit "));
  Expect.that(diskText.contains("mepPipe "));
  Expect.that(diskText.contains("#g_liv.width"));
  Expect.that(diskText.contains("#u_bed2.width"));
  Expect.that(!diskText.contains("space.id_"));

  final plan = FramingPipeline.loadFile(twoStoreyHousePath, extensions: MepAuthoring.extensions()).unwrap();
  final run = FramingPipeline.run(plan).unwrap();
  final framing = run.framing;

  // Two storeys with walls, rooms, internal stair, and LGS structural floor framing.
  Expect.equal(plan.levels.length, 2);
  Expect.equal(plan.levels[0].spaces.length, 5);
  Expect.equal(plan.levels[1].spaces.length, 7);
  Expect.that(plan.levels[0].walls.length > 0);
  Expect.that(plan.levels[1].walls.length > 0);
  Expect.equal(plan.building.stairs.length, 1);
  Expect.that(framing.floors.length > 0);
  Expect.that(framing.walls.length >= 16);
  Expect.equal(plan.components.length, 3);
  Expect.that(plan.areaM2() > 140.0);
  Expect.that(plan.usableAreaM2() > 120.0);

  // Complex L-shaped hip/valley roof with shed dormer and circular flue penetration.
  Expect.equal(framing.generalRoofs.length, 1);
  final rf = framing.generalRoofs[0];
  Expect.that(rf.topology.faces.length >= 6);
  Expect.that(rf.topology.sharedEdges().length >= 5);
  Expect.that(rf.membersByRole(RidgeBeam).length >= 2);
  Expect.that(rf.membersByRole(HipRafter).length >= 4);
  Expect.that(rf.membersByRole(ValleyRafter).length >= 1);
  Expect.that(rf.membersByRole(JackRafter).length >= 8);
  Expect.equal(rf.dormers.length, 1);
  Expect.equal(rf.penetrations.length, 1);
  Expect.that(rf.penetrations[0].round);
  Expect.that(rf.membersByRole(DormerRafter).length >= 4);
  Expect.that(rf.membersByRole(DormerCheekStud).length >= 4);
  Expect.that(rf.connections.exists(c -> c.kind == JackToHip));
  Expect.that(rf.connections.exists(c -> c.kind == JackToValley));
  Expect.that(rf.connections.exists(c -> c.kind == DormerToMainRoof));
  Expect.that(rf.connections.exists(c -> c.kind == HeaderToTrimmer));

  // Declarative MEP across both storeys with 0 service clashes.
  Expect.that(run.routes.segments.length >= 40, 'Expected >= 40 MEP segments, got ${run.routes.segments.length}');
  Expect.equal(run.clashes.length, 0);
  Expect.equal(clashSummary(plan), "");
  Expect.that(run.routes.segments.exists(s -> s.a.level == "10"));
  Expect.that(run.routes.segments.exists(s -> s.a.level == "20"));
  Expect.that(run.routes.segments.exists(s -> s.system == "electrical"));
  Expect.that(run.routes.segments.exists(s -> s.system == "telecom"));
  Expect.that(run.routes.segments.exists(s -> s.system == "cold"));
  Expect.that(run.routes.segments.exists(s -> s.system == "hot"));
  Expect.that(run.routes.segments.exists(s -> s.system == "waste"));

  // ConnectionAudit & ManufacturingAudit: 0 errors, globally unique piece IDs.
  final connAudit = ConnectionAudit(framing);
  Expect.equal(connAudit.errors, 0);
  Expect.that(connAudit.verifiedPins > 0);
  final mfgAudit = ManufacturingAudit.resolve(framing);
  Expect.equal(mfgAudit.pieceIds().length, mfgAudit.totalMembers());
  Expect.that(mfgAudit.totalMembers() > 200);
  Expect.that(mfgAudit.totalKg() > 1500.0);

  // Portuguese code checks (RGEU + DL 163/2006 + RTIEBT + ITED): 0 Fail results.
  final rules = RuleResult.all(plan).unwrap();
  Expect.equal(codeFailureSummary(plan), "");
  Expect.that(rules.length >= 30);
  Expect.that(rules.exists(r -> r.rule == "Instalações sanitárias separadas" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Condutas da zona de acesso privilegiado" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Tomada elétrica no ATI" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Conduta da câmara na rua ao ATI" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Conduta da cobertura ao ATI" && r.status == RuleStatus.Pass));

  // BuildingBudget: 0 unresolved items, realistic positive total & steel kg.
  final budget = BuildingBudget.compute(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.equal(budget.account.unresolved().length, 0);
  Expect.that(budget.totalSteelKg > 1500.0);
  Expect.that(budget.totalConcreteM3 > 10.0);
  Expect.that(budget.totalRoofAreaM2 > 70.0);
  Expect.that(budget.grandTotalIncVat > 30000.0);

  // KitLockfile deterministic round-trip with 0 drift.
  final lockA = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final lockB = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(lockA, lockB);
  Expect.that(KitLockfile.verifyPlan(plan, lockA, domains: AecBuildingDefaults.domains()).unwrap().clean);
}

@:test function twoStoreyHipHouseIdFieldProvenanceUpdatesDependents():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile(twoStoreyHousePath, extensions: MepAuthoring.extensions()).unwrap();
  final bed2Width = plan.binding.document.byId("u_bed2")?.field("width");
  if (bed2Width == null) throw Exception("Missing #u_bed2.width");

  // Widen Bedroom 2 from 3300 mm -> 3600 mm and verify Bedroom 3 and centered window update cleanly.
  final editedBinding = plan.binding.edit([{field: bed2Width, value: Value.Number(3600.0, "length")}]).unwrap();
  final edited = FramingPipeline.resolve(editedBinding, extensions: MepAuthoring.extensions()).unwrap();
  final upper = edited.levels[1];
  final bed2 = upper.spaces.find(s -> s.id == "u_bed2") ?? throw Exception("Missing u_bed2");
  final bed3 = upper.spaces.find(s -> s.id == "u_bed3") ?? throw Exception("Missing u_bed3");
  Expect.equal(bed2.width, 3600);
  Expect.equal(bed3.x, 3600);
  Expect.equal(bed3.width, 3000);

  final bed2Win = [for (w in upper.walls) for (o in w.openings) if (o.id == "w_u_b2") o][0];
  Expect.equal(bed2Win.along, 1200);

  // Renaming block label preserves #id.field provenance intact.
  final hdoc = HxonDocument(plan.binding);
  final renamed = hdoc.renameBlock("u_bed2", "Guest bedroom").unwrap();
  final renamedPlan = FramingPipeline.resolve(renamed.binding, extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(renamedPlan.levels[1].spaces.find(s -> s.id == "u_bed2")?.width ?? 0, 3300);
  Expect.equal(ServiceLayout.resolve(renamedPlan).isOk(), true);
}

@:test function twoStoreyHipFabricationSheetsExportDxfR12():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile(twoStoreyHousePath, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);
  final pages = FabricationSheets.pages(plan.building, framing);
  Expect.that(pages.length >= 20, 'Expected wall, floor, and roof fabrication sheets, got ${pages.length}');

  var wallSheets = 0;
  var floorSheets = 0;
  var roofPlanSheets = 0;
  var roofFaceSheets = 0;
  var roofDormerSheets = 0;
  var roofScheduleSheets = 0;

  final wallIds = [for (w in framing.walls) w.wall.id];
  final floorIds = [for (f in framing.floors) f.panel.id];
  for (page in pages) {
    final issue = page.problem();
    Expect.that(issue == "", 'Fabrication sheet ${page.id} has problem: $issue');
    final dxf = SheetDxf.render(page).unwrap();
    Expect.that(dxf.contains("0\nSECTION\n2\nHEADER\n"), 'Missing HEADER in ${page.id}');
    Expect.that(dxf.contains("9\n$ACADVER\n1\nAC1009\n"), 'Missing AC1009 in ${page.id}');
    Expect.that(dxf.contains("0\nSECTION\n2\nENTITIES\n"), 'Missing ENTITIES in ${page.id}');
    Expect.that(dxf.contains("0\nLINE\n"), 'Missing LINE entities in ${page.id}');
    Expect.that(dxf.contains("0\nTEXT\n"), 'Missing TEXT entities in ${page.id}');
    Expect.that(dxf.contains("0\nENDSEC\n0\nEOF\n"), 'Missing EOF in ${page.id}');

    if (wallIds.contains(page.id)) wallSheets++;
    if (floorIds.contains(page.id)) floorSheets++;
    if (page.id.endsWith("-plan")) roofPlanSheets++;
    if (page.id.contains("-face-")) roofFaceSheets++;
    if (page.id.contains("-dormer-")) roofDormerSheets++;
    if (page.id.contains("-schedule-")) roofScheduleSheets++;
  }

  Expect.that(wallSheets >= 16, 'Expected >= 16 wall sheets, got $wallSheets');
  Expect.that(floorSheets >= 1, 'Expected >= 1 floor sheet, got $floorSheets');
  Expect.equal(roofPlanSheets, 1);
  Expect.that(roofFaceSheets >= 6, 'Expected >= 6 roof face sheets, got $roofFaceSheets');
  Expect.equal(roofDormerSheets, 1);
  Expect.that(roofScheduleSheets >= 1, 'Expected >= 1 roof schedule sheet, got $roofScheduleSheets');
}
