import archkit.DoorBlueprint;
import archkit.ElectricalCabinetBlueprint;
import archkit.HvacUnitBlueprint;
import archkit.Plan;
import archkit.SanitaryFixtureBlueprint;
import archkit.ServiceFrameBlueprint;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import archkit.WindowBlueprint;
import cabinetrykit.KitchenCabinetBlueprint;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import deliverykit.BlueprintBomBridge;
import deliverykit.BlueprintBomBridge.BlueprintBomOptions;
import deliverykit.BuildingBudget;
import deliverykit.HousingMeasures;
import deliverykit.KitLockfile;
import framingkit.ConnectionAudit;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import framingkit.ShopPanels.LorryLimits;
import framingkit.ShopPanels.ShopPanel;
import framingkit.authoring.FramingPipeline;
import framingkit.authoring.MepIntent.CircuitIntent;
import framingkit.authoring.MepIntent.MepEndpoint;
import framingkit.authoring.MepIntent.MepPlanIntent;
import framingkit.authoring.MepIntent.RoutingCorridor;
import framingkit.authoring.MepRouter;
import projectkit.authoring.DocumentVariant;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.schema.HxonDocument;
import std.test.Expect;
import supplykit.SupplyAccounting.QuantityBasis;
import supplykit.SupplyAccounting.SupplyStatus;

final cleanT1Path = "../examples/housing-t1-clean.hxon";
final cleanT2Path = "../examples/housing-t2-clean.hxon";
final cleanT2PlanPath = "../examples/kits/casa-patio-t2-plan.hxon";
final cleanT2ZRoofPath = "../examples/housing-t2-clean-z-roof.hxon";
final cleanT2WorkshopPath = "../examples/housing-t2-clean-workshop.hxon";
final cleanT3Path = "../examples/housing-t3-clean.hxon";
final m3HousePath = "../examples/housing-t2-m3.hxon";
final kitSource = Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon");
final cleanT2PlanEmbedded = Embed.text("../../examples/kits/casa-patio-t2-plan.hxon");
final cleanT2Embedded = Embed.text("../../examples/housing-t2-clean.hxon");
final m3HouseEmbedded = Embed.text("../../examples/housing-t2-m3.hxon");
final t1VariantEmbedded = Embed.text("../../examples/housing-t1.hxon");
final t3VariantEmbedded = Embed.text("../../examples/housing-t3.hxon");

function approx(actual:Float, expected:Float, tol:Float = 1e-4):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

function loadCleanWithSource(source:String, ?planOverride:String):Plan
  return FramingPipeline.loadWithImports(source, path -> switch path {
    case "../../archkit/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    case "kits/casa-patio-t2-plan.hxon": Ok(planOverride ?? cleanT2PlanEmbedded);
    default: Err('Missing import "$path"');
  }).unwrap();

function loadReferenceVariant(variantSource:String):Plan
  return FramingPipeline.load(DocumentVariant.compose(variantSource, m3HouseEmbedded).unwrap()).unwrap();

function loadLegacyM3Variant(name:String):Plan {
  final composed = DocumentVariant.load('../examples/$name').unwrap() ?? throw new Exception('Missing variant $name');
  return FramingPipeline.load(composed.source).unwrap();
}

function clashList(plan:Plan):String
  return [for (c in ServiceReview.clashes(plan).unwrap()) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");

function codeFailures(plan:Plan):String {
  final rules = RuleResult.all(plan).unwrap();
  return [for (r in rules) if (r.status == RuleStatus.Fail) '${r.rule} (${r.subject}): ${r.found}'].join("; ");
}

function assertExactRoomParity(clean:Plan, reference:Plan, roomIds:Array<String>):Void {
  Expect.equal(clean.levels.length, 1);
  Expect.equal(clean.levels[0].spaces.length, roomIds.length);
  approx(clean.areaM2(), reference.areaM2(), 1e-6);
  approx(clean.usableAreaM2(), reference.usableAreaM2(), 1e-6);

  final cleanLevel = clean.levels[0];
  final refLevel = reference.levels[0];
  for (roomId in roomIds) {
    final cr = cleanLevel.spaces.find(s -> s.id == roomId) ?? throw new Exception('Missing clean $roomId');
    final rr = refLevel.spaces.find(s -> s.id == roomId) ?? throw new Exception('Missing reference $roomId');
    Expect.equal(cr.x, rr.x);
    Expect.equal(cr.y, rr.y);
    Expect.equal(cr.width, rr.width);
    Expect.equal(cr.depth, rr.depth);
    Expect.equal(cr.use, rr.use);
    approx(cr.areaM2(), rr.areaM2(), 1e-6);
    approx(clean.roomMeasure(cleanLevel, cr).areaM2, reference.roomMeasure(refLevel, rr).areaM2, 1e-6);
  }
}

function assertIdiomaticCleanText(text:String, label:String, expectMep:Bool = true):Void {
  Expect.that(!text.contains("variant "), 'Expected $label to be standalone (no variant patching)');
  Expect.that(!text.contains("serviceRun "),
    'Expected $label to use declarative mepCircuit/mepPipe (no manual serviceRun)');
  Expect.that(!text.contains("space.id_"),
    'Expected $label to use #id.field expressions instead of legacy space.id_* paths');
  if (expectMep) {
    Expect.that(text.contains("mepCircuit "), 'Expected $label to declare mepCircuit blocks');
    Expect.that(text.contains("mepPipe "), 'Expected $label to declare mepPipe blocks');
    Expect.that(text.contains("#a1.depth"), 'Expected $label to use native #id.field expressions');
  }
}

function assertQuantitativeParity(clean:Plan, reference:Plan, expectedBedroomWindows:Int):Void {
  final cm = HousingMeasures.read(clean).unwrap();
  final rm = HousingMeasures.read(reference).unwrap();

  // Exact structural steel, concrete raft, roof panels, eaves, openings, shades, and terrace parity.
  for (k in [
    "grid_m2", "usable_m2", "members", "wall_members", "roof_members", "steel_kg", "wall_kg", "roof_kg",
    "raft_m3", "raft_m2", "panel_count", "panel_m2", "panel_order_m2", "roof_m2",
    "fascia_m2", "soffit_m2", "roof_rim_m2", "gutter_m", "downpipes",
    "window_m2", "window_glass_m2", "external_doors", "internal_doors", "shades", "shade_m2", "terrace_m2"
  ]) {
    approx(cm.get(k), rm.get(k), 1e-3);
  }

  // Confirm every bedroom window has the 1200x1400 (sill 850mm) daylight specification.
  var bedWindows = 0;
  for (w in clean.levels[0].walls) for (o in w.openings) {
    if (o.kind == "window" && o.width == 1200 && o.height == 1400 && o.sill == 850) bedWindows++;
  }
  Expect.equal(bedWindows, expectedBedroomWindows);

  // KitLockfile deterministic round-trip.
  final lockA = KitLockfile.capturePlan(clean).unwrap();
  final lockB = KitLockfile.capturePlan(clean).unwrap();
  Expect.equal(lockA, lockB);
  Expect.that(KitLockfile.verifyPlan(clean, lockA).unwrap().clean);

  // BuildingBudget: 0 unresolved items and exact parity with legacy house.
  final cb = BuildingBudget.compute(clean).unwrap();
  final rb = BuildingBudget.compute(reference).unwrap();
  Expect.that(cb.account.verifyComplete().isOk());
  Expect.equal(cb.account.unresolved().length, 0);
  approx(cb.totalSteelKg, rb.totalSteelKg, 1e-3);
  approx(cb.totalConcreteM3, rb.totalConcreteM3, 1e-3);
  approx(cb.totalFloorFinishM2, rb.totalFloorFinishM2, 1e-3);
  approx(cb.totalRoofAreaM2, rb.totalRoofAreaM2, 1e-3);
  Expect.equal(cb.totalOpenings, rb.totalOpenings);
  approx(cb.grandTotalIncVat, rb.grandTotalIncVat, 0.02);
}

function assertCleanHouseIntegrity(path:String, maxLines:Int, reference:Plan, roomIds:Array<String>,
    expectedBedroomWindows:Int, ?extraTextPath:String):Plan {
  final diskText = Files.readText(Path.of(path)).unwrap();
  final extraText = extraTextPath == null ? "" : Files.readText(Path.of(extraTextPath)).unwrap();
  final lineCount = diskText.trim().split("\n").length
    + (extraText == "" ? 0 : extraText.trim().split("\n").length);
  Expect.that(lineCount < maxLines, 'Expected $path < $maxLines lines, got $lineCount');
  Expect.that(diskText.contains('../../archkit/examples/kits/casa-patio-lgs.hxon'),
    'Expected $path to import shared casa-patio-lgs.hxon kit');
  assertIdiomaticCleanText(diskText + "\n" + extraText, path);

  final plan = FramingPipeline.loadFile(path).unwrap();
  assertExactRoomParity(plan, reference, roomIds);
  assertQuantitativeParity(plan, reference, expectedBedroomWindows);

  // Framing & steel connection audit: zero errors, zero disconnected groups, zero isolated members.
  final framing = new ResolvedFraming(plan.building);
  final audit = new ConnectionAudit(framing);
  Expect.equal(audit.errors, 0);
  Expect.that(framing.cassettes.length > 0);
  Expect.that(audit.verifiedPins > 0);
  Expect.equal(audit.findings.filter(f -> f.code == "DISCONNECTED_GROUP").length, 0);
  Expect.equal(audit.findings.filter(f -> f.code == "ISOLATED_MEMBER").length, 0);

  // Declarative mepCircuit/mepPipe auto-route directly via ServiceLayout.resolve(plan) with 0 clashes!
  final segments = ServiceLayout.resolve(plan).unwrap();
  Expect.that(segments.length >= 30, 'Expected routed 3D MEP segments in $path, got ${segments.length}');
  Expect.equal(clashList(plan), "");

  // Hollow skirting electrical runs sit inside hollow cable skirting.
  final skirtingSegs = segments.filter(s -> s.system == "electrical" && Math.abs(s.a.z - 190.0) < 0.5
    && Math.abs(s.b.z - 190.0) < 0.5 && s.length() > 100.0);
  Expect.that(skirtingSegs.length >= 2, 'Expected hollow-skirting runs in $path');
  for (s in skirtingSegs) Expect.that(ServiceLayout.inSkirting(plan.building, s));

  // Portuguese code compliance (RGEU + accessibility + RTIEBT + ITED): zero NÃO CUMPRE failures!
  final rules = RuleResult.all(plan).unwrap();
  Expect.equal(codeFailures(plan), "");
  Expect.that(rules.length >= 25);
  Expect.that(rules.exists(r -> r.rule == "Condutas da zona de acesso privilegiado" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Tomada elétrica no ATI" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Conduta da câmara na rua ao ATI" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Conduta da cobertura ao ATI" && r.status == RuleStatus.Pass));
  Expect.that(rules.exists(r -> r.rule == "Queda de tensão na habitação" && r.status == RuleStatus.Pass));
  return plan;
}

@:test function cleanHouseT1ParityAutoMepAndCompliance():Void {
  final refT1 = loadReferenceVariant(t1VariantEmbedded);
  final t1 = assertCleanHouseIntegrity(cleanT1Path, 380, refT1, ["a1", "a2", "a3", "a4", "a5"], 1);
  Expect.equal(t1.components.length, 3);
  Expect.equal(t1.binding.value.wall.length, 7);
}

@:test function cleanHouseT2ParityAutoMepAndCompliance():Void {
  final refT2 = FramingPipeline.loadFile(m3HousePath).unwrap();
  final m3Lines = Files.readText(Path.of(m3HousePath)).unwrap().trim().split("\n").length;
  final t2Lines = Files.readText(Path.of(cleanT2Path)).unwrap().trim().split("\n").length
    + Files.readText(Path.of(cleanT2PlanPath)).unwrap().trim().split("\n").length;
  Expect.that(m3Lines > t2Lines * 8, 'Expected >8x reduction: m3=$m3Lines vs clean=$t2Lines');

  final t2 = assertCleanHouseIntegrity(cleanT2Path, 460, refT2, ["a1", "a2", "a3", "a4", "a5", "a6"], 2,
    cleanT2PlanPath);

  // Exact opening count parity (6 doors + 6 windows) with only 6 structural wall overrides (vs 19 in m3).
  var doors = 0, windows = 0;
  for (w in t2.levels[0].walls) for (o in w.openings) {
    if (o.kind == "door") doors++;
    else if (o.kind == "window") windows++;
  }
  Expect.equal(doors, 6);
  Expect.equal(windows, 6);
  Expect.equal(t2.binding.value.wall.length, 6);
  Expect.equal(refT2.binding.value.wall.length, 19);
  Expect.equal(t2.components.length, 3);
}

@:test function cleanHouseT3ParityAutoMepAndCompliance():Void {
  final refT3 = loadReferenceVariant(t3VariantEmbedded);
  final t3 = assertCleanHouseIntegrity(cleanT3Path, 500, refT3, ["a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8"], 3);
  Expect.equal(t3.components.length, 3);
  Expect.equal(t3.binding.value.wall.length, 6);

  // Confirm RGEU art. 68 separate sanitary spaces rule actively passes for T3.
  final rules = RuleResult.all(t3).unwrap();
  Expect.that(rules.exists(r -> r.rule == "Instalações sanitárias separadas" && r.status == RuleStatus.Pass));
}

@:test function cleanHousesNativeIdRefsAndFieldExpressionsPreserveProvenance():Void {
  final cases = [
    {path: cleanT1Path, baseLivingW: 7200, hasBed2: false, hasBed3: false, identifyMain: true},
    {path: cleanT2Path, baseLivingW: 10800, hasBed2: true, hasBed3: false, identifyMain: false},
    {path: cleanT3Path, baseLivingW: 8250, hasBed2: true, hasBed3: true, identifyMain: true}
  ];

  for (item in cases) {
    final plan = FramingPipeline.loadFile(item.path).unwrap();

    // 1. Edit `#a2.width` from 3600mm -> 3900mm and verify transitive `#id.field` re-evaluation.
    final bedWidth = plan.binding.document.byId("a2")?.field("width");
    if (bedWidth == null) throw new Exception('Missing #a2.width in ${item.path}');
    final editedBinding = plan.binding.edit([{field: bedWidth, value: Value.Number(3900.0, "length")}]).unwrap();
    final edited = FramingPipeline.resolve(editedBinding).unwrap();
    final level = edited.levels[0];
    final living = level.spaces.find(s -> s.id == "a1") ?? throw new Exception("Missing a1");
    final hall = level.spaces.find(s -> s.id == "a3") ?? throw new Exception("Missing a3");
    final bath = level.spaces.find(s -> s.id == "a4") ?? throw new Exception("Missing a4");
    Expect.equal(living.width, item.baseLivingW + 300);
    Expect.equal(hall.x, 3900);
    Expect.equal(bath.x, 3900);
    if (item.hasBed2) {
      final bed2 = level.spaces.find(s -> s.id == "a6") ?? throw new Exception("Missing a6");
      Expect.equal(bed2.x, hall.x + hall.width);
    }
    if (item.hasBed3) {
      final bed3 = level.spaces.find(s -> s.id == "a7") ?? throw new Exception("Missing a7");
      Expect.equal(bed3.x, living.width);
    }

    // Window `#w_b1` (`along = (#a2.width - #fe3.width) / 2`) re-centers automatically to 1350mm!
    final bed1Win = [for (w in level.walls) for (o in w.openings) if (o.id == "w_b1") o][0];
    Expect.equal(bed1Win.along, 1350);

    // 2. Rename block label (`"Bedroom 1"` -> `"Primary Suite"`): `#id.field` expressions stay intact & resolved.
    final hdoc = new HxonDocument(plan.binding);
    final renamed = hdoc.renameBlock("a2", "Primary Suite").unwrap();
    final renamedPlan = FramingPipeline.resolve(renamed.binding).unwrap();
    final renamedBed = renamed.blockById("a2") ?? throw new Exception('Missing #a2 in ${item.path}');
    Expect.equal(renamedBed.labels[0], "Primary Suite");
    Expect.equal(renamedPlan.levels[0].spaces.find(s -> s.id == "a1")?.width ?? 0, item.baseLivingW);
    Expect.that(renamed.owner("space.id_a2.width") == renamedBed);

    // 3. Re-identify `#a2` -> `#bed_main`: rewrites BOTH `#id` refs and `#id.field` expressions!
    if (item.identifyMain) {
      final reid = renamed.identifyBlock("a2", "bed_main").unwrap();
      Expect.that(reid.source.contains("#bed_main.width"));
      Expect.that(reid.source.contains("owner = #bed_main"));
      Expect.that(!reid.source.contains("#a2.width"));
      final reidPlan = FramingPipeline.resolve(reid.binding).unwrap();
      approx(reidPlan.usableAreaM2(), plan.usableAreaM2(), 1e-6);
      Expect.equal(clashList(reidPlan), "");
    }
  }
}

@:test function cleanHouseT2ZRoofAndWorkshopVariantsParity():Void {
  // Z-purlin roof variant: concise import overlay, exact Z-purlin & girder parity, 0 manual bridge waypoints!
  final zText = Files.readText(Path.of(cleanT2ZRoofPath)).unwrap();
  Expect.that(zText.trim().split("\n").length < 140);
  assertIdiomaticCleanText(zText, cleanT2ZRoofPath, false);
  final zPlan = FramingPipeline.loadFile(cleanT2ZRoofPath).unwrap();
  final refZ = loadLegacyM3Variant("housing-t2-m3-z-roof.hxon");

  assertExactRoomParity(zPlan, refZ, ["a1", "a2", "a3", "a4", "a5", "a6"]);
  Expect.equal(clashList(zPlan), "");
  Expect.equal(codeFailures(zPlan), "");

  final zFraming = new ResolvedFraming(zPlan.building);
  Expect.equal(new ConnectionAudit(zFraming).errors, 0);
  final zSteel = PurlinRoof.resolve(zPlan.building)[0];
  approx(zSteel.bay, 3600.0, 1e-6);
  Expect.equal(zSteel.parts.filter(p -> p.role == "girder").length, 2);
  Expect.equal(zSteel.parts.filter(p -> p.role == "purlin").length, 8);
  Expect.equal(zSteel.parts.filter(p -> p.role == "post").length, 6);
  Expect.equal(zSteel.parts.filter(p -> p.role == "carrier").length, 12);

  final zm = HousingMeasures.read(zPlan).unwrap();
  final rzm = HousingMeasures.read(refZ).unwrap();
  for (k in ["purlin_kg", "roof_beam_kg", "panel_count", "panel_m2", "raft_m3", "window_m2", "terrace_m2"]) {
    approx(zm.get(k), rzm.get(k), 1e-3);
  }
  final zBudget = BuildingBudget.compute(zPlan).unwrap();
  Expect.that(zBudget.account.verifyComplete().isOk());
  Expect.equal(zBudget.account.unresolved().length, 0);
  final zLock = KitLockfile.capturePlan(zPlan).unwrap();
  Expect.that(KitLockfile.verifyPlan(zPlan, zLock).unwrap().clean);

  // Workshop panel + Z-purlin roof variant: 23 lorry-safe shop panels + 2 IPE160 girders + 0 clashes!
  final wText = Files.readText(Path.of(cleanT2WorkshopPath)).unwrap();
  Expect.that(wText.trim().split("\n").length < 160);
  assertIdiomaticCleanText(wText, cleanT2WorkshopPath, false);
  final wPlan = FramingPipeline.loadFile(cleanT2WorkshopPath).unwrap();
  Expect.equal(clashList(wPlan), "");
  Expect.equal(codeFailures(wPlan), "");

  final wFraming = new ResolvedFraming(wPlan.building);
  Expect.equal(new ConnectionAudit(wFraming).errors, 0);
  final panels = ShopPanel.all(wFraming).unwrap();
  final lorry = new LorryLimits();
  Expect.equal(panels.length, 23);
  Expect.that(!panels.exists(p -> lorry.carry(p.length, p.height, p.thickness) == "OVERSIZE"));

  final wSteel = PurlinRoof.resolve(wPlan.building)[0];
  Expect.equal(wSteel.parts.filter(p -> p.role == "girder").length, 2);
  Expect.equal(wSteel.parts.filter(p -> p.role == "purlin").length, 8);
  final wBudget = BuildingBudget.compute(wPlan).unwrap();
  Expect.that(wBudget.account.verifyComplete().isOk());
  Expect.equal(wBudget.account.unresolved().length, 0);
}

@:test function cleanHouseDeclarativeMepMergesWithManualServiceRunOverride():Void {
  final insertAt = cleanT2Embedded.find('  wall "South 1" #w_south');
  Expect.that(insertAt != null);
  final head = insertAt == null ? cleanT2Embedded : cleanT2Embedded.slice(cleanT2Embedded.startIndex(), insertAt);
  final tail = insertAt == null ? "" : cleanT2Embedded.slice(insertAt);
  final manualOverride =
    '  servicePoint "Kitchen extract in" #ex_in { space = #a1 x = 1580mm y = 3900mm height = 2500mm }\n'
    + '  servicePoint "Kitchen extract out" #ex_out { space = #a1 x = 1580mm y = 3900mm height = 2900mm }\n'
    + '  serviceRun "Kitchen extract" #sr_ext { system = "extract" diameter = 100mm path = [#ex_in, #ex_out] }\n';
  final plan = loadCleanWithSource(head + manualOverride + tail);
  final segs = ServiceLayout.resolve(plan).unwrap();
  Expect.that(segs.exists(s -> s.id == "sr_ext" && s.system == "extract" && s.diameter == 100));
  Expect.that(segs.exists(s -> s.system == "electrical"));
  Expect.that(segs.exists(s -> s.system == "telecom"));
  Expect.that(segs.exists(s -> s.system == "waste"));
  Expect.equal(clashList(plan), "");
}

@:test function cleanHouseAdr006LockfileAndBomReconciliation():Void {
  final clean = FramingPipeline.loadFile(cleanT2Path).unwrap();
  final pins = KitLockfile.pinsFromPlan(clean).unwrap();

  function countKind(id:String):Int return pins.count(p -> p.blueprint.componentId == id);
  Expect.equal(countKind(WindowBlueprint.ID), 6);
  Expect.equal(countKind(DoorBlueprint.ID), 6);
  Expect.equal(countKind(ElectricalCabinetBlueprint.ID), 3);
  Expect.equal(countKind(HvacUnitBlueprint.ID), 2);
  Expect.equal(countKind(SanitaryFixtureBlueprint.ID), 5);
  Expect.equal(countKind(KitchenCabinetBlueprint.ID), 7);
  Expect.equal(countKind(ServiceFrameBlueprint.ID), 1);
  Expect.equal(pins.length, 30);

  Expect.that(pins.exists(p -> p.id == "10/component/c_ac_liv"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_ited_ati"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_sf_bath"));

  final lockA = KitLockfile.capturePlan(clean).unwrap();
  final lockB = KitLockfile.capturePlan(clean).unwrap();
  Expect.equal(lockA, lockB);
  final cleanReport = KitLockfile.verifyPlan(clean, lockA).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 30);

  final mutated = loadCleanWithSource(cleanT2Embedded,
    cleanT2PlanEmbedded.replace("value = 12000", "value = 18000"));
  final drift = KitLockfile.verifyPlan(mutated, lockA).unwrap();
  Expect.that(!drift.clean);
  Expect.equal(drift.drifted().length, 1);
  Expect.equal(drift.drifted()[0].id, "10/component/c_ac_liv");
  Expect.equal(drift.cleanEntries().length, 29);

  final upgraded = KitLockfile.upgradePlan(mutated, lockA).unwrap();
  Expect.equal(upgraded.updatedIds.length, 1);
  Expect.equal(upgraded.updatedIds[0], "10/component/c_ac_liv");
  Expect.that(KitLockfile.verifyPlan(mutated, upgraded.lockSource).unwrap().clean);

  final opts = new BlueprintBomOptions(supplyLines: [
    WindowBlueprint.ID => "LOT-WINDOWS",
    DoorBlueprint.ID => "LOT-DOORS",
    ElectricalCabinetBlueprint.ID => "LOT-ELEC-ITED",
    HvacUnitBlueprint.ID => "LOT-HVAC",
    SanitaryFixtureBlueprint.ID => "LOT-SANITARY",
    KitchenCabinetBlueprint.ID => "LOT-KITCHEN",
    ServiceFrameBlueprint.ID => "LOT-PREFAB-SF"
  ], includedOwners: [
    "10/component/c_sf_bath/basin" => "LOT-PREFAB-SF",
    "10/component/c_sf_bath/wc" => "LOT-PREFAB-SF"
  ], revision: "clean-t2-R1");
  final account = BlueprintBomBridge.fromPlan(clean, opts).unwrap();
  Expect.that(account.verifyComplete().isOk());
  Expect.equal(account.items.length, 32);
  Expect.equal((account.byPath("10/component/c_sf_bath") ?? throw new Exception("Missing c_sf_bath")).status,
    SupplyStatus.Supplied("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/basin") ?? throw new Exception("Missing basin")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/wc") ?? throw new Exception("Missing wc")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  approx(account.total("un", QuantityBasis.Net), 12.0);
  approx(account.total("ea", QuantityBasis.Net), 18.0);
}

@:test function cleanHouseZPurlinRoofClearsGirdersWithZeroClashes():Void {
  final zPlan = FramingPipeline.loadFile(cleanT2ZRoofPath).unwrap();
  final zFraming = new ResolvedFraming(zPlan.building);

  // Confirm both IPE160 girders resolved cleanly over the clean house's interior walls.
  final purlins = PurlinRoof.resolve(zPlan.building)[0];
  final girders = purlins.parts.filter(p -> p.role == "girder");
  Expect.equal(girders.length, 2);

  // Route an explicit cross-girder MEP intent over the Z-purlin roof: automatically hops girders with 0 clashes!
  final zIntent = new MepPlanIntent([
    MepEndpoint.inSpace("zt_w", "electrical", "board", "a1", 2500.0, 3050.0, -230.0, true, "Loft trunk west"),
    MepEndpoint.inSpace("zt_e", "electrical", "appliance", "a1", 8500.0, 3050.0, -230.0, true, "Loft trunk east", "04"),
    MepEndpoint.inSpace("zt_w2", "electrical", "board", "a1", 2500.0, 3300.0, -230.0, true, "Loft lights west"),
    MepEndpoint.inSpace("zt_b2", "electrical", "light", "a6", 1800.0, 2100.0, 0.0, true, "Bed 2 light", "01")
  ], [
    new CircuitIntent("z_span", "electrical", "zt_w", ["zt_e"], 20.0, LoftTrunk(-230.0, 30.0), "Living loft span",
      "04"),
    new CircuitIntent("z_lights", "electrical", "zt_w2", ["zt_b2"], 20.0, LoftTrunk(-230.0, 30.0), "Bedroom 2 light",
      "01")
  ]);
  final routed = MepRouter.route(zPlan, zIntent, zFraming).unwrap();

  final routedClashes = [for (c in routed.clashes) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");
  Expect.equal(routedClashes, "");
  Expect.equal(routed.slopeViolations.length, 0);
  Expect.that(routed.totalGirderHops() >= 2, 'Expected automatic girder hops, got ${routed.totalGirderHops()}');
  Expect.that(routed.girderClearances.length >= 2);
  for (gc in routed.girderClearances) {
    Expect.that(gc.ok, 'Girder clearance failed on ${gc.runId} vs ${gc.obstacleId}: ${gc.minClearanceMm}mm');
  }
}
