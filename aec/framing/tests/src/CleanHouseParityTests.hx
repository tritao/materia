import materia.arch.DoorBlueprint;
import materia.arch.ElectricalCabinetBlueprint;
import materia.arch.HvacUnitBlueprint;
import materia.arch.Plan;
import materia.arch.SanitaryFixtureBlueprint;
import materia.arch.ServiceFrameBlueprint;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.arch.WindowBlueprint;
import materia.building.BlueprintBomBridge;
import materia.building.BlueprintBomBridge.BlueprintBomOptions;
import materia.building.BuildingBudget;
import materia.building.KitLockfile;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingCli;
import materia.building.delivery.HousingTakeoff;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.framing.ConnectionAudit;
import materia.framing.PurlinRoof;
import materia.framing.ResolvedFraming;
import materia.framing.ShopPanels.LorryLimits;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.mep.MepIntent.CircuitIntent;
import materia.mep.MepIntent.MepEndpoint;
import materia.mep.MepIntent.MepPlanIntent;
import materia.mep.MepIntent.RoutingCorridor;
import materia.mep.MepRouter;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import std.document.DocumentVariant;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.schema.HxonDocument;
import std.test.Expect;

final t1Path = "../examples/housing-t1.hxon";
final t2Path = "../examples/housing-t2.hxon";
final t2PlanPath = "../examples/kits/casa-patio-t2-plan.hxon";
final t2ZRoofPath = "../examples/housing-t2-z-roof.hxon";
final t2WorkshopPath = "../examples/housing-t2-workshop.hxon";
final t3Path = "../examples/housing-t3.hxon";
final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final t2PlanEmbedded = Embed.text("../../examples/kits/casa-patio-t2-plan.hxon");
final t2Embedded = Embed.text("../../examples/housing-t2.hxon");

function approx(actual:Float, expected:Float, tol:Float = 1e-3):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

function loadT2WithSource(source:String, ?planOverride:String):Plan
  return FramingPipeline.loadWithImports(source, path -> switch path {
    case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    case "kits/casa-patio-t2-plan.hxon": Ok(planOverride ?? t2PlanEmbedded);
    default: Err('Missing import "$path"');
  }, extensions: MepAuthoring.extensions()).unwrap();

function clashList(plan:Plan):String
  return [for (c in ServiceReview.clashes(plan).unwrap()) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");

function codeFailures(plan:Plan):String {
  final rules = RuleResult.all(plan).unwrap();
  return [for (r in rules) if (r.status == RuleStatus.Fail) '${r.rule} (${r.subject}): ${r.found}'].join("; ");
}

function assertIdiomaticCanonicalText(text:String, label:String, expectMep:Bool = true):Void {
  Expect.that(!text.contains("serviceRun "),
    'Expected $label to use declarative mepCircuit/mepPipe (no manual serviceRun)');
  Expect.that(!text.contains("space.id_"),
    'Expected $label to use #id.field expressions instead of legacy space.id_* paths');
  if (expectMep) {
    Expect.that(!text.contains("variant "), 'Expected $label to be standalone (no variant patching)');
    Expect.that(text.contains("mepCircuit "), 'Expected $label to declare mepCircuit blocks');
    Expect.that(text.contains("mepPipe "), 'Expected $label to declare mepPipe blocks');
    Expect.that(text.contains("#a1.depth"), 'Expected $label to use native #id.field expressions');
  }
}

function assertCanonicalHouseIntegrity(path:String, maxLines:Int, expectedSteelKg:Float, expectedBudgetEur:Float,
    roomIds:Array<String>, expectedBedroomWindows:Int, ?extraTextPath:String):Plan {
  HouseFiles.ensureVirtualFs();
  final diskText = Files.readText(Path.of(path)).unwrap();
  final extraText = extraTextPath == null ? "" : Files.readText(Path.of(extraTextPath)).unwrap();
  final lineCount = diskText.trim().split("\n").length
    + (extraText == "" ? 0 : extraText.trim().split("\n").length);
  Expect.that(lineCount < maxLines, 'Expected $path < $maxLines lines, got $lineCount');
  Expect.that(diskText.contains('../../arch/examples/kits/casa-patio-lgs.hxon'),
    'Expected $path to import shared casa-patio-lgs.hxon kit');
  // Bedroom window type #fe3 is hoisted into casa-patio-lgs.hxon (never duplicated locally).
  Expect.that(!(diskText + "\n" + extraText).contains('windowType "Bedroom" #fe3'),
    'Expected $path to inherit #fe3 from casa-patio-lgs.hxon');
  assertIdiomaticCanonicalText(diskText + "\n" + extraText, path);

  final plan = FramingPipeline.loadFile(path, extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(plan.levels.length, 1);
  Expect.equal([for (s in plan.levels[0].spaces) s.id].join(","), roomIds.join(","));

  // Exact structural steel and budget baselines.
  final measures = HousingTakeoff.read(plan).unwrap();
  approx(measures.get("steel_kg"), expectedSteelKg, 0.002);

  // Confirm every bedroom window has the 1200x1400 (sill 850mm) daylight specification.
  var bedWindows = 0;
  for (w in plan.levels[0].walls) {
    for (o in w.openings) {
      if (o.kind == "window" && o.width == 1200 && o.height == 1400 && o.sill == 850) bedWindows++;
    }
  }
  Expect.equal(bedWindows, expectedBedroomWindows);

  // KitLockfile deterministic round-trip.
  final lockA = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final lockB = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(lockA, lockB);
  Expect.that(KitLockfile.verifyPlan(plan, lockA, domains: AecBuildingDefaults.domains()).unwrap().clean);

  // BuildingBudget: 0 unresolved items and exact baseline.
  final budget = BuildingBudget.compute(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.equal(budget.account.unresolved().length, 0);
  approx(budget.totalSteelKg, expectedSteelKg, 0.002);
  approx(budget.grandTotalIncVat, expectedBudgetEur, 0.05);

  // Framing & steel connection audit: zero errors, zero disconnected groups, zero isolated members.
  final framing = ResolvedFraming(plan.building);
  final audit = ConnectionAudit(framing);
  Expect.equal(audit.errors, 0);
  Expect.that(framing.cassettes.length > 0);
  Expect.that(audit.verifiedPins > 0);
  Expect.equal(audit.findings.count(f -> f.code == "DISCONNECTED_GROUP"), 0);
  Expect.equal(audit.findings.count(f -> f.code == "ISOLATED_MEMBER"), 0);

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

@:test function canonicalHouseT1BaselineAutoMepAndCompliance():Void {
  final t1 = assertCanonicalHouseIntegrity(t1Path, 360, 1992.043, 37178.86, ["a1", "a2", "a3", "a4", "a5"], 1);
  Expect.equal(t1.label, "Casa Pátio T1");
  Expect.equal(t1.components.length, 3);
  Expect.equal(t1.binding.value.wall.length, 7);
}

@:test function canonicalHouseT2BaselineAutoMepAndCompliance():Void {
  final t2 = assertCanonicalHouseIntegrity(t2Path, 440, 2673.367, 50297.41,
    ["a1", "a2", "a3", "a4", "a5", "a6"], 2, t2PlanPath);
  Expect.equal(t2.label, "Casa Pátio T2");

  // Exact opening count (6 doors + 6 windows) with only 6 structural wall overrides.
  var doors = 0;
  var windows = 0;
  for (w in t2.levels[0].walls) {
    for (o in w.openings) {
      if (o.kind == "door") doors++;
      else if (o.kind == "window") windows++;
    }
  }
  Expect.equal(doors, 6);
  Expect.equal(windows, 6);
  Expect.equal(t2.binding.value.wall.length, 6);
  Expect.equal(t2.components.length, 3);
}

@:test function canonicalHouseT3BaselineAutoMepAndCompliance():Void {
  final t3 = assertCanonicalHouseIntegrity(t3Path, 480, 3116.260, 57460.46,
    ["a1", "a7", "a2", "a3", "a4", "a5", "a8", "a6"], 3);
  Expect.equal(t3.label, "Casa Pátio T3");
  Expect.equal(t3.components.length, 3);
  Expect.equal(t3.binding.value.wall.length, 6);

  // Confirm RGEU art. 68 separate sanitary spaces rule actively passes for T3.
  final rules = RuleResult.all(t3).unwrap();
  Expect.that(rules.exists(r -> r.rule == "Instalações sanitárias separadas" && r.status == RuleStatus.Pass));
}

@:test function canonicalHousesNativeIdRefsAndFieldExpressionsPreserveProvenance():Void {
  HouseFiles.ensureVirtualFs();
  final cases = [
    {path: t1Path, baseLivingW: 7200, hasBed2: false, hasBed3: false, identifyMain: true},
    {path: t2Path, baseLivingW: 10800, hasBed2: true, hasBed3: false, identifyMain: false},
    {path: t3Path, baseLivingW: 8250, hasBed2: true, hasBed3: true, identifyMain: true}
  ];

  for (item in cases) {
    final plan = FramingPipeline.loadFile(item.path, extensions: MepAuthoring.extensions()).unwrap();

    // 1. Edit `#a2.width` from 3600mm -> 3900mm and verify transitive `#id.field` re-evaluation.
    final bedWidth = plan.binding.document.byId("a2")?.field("width");
    if (bedWidth == null) throw Exception('Missing #a2.width in ${item.path}');
    final editedBinding = plan.binding.edit([{field: bedWidth, value: Value.Number(3900.0, "length")}]).unwrap();
    final edited = FramingPipeline.resolve(editedBinding, extensions: MepAuthoring.extensions()).unwrap();
    final level = edited.levels[0];
    final living = level.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing a1");
    final hall = level.spaces.find(s -> s.id == "a3") ?? throw Exception("Missing a3");
    final bath = level.spaces.find(s -> s.id == "a4") ?? throw Exception("Missing a4");
    Expect.equal(living.width, item.baseLivingW + 300);
    Expect.equal(hall.x, 3900);
    Expect.equal(bath.x, 3900);
    if (item.hasBed2) {
      final bed2 = level.spaces.find(s -> s.id == "a6") ?? throw Exception("Missing a6");
      Expect.equal(bed2.x, hall.x + hall.width);
    }
    if (item.hasBed3) {
      final bed3 = level.spaces.find(s -> s.id == "a7") ?? throw Exception("Missing a7");
      Expect.equal(bed3.x, living.width);
    }

    // Window `#w_b1` (`along = (#a2.width - #fe3.width) / 2`) re-centers automatically to 1350mm!
    final bed1Win = [for (w in level.walls) for (o in w.openings) if (o.id == "w_b1") o][0];
    Expect.equal(bed1Win.along, 1350);

    // 2. Rename block label (`"Bedroom 1"` -> `"Primary Suite"`): `#id.field` expressions stay intact & resolved.
    final hdoc = HxonDocument(plan.binding);
    final renamed = hdoc.renameBlock("a2", "Primary Suite").unwrap();
    final renamedPlan = FramingPipeline.resolve(renamed.binding, extensions: MepAuthoring.extensions()).unwrap();
    final renamedBed = renamed.blockById("a2") ?? throw Exception('Missing #a2 in ${item.path}');
    Expect.equal(renamedBed.labels[0], "Primary Suite");
    Expect.equal(renamedPlan.levels[0].spaces.find(s -> s.id == "a1")?.width ?? 0, item.baseLivingW);
    Expect.that(renamed.owner("space.id_a2.width") == renamedBed);

    // 3. Re-identify `#a2` -> `#bed_main`: rewrites BOTH `#id` refs and `#id.field` expressions!
    if (item.identifyMain) {
      final reid = renamed.identifyBlock("a2", "bed_main").unwrap();
      Expect.that(reid.source.contains("#bed_main.width"));
      Expect.that(reid.source.contains("owner = #bed_main"));
      Expect.that(!reid.source.contains("#a2.width"));
      final reidPlan = FramingPipeline.resolve(reid.binding, extensions: MepAuthoring.extensions()).unwrap();
      approx(reidPlan.usableAreaM2(), plan.usableAreaM2(), 1e-6);
      Expect.equal(clashList(reidPlan), "");
    }
  }
}

@:test function canonicalHouseT2ZRoofAndWorkshopVariants():Void {
  HouseFiles.ensureVirtualFs();
  // Z-purlin roof variant composes cleanly via DocumentVariant over import-based housing-t2.hxon.
  final zText = Files.readText(Path.of(t2ZRoofPath)).unwrap();
  Expect.that(zText.trim().split("\n").length < 60);
  assertIdiomaticCanonicalText(zText, t2ZRoofPath, false);
  final zVariant = DocumentVariant.load(t2ZRoofPath).unwrap() ?? throw Exception("Expected Z-roof variant");
  Expect.that(zVariant.dependencies().exists(d -> d.endsWith("casa-patio-lgs.hxon")));
  Expect.that(zVariant.dependencies().exists(d -> d.endsWith("casa-patio-t2-plan.hxon")));

  final zPlan = BuildingCli.loadHouse(t2ZRoofPath).unwrap();
  Expect.equal(zPlan.label, "Casa Pátio T2 · Z purlin roof");
  Expect.equal(clashList(zPlan), "");
  Expect.equal(codeFailures(zPlan), "");

  final zFraming = ResolvedFraming(zPlan.building);
  Expect.equal(ConnectionAudit(zFraming).errors, 0);
  final zSteel = PurlinRoof.resolve(zPlan.building)[0];
  approx(zSteel.bay, 3600.0, 1e-6);
  Expect.equal(zSteel.parts.count(p -> p.role == "girder"), 2);
  Expect.equal(zSteel.parts.count(p -> p.role == "purlin"), 8);
  Expect.equal(zSteel.parts.count(p -> p.role == "post"), 6);
  Expect.equal(zSteel.parts.count(p -> p.role == "carrier"), 12);

  final zBudget = BuildingBudget.compute(zPlan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(zBudget.account.verifyComplete().isOk());
  Expect.equal(zBudget.account.unresolved().length, 0);
  final zLock = KitLockfile.capturePlan(zPlan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(KitLockfile.verifyPlan(zPlan, zLock, domains: AecBuildingDefaults.domains()).unwrap().clean);

  // Workshop panel + Z-purlin roof variant: 23 lorry-safe shop panels + 2 IPE160 girders + 0 clashes!
  final wText = Files.readText(Path.of(t2WorkshopPath)).unwrap();
  Expect.that(wText.trim().split("\n").length <= 10);
  final wPlan = BuildingCli.loadHouse(t2WorkshopPath).unwrap();
  Expect.equal(clashList(wPlan), "");
  Expect.equal(codeFailures(wPlan), "");

  final wFraming = ResolvedFraming(wPlan.building);
  Expect.equal(ConnectionAudit(wFraming).errors, 0);
  final panels = ShopPanel.all(wFraming).unwrap();
  final lorry = LorryLimits();
  Expect.equal(panels.length, 23);
  Expect.that(!panels.exists(p -> lorry.carry(p.length, p.height, p.thickness) == "OVERSIZE"));

  final wSteel = PurlinRoof.resolve(wPlan.building)[0];
  Expect.equal(wSteel.parts.count(p -> p.role == "girder"), 2);
  Expect.equal(wSteel.parts.count(p -> p.role == "purlin"), 8);
  final wBudget = BuildingBudget.compute(wPlan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(wBudget.account.verifyComplete().isOk());
  Expect.equal(wBudget.account.unresolved().length, 0);
}

@:test function canonicalHouseDeclarativeMepMergesWithManualServiceRunOverride():Void {
  final insertAt = t2Embedded.find('  wall "South 1" #w_south');
  Expect.that(insertAt != null);
  final head = insertAt == null ? t2Embedded : t2Embedded.slice(t2Embedded.startIndex(), insertAt);
  final tail = insertAt == null ? "" : t2Embedded.slice(insertAt);
  final manualOverride =
    '  servicePoint "Kitchen extract in" #ex_in { space = #a1 x = 1580mm y = 3900mm height = 2500mm }\n'
    + '  servicePoint "Kitchen extract out" #ex_out { space = #a1 x = 1580mm y = 3900mm height = 2900mm }\n'
    + '  serviceRun "Kitchen extract" #sr_ext { system = "extract" diameter = 100mm path = [#ex_in, #ex_out] }\n';
  final plan = loadT2WithSource(head + manualOverride + tail);
  final segs = ServiceLayout.resolve(plan).unwrap();
  Expect.that(segs.exists(s -> s.id == "sr_ext" && s.system == "extract" && s.diameter == 100));
  Expect.that(segs.exists(s -> s.system == "electrical"));
  Expect.that(segs.exists(s -> s.system == "telecom"));
  Expect.that(segs.exists(s -> s.system == "waste"));
  Expect.equal(clashList(plan), "");
}

@:test function canonicalHouseAdr006LockfileAndBomReconciliation():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile(t2Path, extensions: MepAuthoring.extensions()).unwrap();
  final pins = KitLockfile.pinsFromPlan(plan, domains: AecBuildingDefaults.domains()).unwrap();

  function countKind(id:String):Int return pins.count(p -> p.blueprint.componentId == id);
  Expect.equal(countKind(WindowBlueprint.ID), 6);
  Expect.equal(countKind(DoorBlueprint.ID), 6);
  Expect.equal(countKind(ElectricalCabinetBlueprint.ID), 3);
  Expect.equal(countKind(HvacUnitBlueprint.ID), 2);
  Expect.equal(countKind(SanitaryFixtureBlueprint.ID), 5);
  Expect.equal(countKind(KitchenCabinetBlueprint.ID), 8);
  Expect.equal(countKind(ServiceFrameBlueprint.ID), 1);
  Expect.equal(pins.length, 31);

  Expect.that(pins.exists(p -> p.id == "10/component/c_ac_liv"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_ited_ati"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_sf_bath"));

  final lockA = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final lockB = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(lockA, lockB);
  final cleanReport = KitLockfile.verifyPlan(plan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 31);

  final mutated = loadT2WithSource(t2Embedded,
    t2PlanEmbedded.replace("value = 12000", "value = 18000"));
  final drift = KitLockfile.verifyPlan(mutated, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(!drift.clean);
  Expect.equal(drift.drifted().length, 1);
  Expect.equal(drift.drifted()[0].id, "10/component/c_ac_liv");
  Expect.equal(drift.cleanEntries().length, 30);

  final upgraded = KitLockfile.upgradePlan(mutated, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(upgraded.updatedIds.length, 1);
  Expect.equal(upgraded.updatedIds[0], "10/component/c_ac_liv");
  Expect.that(KitLockfile.verifyPlan(mutated, upgraded.lockSource,
    domains: AecBuildingDefaults.domains()).unwrap().clean);

  final opts = BlueprintBomOptions({
    domains: AecBuildingDefaults.domains(),
    supplyLines: [
      WindowBlueprint.ID => "LOT-WINDOWS",
      DoorBlueprint.ID => "LOT-DOORS",
      ElectricalCabinetBlueprint.ID => "LOT-ELEC-ITED",
      HvacUnitBlueprint.ID => "LOT-HVAC",
      SanitaryFixtureBlueprint.ID => "LOT-SANITARY",
      KitchenCabinetBlueprint.ID => "LOT-KITCHEN",
      ServiceFrameBlueprint.ID => "LOT-PREFAB-SF"
    ],
    includedOwners: [
      "10/component/c_sf_bath/basin" => "LOT-PREFAB-SF",
      "10/component/c_sf_bath/wc" => "LOT-PREFAB-SF"
    ],
    revision: "t2-R1"
  });
  final account = BlueprintBomBridge.fromPlan(plan, opts).unwrap();
  Expect.that(account.verifyComplete().isOk());
  Expect.equal(account.items.length, 33);
  Expect.equal((account.byPath("10/component/c_sf_bath") ?? throw Exception("Missing c_sf_bath")).status,
    SupplyStatus.Supplied("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/basin") ?? throw Exception("Missing basin")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/wc") ?? throw Exception("Missing wc")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  approx(account.total("un", QuantityBasis.Net), 12.0);
  approx(account.total("ea", QuantityBasis.Net), 19.0);
}

@:test function canonicalHouseZPurlinRoofClearsGirdersWithZeroClashes():Void {
  HouseFiles.ensureVirtualFs();
  final zPlan = BuildingCli.loadHouse(t2ZRoofPath).unwrap();
  final zFraming = ResolvedFraming(zPlan.building);

  // Confirm both IPE160 girders resolved cleanly over the house's interior walls.
  final purlins = PurlinRoof.resolve(zPlan.building)[0];
  final girders = purlins.parts.filter(p -> p.role == "girder");
  Expect.equal(girders.length, 2);

  // Route an explicit cross-girder MEP intent over the Z-purlin roof: automatically hops girders with 0 clashes!
  final zIntent = MepPlanIntent([
    MepEndpoint.inSpace("zt_w", "electrical", "board", {
      spaceId: "a1",
      xMm: 2500.0,
      yMm: 3050.0,
      zMm: -230.0,
      fromCeiling: true
    }, {label: "Loft trunk west"}),
    MepEndpoint.inSpace("zt_e", "electrical", "appliance", {
      spaceId: "a1",
      xMm: 8500.0,
      yMm: 3050.0,
      zMm: -230.0,
      fromCeiling: true
    }, {
      label: "Loft trunk east",
      circuit: "04"
    }),
    MepEndpoint.inSpace("zt_w2", "electrical", "board", {
      spaceId: "a1",
      xMm: 2500.0,
      yMm: 3300.0,
      zMm: -230.0,
      fromCeiling: true
    }, {label: "Loft lights west"}),
    MepEndpoint.inSpace("zt_b2", "electrical", "light", {
      spaceId: "a6",
      xMm: 1800.0,
      yMm: 2100.0,
      zMm: 0.0,
      fromCeiling: true
    }, {
      label: "Bed 2 light",
      circuit: "01"
    })
  ], [
    CircuitIntent("z_span", "electrical", "zt_w", ["zt_e"], 20.0, LoftTrunk(-230.0, 30.0), "Living loft span",
      "04"),
    CircuitIntent("z_lights", "electrical", "zt_w2", ["zt_b2"], 20.0, LoftTrunk(-230.0, 30.0), "Bedroom 2 light",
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
