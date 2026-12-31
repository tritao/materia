import materia.cad.authoring.CadPartFormatProvider;
import materia.building.delivery.AecBuildingDefaults;
import materia.arch.AecComponentRegistry;
import materia.arch.DoorBlueprint;
import materia.arch.ElectricalCabinetBlueprint;
import materia.arch.HvacUnitBlueprint;
import materia.arch.Plan;
import materia.arch.SanitaryFixtureBlueprint;
import materia.arch.ServiceFrameBlueprint;
import materia.arch.WindowBlueprint;
import materia.building.BlueprintBomBridge;
import materia.building.BlueprintBomBridge.BlueprintBomOptions;
import materia.building.BlueprintBomBridge.BlueprintEntry;
import materia.building.KitLockfile;
import materia.building.KitLockfile.KitBlueprintPin;
import materia.building.KitLockfile.KitLockStatus;
import materia.building.WallLiningBudget;
import materia.building.WallLiningBudget.BoardOfferSpec;
import materia.building.WallLiningBudget.LayerLabourRates;
import materia.building.WallLiningBudget.WallLiningConfig;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.project.authoring.ComponentLockfile;
import std.document.DocumentVariant;
import std.expression.Value;
import std.test.Expect;
import std.time.DateTime;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyCatalog;

final wallFinishesSource = Embed.text("../../../arch/examples/wall-finishes.hxon");
final cleanKitHouseSource = Embed.text("../../../arch/examples/clean-kit-house.hxon");
final casaPatioKitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final housingT2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
final housingT2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final housingPanelsSource = Embed.text("../../../framing/examples/housing-panels.hxon");
final housingT2PanelsSource = Embed.text("../../../framing/examples/housing-t2-panels.hxon");

function approx(actual:Float, expected:Float, tol:Float = 1e-3):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

function loadExampleCatalog():SupplyCatalog {
  final main = Embed.text("../../../../core/supply/examples/supplies.hxon");
  return SupplyCatalog.load(main, path -> switch path {
    case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
    case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
    default: Err('Missing $path');
  }).unwrap();
}

function claddingDescriptor(version:String = "1.0", thicknessMm:Float = 18.0):ComponentDescriptor {
  return ComponentDescriptor({
    id: "archkit.cladding-panel",
    label: "Exterior Cladding Panel",
    version: version,
    sourceKind: Code
  }, [
    InputSpec("area", "Float", Number(6.0, ""), "m²", ParameterHints([], 0.5, 100.0))
  ], [], (inputs, _) -> {
    final area = switch inputs.get("area") {
      case Number(n, _): n;
      default: 6.0;
    };
    Ok(Blueprint("archkit.cladding-panel", version, Blueprint.featuresBody([
      BlueprintFeature("panel", "box", [
        "x" => Number(2000.0, "length"),
        "y" => Number(thicknessMm, "length"),
        "z" => Number(3000.0, "length")
      ])
    ]), [], [
      BlueprintFacet("archkit.supply", [
        "partNumber" => Text("CLAD-CEDAR-18"),
        "description" => Text("Cedar Cladding 18mm"),
        "quantity" => Number(area, ""),
        "unit" => Text("m²"),
        "basis" => Text("net")
      ])
    ], []));
  });
}

function facadeModuleDescriptor(version:String = "1.0", winOp:String = "tilt-and-turn"):ComponentDescriptor {
  return ComponentDescriptor({
    id: "archkit.facade-module",
    label: "Prefab Facade Module",
    version: version,
    sourceKind: Assembly
  }, [], [],
    (_, _) -> {
      final winInputs:Map<String, Value> = [
        "width" => Number(1200.0, "length"),
        "height" => Number(1200.0, "length"),
        "operation" => Text(winOp)
      ];
      final cladInputs:Map<String, Value> = ["area" => Number(7.5, "")];
      Ok(Blueprint("archkit.facade-module", version, SubAssembly([
        BlueprintChild("cladding", "archkit.cladding-panel", "1.0", cladInputs, BlueprintPose.identity()),
        BlueprintChild("win_south", WindowBlueprint.ID, WindowBlueprint.VERSION, winInputs,
          BlueprintPose.translate(1000, 0, 900))
      ]), [], [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Text("MOD-SEAL-KIT"),
          "description" => Text("Facade Gasket Kit"),
          "quantity" => Number(1.0, ""),
          "unit" => Text("lot"),
          "basis" => Text("lot")
        ])
      ], []));
    });
}

function requireItem(account:QuantityAccount, path:String):AccountedItem
  return account.byPath(path) ?? throw Exception('Missing accounted item "$path"');

// ============================================================================
// 1. BlueprintBomBridge Tests
// ============================================================================

@:test function blueprintBomBridgeMapsWindowAndRecursiveSubAssembly():Void {
  final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  reg.register(claddingDescriptor()).unwrap();
  reg.register(facadeModuleDescriptor("1.0", "tilt-and-turn")).unwrap();
  final catalog = loadExampleCatalog();

  // Direct WindowBlueprint (tilt-and-turn 1200x1200) resolves against supplies.hxon #window.
  final winDesc = WindowBlueprint.descriptor();
  final tiltWin = winDesc.build([
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "operation" => Text("tilt-and-turn")
  ], WindowBlueprint.host(240.0)).unwrap();
  final fixedWin = winDesc.build([
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "operation" => Text("fixed")
  ], WindowBlueprint.host(240.0)).unwrap();

  final winAccount = BlueprintBomBridge.fromBlueprints([
    BlueprintEntry("openings/w_tilt", tiltWin),
    BlueprintEntry("openings/w_fixed", fixedWin)
  ], BlueprintBomOptions({
    catalog: catalog,
    revision: "R1"
  })).unwrap();

  Expect.equal(requireItem(winAccount, "openings/w_tilt").status, SupplyStatus.Supplied("window"));
  Expect.equal(requireItem(winAccount, "openings/w_fixed").status, SupplyStatus.Unresolved);
  Expect.equal(winAccount.unresolved().length, 1);
  Expect.that(winAccount.verifyComplete().isErr());

  // Recursive SubAssembly blueprint produces deterministic hierarchical physical paths.
  final modBp = reg.resolve("archkit.facade-module").unwrap().build(Map(), Map()).unwrap();
  final supplyLines = ["CLAD-CEDAR-18" => "SUP-CLAD", "MOD-SEAL-KIT" => "SUP-SEAL"];
  final opts = BlueprintBomOptions({
    registry: reg,
    host: WindowBlueprint.host(240.0),
    catalog: catalog,
    supplyLines: supplyLines,
    revision: "R2"
  });
  final subAccount = BlueprintBomBridge.fromBlueprint(modBp, opts, "facade_east").unwrap();

  Expect.that(subAccount.verifyComplete().isOk());
  Expect.equal(requireItem(subAccount, "facade_east").status, SupplyStatus.Supplied("SUP-SEAL"));
  Expect.equal(requireItem(subAccount, "facade_east").quantity.basis, QuantityBasis.Lot);
  Expect.equal(requireItem(subAccount, "facade_east/cladding").status, SupplyStatus.Supplied("SUP-CLAD"));
  approx(requireItem(subAccount, "facade_east/cladding").quantity.amount, 7.5);
  Expect.equal(requireItem(subAccount, "facade_east/cladding").quantity.unit, "m²");
  Expect.equal(requireItem(subAccount, "facade_east/win_south").status, SupplyStatus.Supplied("window"));
  approx(subAccount.total("un", QuantityBasis.Net), 1.0);
  approx(subAccount.total("m²", QuantityBasis.Net), 7.5);
  approx(subAccount.total("lot", QuantityBasis.Lot), 1.0);

  // Duplicate physical paths are rejected.
  Expect.that(BlueprintBomBridge.fromBlueprints([
    BlueprintEntry("openings/dup", tiltWin),
    BlueprintEntry("openings/dup", fixedWin)
  ]).isErr());

  // Duplicate child IDs inside a SubAssembly are rejected.
  final dupSub = Blueprint("archkit.dup-sub", "1.0", SubAssembly([
    BlueprintChild("same", "archkit.cladding-panel", "1.0", Map(), BlueprintPose.identity()),
    BlueprintChild("same", "archkit.cladding-panel", "1.0", Map(), BlueprintPose.translate(100, 0, 0))
  ]), [], [], []);
  Expect.that(BlueprintBomBridge.fromBlueprint(dupSub, opts, "dup").isErr());
}

@:test function blueprintBomBridgeReconcilesComponentAssemblyAndBomItems():Void {
  final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  reg.register(claddingDescriptor()).unwrap();
  final catalog = loadExampleCatalog();

  var source = 'assembly "Garden Wall" {\n  length_unit = "mm"\n}\n';
  source = ComponentAssembly.insertComponent(source, reg, WindowBlueprint.ID, "South Window",
    InsertComponentOptions("w1", "win", null, null, null, 0, 0, 0, 0, 0, 0, [
      "width" => Number(1200.0, "length"),
      "height" => Number(1200.0, "length"),
      "operation" => Text("tilt-and-turn")
    ], WindowBlueprint.host(240.0))).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "archkit.cladding-panel", "Cladding",
    InsertComponentOptions("c1", "clad", null, null, null, 0, 0, 0, 0, 0, 0, [
      "area" => Number(12.0, "")
    ])).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "Window Foam Tape", "TAPE-EPDM-20", 14.0, {
    unit: "m",
    category: "sealant",
    manufacturer: "Soudal",
    forOccurrence: "w1",
    id: "tape1"
  }).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "Stainless Screws Box", "SCR-A4-50", 2.0, {
    unit: "box",
    category: "fastener",
    manufacturer: "Hilti",
    id: "screws1"
  }).unwrap().source;

  final evaluated = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!evaluated.hasErrors());

  // Without explicit lines for cladding & bomItems, those surface as Unresolved while window matches catalog.
  final partial = BlueprintBomBridge.fromAssembly(evaluated, BlueprintBomOptions({catalog: catalog})).unwrap();
  Expect.equal(requireItem(partial, "Garden_Wall/w1").status, SupplyStatus.Supplied("window"));
  Expect.equal(requireItem(partial, "Garden_Wall/c1").status, SupplyStatus.Unresolved);
  Expect.equal(requireItem(partial, "Garden_Wall/w1/bom/tape1").status, SupplyStatus.Unresolved);
  Expect.equal(requireItem(partial, "Garden_Wall/bom/screws1").status, SupplyStatus.Unresolved);
  Expect.equal(partial.unresolved().length, 3);
  Expect.that(partial.verifyComplete().isErr());

  // Supplying the remaining lines (and marking screws Included under window line) reconciles cleanly!
  final fullOpts = BlueprintBomOptions({
    catalog: catalog,
    supplyLines: [
      "CLAD-CEDAR-18" => "LINE-CLAD",
      "TAPE-EPDM-20" => "LINE-TAPE"
    ],
    includedOwners: ["SCR-A4-50" => "window"],
    revision: "R3"
  });
  final full = BlueprintBomBridge.fromAssembly(evaluated, fullOpts).unwrap();
  Expect.that(full.verifyComplete().isOk());
  Expect.equal(requireItem(full, "Garden_Wall/c1").status, SupplyStatus.Supplied("LINE-CLAD"));
  Expect.equal(requireItem(full, "Garden_Wall/w1/bom/tape1").status, SupplyStatus.Supplied("LINE-TAPE"));
  Expect.equal(requireItem(full, "Garden_Wall/bom/screws1").status, SupplyStatus.Included("window"));
  approx(full.total("m", QuantityBasis.Net), 14.0);
  approx(full.total("m²", QuantityBasis.Net), 12.0);
}

// ============================================================================
// 2. KitLockfile Pinning, Drift Detection & Upgrade Tests
// ============================================================================

@:test function kitLockfileGeneratesVerifiesDetectsDriftAndUpgrades():Void {
  final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  reg.register(claddingDescriptor("1.0", 18.0)).unwrap();

  final winDesc = reg.resolve(WindowBlueprint.ID).unwrap();
  final cladDesc = reg.resolve("archkit.cladding-panel").unwrap();

  final winBp1 = winDesc.build([
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "operation" => Text("tilt-and-turn")
  ], WindowBlueprint.host(240.0)).unwrap();
  final cladBp1 = cladDesc.build(["area" => Number(8.0, "")], Map()).unwrap();

  final pinsA = [
    KitBlueprintPin("win_south", winBp1, Code, WindowBlueprint.ID),
    KitBlueprintPin("clad_east", cladBp1, Code, "archkit.cladding-panel")
  ];
  final pinsB = [pinsA[1], pinsA[0]];

  // Capture is deterministic regardless of input ordering and parses cleanly with ComponentLockfile.parse.
  final lockA = KitLockfile.captureBlueprints(pinsA, reg).unwrap();
  final lockB = KitLockfile.captureBlueprints(pinsB, reg).unwrap();
  Expect.equal(lockA, lockB);
  final parsed = ComponentLockfile.parse(lockA).unwrap();
  Expect.equal(parsed.packages.length, 2);
  Expect.equal(parsed.occurrences.length, 2);

  // Verify clean against unchanged pins and live registry.
  final cleanReport = KitLockfile.verify(lockA, pinsA, reg).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 2);
  Expect.that(cleanReport.report().contains("Lockfile clean"));

  // Parameter mutation on win_south -> Drifted with exact old vs new hashes; clad_east stays Clean.
  final winBpMutated = winDesc.build([
    "width" => Number(1500.0, "length"),
    "height" => Number(1200.0, "length"),
    "operation" => Text("tilt-and-turn")
  ], WindowBlueprint.host(240.0)).unwrap();
  final paramDrift = KitLockfile.verify(lockA, [
    KitBlueprintPin("win_south", winBpMutated, Code, WindowBlueprint.ID),
    pinsA[1]
  ], reg).unwrap();
  Expect.that(!paramDrift.clean);
  Expect.equal(paramDrift.drifted().length, 1);
  Expect.equal(paramDrift.drifted()[0].id, "win_south");
  Expect.equal(paramDrift.drifted()[0].lockedHash ?? "", winBp1.hash());
  Expect.equal(paramDrift.drifted()[0].actualHash ?? "", winBpMutated.hash());
  Expect.that(paramDrift.drifted()[0].lockedHash != paramDrift.drifted()[0].actualHash);
  Expect.equal(paramDrift.cleanEntries().length, 1);

  // Silent same-version generator drift on cladding (thickness 18mm -> 22mm at version 1.0).
  final driftedReg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  driftedReg.register(claddingDescriptor("1.0", 22.0)).unwrap();
  final cladBpSilentDrift = driftedReg.resolve("archkit.cladding-panel").unwrap().build([
    "area" => Number(8.0, "")
  ], Map()).unwrap();
  final genDrift = KitLockfile.verify(lockA, [
    pinsA[0],
    KitBlueprintPin("clad_east", cladBpSilentDrift, Code, "archkit.cladding-panel")
  ], driftedReg).unwrap();
  Expect.that(!genDrift.clean);
  Expect.equal(genDrift.drifted().length, 1);
  Expect.equal(genDrift.drifted()[0].id, "clad_east");
  Expect.equal(genDrift.drifted()[0].lockedHash ?? "", cladBp1.hash());
  Expect.equal(genDrift.drifted()[0].actualHash ?? "", cladBpSilentDrift.hash());

  // Missing + Added detection.
  final missingAndAdded = KitLockfile.verify(lockA, [
    pinsA[0],
    KitBlueprintPin("win_north", winBpMutated, Code, WindowBlueprint.ID)
  ], reg).unwrap();
  Expect.that(!missingAndAdded.clean);
  Expect.equal(missingAndAdded.missing().length, 1);
  Expect.equal(missingAndAdded.missing()[0].id, "clad_east");
  Expect.equal(missingAndAdded.added().length, 1);
  Expect.equal(missingAndAdded.added()[0].id, "win_north");

  // Upgrade cleanly updates drifted + added + removed pins and passes verification.
  final upgraded = KitLockfile.upgrade(lockA, [
    KitBlueprintPin("win_south", winBpMutated, Code, WindowBlueprint.ID),
    KitBlueprintPin("win_north", winBp1, Code, WindowBlueprint.ID)
  ], reg).unwrap();
  Expect.equal(upgraded.updatedIds.length, 1);
  Expect.equal(upgraded.updatedIds[0], "win_south");
  Expect.equal(upgraded.addedIds.length, 1);
  Expect.equal(upgraded.addedIds[0], "win_north");
  Expect.equal(upgraded.removedIds.length, 1);
  Expect.equal(upgraded.removedIds[0], "clad_east");
  Expect.that(KitLockfile.verify(upgraded.lockSource, [
    KitBlueprintPin("win_south", winBpMutated, Code, WindowBlueprint.ID),
    KitBlueprintPin("win_north", winBp1, Code, WindowBlueprint.ID)
  ], reg).unwrap().clean);

  // Plan-level pinning on wall-finishes.hxon (captures window #b4 and detects plan edit drift).
  final plan = Plan.load(wallFinishesSource).unwrap();
  final planLock = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(KitLockfile.verifyPlan(plan, planLock, domains: AecBuildingDefaults.domains()).unwrap().clean);
  final widerPlan = Plan.load(wallFinishesSource.replace("width = 1500mm", "width = 1800mm")).unwrap();
  final widerReport = KitLockfile.verifyPlan(widerPlan, planLock, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(!widerReport.clean);
  Expect.equal(widerReport.drifted().length, 1);
  Expect.equal(widerReport.drifted()[0].id, "10/b3/b4");
  final upgradedPlan = KitLockfile.upgradePlan(widerPlan, planLock, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(KitLockfile.verifyPlan(widerPlan, upgradedPlan.lockSource,
    domains: AecBuildingDefaults.domains()).unwrap().clean);
}

// ============================================================================
// 3. WallLiningBudget Tests
// ============================================================================

@:test function wallLiningBudgetComputesRealMaterialsSheetsLabourAndReconciles():Void {
  final plan = Plan.load(wallFinishesSource).unwrap();
  final catalog = loadExampleCatalog();
  final today = DateTime.parseIso("2026-12-24").unwrap();

  // wall-finishes.hxon has two rooms:
  //   Studio #a1: 1 layer Plaster (Gypsum 12mm), net face area around 2 doors
  //   Kitchen #a2: 2 layers Plaster (Gypsum 12mm) + Porcelain (Tile 8mm), net face area around window + door
  final studioFinish = plan.building.wallFinishes.get("a1");
  final kitchenFinish = plan.building.wallFinishes.get("a2");
  Expect.that(studioFinish != null && kitchenFinish != null);
  final studioNetM2 = (studioFinish?.area ?? 0.0) / 1e6;
  final kitchenNetM2 = (kitchenFinish?.area ?? 0.0) / 1e6;
  Expect.that(studioNetM2 > 20.0 && studioNetM2 < 45.0);
  Expect.that(kitchenNetM2 > 20.0 && kitchenNetM2 < 45.0);

  // Explicit tile board spec for Porcelain; Plaster uses SupplyCatalog's #board (1200x2500mm, €7.38 inc 23% VAT + €60 freight).
  final tileBoard = BoardOfferSpec("tile-pack", "Porcelain Wall Tile", "Box 1.44m2", "Tile Co", 600, 1200, 2,
    36.0, 23.0, 0.0, 1);
  final config = WallLiningConfig({
    rates: LayerLabourRates(14.0, 6.0, 8.0),
    materialRates: ["Porcelain" => LayerLabourRates(28.0, 4.0, 0.0)],
    materialBoards: ["Porcelain" => tileBoard],
    materialProducts: ["Plaster" => "board"],
    cutWastePercent: 10.0,
    labourVatPercent: 23.0,
    fallbackToAnyBoardOffer: false,
    extraLossAllowancePercent: 0.0,
    revision: "R-lining",
    option: "standard"
  });

  final budget = WallLiningBudget.compute(plan, config, catalog, today).unwrap();

  // 3 room-layer rows (a1 Plaster, a2 Plaster, a2 Porcelain), 2 pooled materials, 2 rooms.
  Expect.equal(budget.roomLayers.length, 3);
  Expect.equal(budget.byMaterial.length, 2);
  Expect.equal(budget.byRoom.length, 2);

  final plaster = budget.byMaterial.find(m -> m.material == "Plaster")
    ?? throw Exception("Missing Plaster rollup");
  final porcelain = budget.byMaterial.find(m -> m.material == "Porcelain")
    ?? throw Exception("Missing Porcelain rollup");

  // Exact net area check (openings subtracted cleanly!).
  final expectedPlasterNet = studioNetM2 + kitchenNetM2;
  approx(plaster.netAreaM2, expectedPlasterNet, 1e-4);
  approx(porcelain.netAreaM2, kitchenNetM2, 1e-4);

  // Exact sheet count + waste % check for Plaster (1200x2500 = 3.0 m²/sheet, 10% cut waste).
  final expectedPlasterSheets = Math.ceil(expectedPlasterNet * 1.10 / 3.0 - 1e-9);
  Expect.equal(plaster.orderedSheets, expectedPlasterSheets);
  approx(plaster.orderedAreaM2, expectedPlasterSheets * 3.0, 1e-4);
  approx(plaster.wastePercent, (expectedPlasterSheets * 3.0 - expectedPlasterNet) / expectedPlasterNet * 100.0, 0.02);

  // Cover height joint check: Studio clear lining height is 2290mm (<= 2500mm -> no joint),
  // Kitchen clear lining height is > 2500mm (> 2500mm -> needs horizontal joint!).
  final a1Plaster = budget.roomLayers.find(r -> r.roomId == "a1" && r.material == "Plaster")
    ?? throw Exception("Missing a1 Plaster");
  final a2Plaster = budget.roomLayers.find(r -> r.roomId == "a2" && r.material == "Plaster")
    ?? throw Exception("Missing a2 Plaster");
  Expect.that(!a1Plaster.needsHorizontalJoint);
  Expect.that(a2Plaster.needsHorizontalJoint);
  Expect.that(plaster.needsHorizontalJoint);

  // Delivered materials cost from SupplyCatalog: packs * (7.38/1.23 = 6.0) + 60 freight, plus 23% VAT.
  final expectedPlasterMatEx = (expectedPlasterSheets * 6.0 + 60.0).roundTo(2);
  approx(plaster.materialsExVat, expectedPlasterMatEx, 0.02);
  approx(plaster.materialsTotal, expectedPlasterMatEx * 1.23, 0.02);

  // Labour breakdown check: Plaster = (14 + 6 + 8) €/m² ex-VAT; Porcelain = (28 + 4 + 0) €/m² ex-VAT.
  approx(plaster.installLabour, expectedPlasterNet * 14.0, 0.02);
  approx(plaster.tapeJointLabour, expectedPlasterNet * 6.0, 0.02);
  approx(plaster.paintLabour, expectedPlasterNet * 8.0, 0.02);
  approx(plaster.labourTotal, (plaster.installLabour + plaster.tapeJointLabour + plaster.paintLabour) * 1.23, 0.02);
  approx(porcelain.paintLabour, 0.0, 1e-6);
  approx(porcelain.installLabour, kitchenNetM2 * 28.0, 0.02);

  // SupplyAccounting QuantityAccount reconciliation: Ordered sheets Supplied, Net room areas Included!
  Expect.that(budget.account.verifyComplete().isOk());
  approx(budget.account.total("m²", QuantityBasis.Ordered), plaster.orderedAreaM2 + porcelain.orderedAreaM2, 1e-4);
  Expect.equal(requireItem(budget.account, "lining/ordered/plaster").status, SupplyStatus.Supplied("board"));
  Expect.equal(requireItem(budget.account, "lining/room/a1/e61").status, SupplyStatus.Included("board"));
  Expect.equal(requireItem(budget.account, "lining/room/a2/e71").status, SupplyStatus.Included("board"));
  Expect.equal(requireItem(budget.account, "lining/room/a2/e72").status, SupplyStatus.Included("tile-pack"));
  Expect.equal(requireItem(budget.account, "lining/labour/porcelain/paint").status, SupplyStatus.NotSupplied);

  // Reject double-counted loss allowance on top of Ordered full sheets!
  final doubledConfig = WallLiningConfig({
    rates: LayerLabourRates(14.0, 6.0, 8.0),
    materialRates: ["Porcelain" => LayerLabourRates(28.0, 4.0, 0.0)],
    materialBoards: ["Porcelain" => tileBoard],
    materialProducts: ["Plaster" => "board"],
    cutWastePercent: 10.0,
    labourVatPercent: 23.0,
    fallbackToAnyBoardOffer: false,
    extraLossAllowancePercent: 10.0
  });
  Expect.that(WallLiningBudget.compute(plan, doubledConfig, catalog, today).isErr());

  // Unresolved material when catalog has no matching offer and fallback is disabled.
  final unresolvedConfig = WallLiningConfig({
    materialProducts: ["Plaster" => "board"],
    cutWastePercent: 10.0,
    labourVatPercent: 23.0,
    fallbackToAnyBoardOffer: false
  });
  final unresolvedBudget = WallLiningBudget.compute(plan, unresolvedConfig, catalog, today).unwrap();
  Expect.equal(unresolvedBudget.account.unresolved().length, 1);
  Expect.equal(unresolvedBudget.account.unresolved()[0].path, "lining/room/a2/e72");
  Expect.that(unresolvedBudget.account.verifyComplete().isErr());

  // CSV and summary formatting checks.
  final csv = budget.csv();
  Expect.that(csv.contains('room_layer,"10","a1","Studio","Plaster"'));
  Expect.that(csv.contains('material_total,,,,"Plaster"'));
  Expect.that(csv.contains("grand_total,"));
  final sum = budget.summary();
  Expect.that(sum.contains("Wall-linings budget"));
  Expect.that(sum.contains("Plaster"));
  Expect.that(sum.contains("Porcelain"));
}

@:test function kitLockfileAssemblyCaptureVerifyAndUpgrade():Void {
  final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  reg.register(claddingDescriptor("1.0", 18.0)).unwrap();
  reg.register(claddingDescriptor("2.0", 24.0)).unwrap();

  var source = 'assembly "Facade Kit" {\n  length_unit = "mm"\n}\n';
  source = ComponentAssembly.insertComponent(source, reg, "archkit.cladding-panel", "West Cladding",
    InsertComponentOptions("c1", "clad", "1.0", null, null, 0, 0, 0, 0, 0, 0, [
      "area" => Number(10.0, "")
    ])).unwrap().source;

  final evaluated = ComponentAssembly.open(source, reg).unwrap();
  final lockSource = KitLockfile.captureAssembly(evaluated).unwrap();
  final clean = KitLockfile.verifyAssembly(evaluated, lockSource).unwrap();
  Expect.that(clean.clean);
  Expect.equal(clean.cleanEntries().length, 1);

  // Silent same-version generator drift detected via verifyAssembly.
  final driftedReg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
  driftedReg.register(claddingDescriptor("1.0", 20.0)).unwrap();
  final driftedEval = ComponentAssembly.open(source, driftedReg).unwrap();
  final driftReport = KitLockfile.verifyAssembly(driftedEval, lockSource).unwrap();
  Expect.that(!driftReport.clean);
  Expect.equal(driftReport.drifted().length, 1);
  Expect.equal(driftReport.drifted()[0].id, "c1");

  // Explicit version upgrade 1.0 -> 2.0 produces a clean upgraded lockfile.
  final transition = KitLockfile.upgradeAssembly(source, lockSource, reg, "archkit.cladding-panel", "2.0").unwrap();
  Expect.equal(transition.previousVersion, "1.0");
  Expect.equal(transition.targetVersion, "2.0");
  final afterEval = ComponentAssembly.open(transition.assemblySource, reg).unwrap();
  Expect.that(KitLockfile.verifyAssembly(afterEval, transition.lockSource).unwrap().clean);
}

@:test function wallLiningBudgetSyntheticMultiRoomHouseReflectsOpeningsAndMerges():Void {
  final baseHouse =
    'Building "Multi-room Test" #1 {
  exterior = "e0" partition = "e3"
  assembly "Exterior" #e0 { layer "Block" #e01 { thickness = 200mm } }
  assembly "Partition" #e3 { layer "Stud" #e31 { thickness = 100mm } }
  material "Gypsum" #m1 { color = "#EFEFEF" density = 900 }
  assembly "Drywall" #e6 { layer "Board" #e61 { thickness = 12mm material = "m1" } }
  level "Ground" #10 {
    elevation = 0mm height = 2800mm slab = 200mm
    space "Living" #r1 { use = "living" width = 5m depth = 4m wallFinish = "e6" }
    space "Bedroom" #r2 { use = "bedroom" x = 5m width = 4m depth = 4m wallFinish = "e6" }
    space "Bath" #r3 { use = "bath" y = 4m width = 3m depth = 3m wallFinish = "e6" }
  }
  wall "South Living" #w1 { owner = "r1" face = "south" }
  wall "East Bed" #w2 { owner = "r2" face = "east" }
  wall "Shared 1" #w3 { owner = "r1" neighbor = "r2" face = "east" }
  wall "Shared 2" #w4 { owner = "r1" neighbor = "r3" face = "north" }
}';

  final withOpenings = 'Building "Multi-room Test" #1 {
  exterior = "e0" partition = "e3"
  assembly "Exterior" #e0 { layer "Block" #e01 { thickness = 200mm } }
  assembly "Partition" #e3 { layer "Stud" #e31 { thickness = 100mm } }
  material "Gypsum" #m1 { color = "#EFEFEF" density = 900 }
  assembly "Drywall" #e6 { layer "Board" #e61 { thickness = 12mm material = "m1" } }
  level "Ground" #10 {
    elevation = 0mm height = 2800mm slab = 200mm
    space "Living" #r1 { use = "living" width = 5m depth = 4m wallFinish = "e6" }
    space "Bedroom" #r2 { use = "bedroom" x = 5m width = 4m depth = 4m wallFinish = "e6" }
    space "Bath" #r3 { use = "bath" y = 4m width = 3m depth = 3m wallFinish = "e6" }
  }
  wall "South Living" #w1 {
    owner = "r1" face = "south"
    window "Living Win" #o1 { along = 1m width = 2000mm height = 1400mm sill = 900mm }
  }
  wall "East Bed" #w2 {
    owner = "r2" face = "east"
    window "Bed Win" #o2 { along = 1m width = 1200mm height = 1200mm sill = 900mm }
  }
  wall "Shared 1" #w3 {
    owner = "r1" neighbor = "r2" face = "east"
    door "Bed Door" #o3 { along = 1m width = 900mm height = 2100mm }
  }
  wall "Shared 2" #w4 {
    owner = "r1" neighbor = "r3" face = "north"
    door "Bath Door" #o4 { along = 800mm width = 800mm height = 2100mm }
  }
}';

  final board3m = BoardOfferSpec("board-3m", "Plasterboard 1200x3000", "3m sheet", "Local", 1200, 3000, 1, 7.2,
    23.0, 0.0, 1);
  final cfg = WallLiningConfig({
    rates: LayerLabourRates(15.0, 5.0, 7.0),
    defaultBoard: board3m,
    cutWastePercent: 10.0,
    labourVatPercent: 23.0
  });

  final solidBudget = WallLiningBudget.compute(Plan.load(baseHouse).unwrap(), cfg).unwrap();
  final openBudget = WallLiningBudget.compute(Plan.load(withOpenings).unwrap(), cfg).unwrap();

  // Exact area reduction from openings:
  // o1 (2.0 * 1.4 = 2.8 m², 1 interior face)
  // o2 (1.2 * 1.2 = 1.44 m², 1 interior face)
  // o3 (0.9 * 2.1 = 1.89 m², 2 interior faces = 3.78 m²)
  // o4 (0.8 * 2.1 = 1.68 m², 2 interior faces = 3.36 m²)
  // Total opening subtraction = 2.8 + 1.44 + 3.78 + 3.36 = 11.38 m².
  approx(solidBudget.totalNetAreaM2 - openBudget.totalNetAreaM2, 11.38, 1e-3);
  Expect.that(openBudget.totalOrderedSheets < solidBudget.totalOrderedSheets);
  Expect.that(openBudget.grandTotalIncVat < solidBudget.grandTotalIncVat);
  // 2600mm clear height fits in 3000mm board without horizontal joints.
  Expect.that(!openBudget.byMaterial[0].needsHorizontalJoint);
  Expect.that(openBudget.account.verifyComplete().isOk());

  // Merging WallLiningBudget account with BlueprintBomBridge.fromPlan preserves uniqueness and verifies cleanly.
  final winPlan = Plan.load(withOpenings).unwrap();
  final pins = KitLockfile.pinsFromPlan(winPlan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(pins.length, 4);
  final compAccount = BlueprintBomBridge.fromPlan(winPlan, BlueprintBomOptions({
    supplyLines: [
      "window_fixed_2000x1400" => "WIN-2000",
      "window_fixed_1200x1200" => "WIN-1200",
      "door_hinged_900x2100" => "DOOR-900",
      "door_hinged_800x2100" => "DOOR-800"
    ]
  })).unwrap();

  final combined = QuantityAccount("R-house", "combined");
  combined.merge(openBudget.account, "linings").unwrap();
  combined.merge(compAccount, "components").unwrap();
  Expect.that(combined.verifyComplete().isOk());
  // Re-merging under the same prefix fails duplicate physical path detection.
  Expect.that(combined.merge(compAccount, "components").isErr());
}

// ============================================================================
// 4. Full-Building KitLockfile & BlueprintBomBridge Coverage (housing-t2)
// ============================================================================

@:test function fullBuildingHousingT2PinsDetectsDriftAndReconcilesBom():Void {
  function loadT2(?kitOverride:String, ?planOverride:String):Plan
    return Plan.loadWithImports(housingT2Source, path -> switch path {
      case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitOverride ?? casaPatioKitSource);
      case "kits/casa-patio-t2-plan.hxon": Ok(planOverride ?? housingT2PlanSource);
      default: Err('Missing $path');
    }).unwrap();

  final plan = loadT2();
  final pins = KitLockfile.pinsFromPlan(plan, domains: AecBuildingDefaults.domains()).unwrap();

  // Verify every standard AEC component category is pinned deterministically.
  function countKind(id:String):Int return pins.count(p -> p.blueprint.componentId == id);
  Expect.equal(countKind(WindowBlueprint.ID), 6);
  Expect.equal(countKind(DoorBlueprint.ID), 6);
  Expect.equal(countKind(ElectricalCabinetBlueprint.ID), 3);
  Expect.equal(countKind(HvacUnitBlueprint.ID), 2);
  Expect.equal(countKind(SanitaryFixtureBlueprint.ID), 5);
  Expect.equal(countKind(KitchenCabinetBlueprint.ID), 8);
  Expect.equal(countKind(ServiceFrameBlueprint.ID), 1);
  Expect.equal(pins.length, 31);

  // Deterministic lockfile capture and clean verification.
  final lockA = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final lockB = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(lockA, lockB);
  final parsed = ComponentLockfile.parse(lockA).unwrap();
  Expect.equal(parsed.packages.length, 7);
  Expect.equal(parsed.occurrences.length, 31);
  final cleanReport = KitLockfile.verifyPlan(plan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 31);

  // Mutate one component in each category (door, electrical box, sanitary fixture, kitchen cabinet, HVAC outdoor unit)
  // and verify exact drift detection while all untouched components stay Clean.
  final mutatedKit = casaPatioKitSource.replace('doorType "Entry" #de1 {\n  width = 1000mm',
    'doorType "Entry" #de1 {\n  width = 1050mm');
  var mutatedPlanSrc = housingT2PlanSource;
  mutatedPlanSrc =
    mutatedPlanSrc.replace('serviceBox "Board" #sb_db {\n      face = "south"\n      along = 2320mm\n      z = 1230mm\n      width = 360mm',
    'serviceBox "Board" #sb_db {\n      face = "south"\n      along = 2320mm\n      z = 1230mm\n      width = 420mm');
  mutatedPlanSrc =
    mutatedPlanSrc.replace('furniture "WC" #f_wc {\n      after = #f_shw\n      along = 100mm\n      width = 700mm',
    'furniture "WC" #f_wc {\n      after = #f_shw\n      along = 100mm\n      width = 650mm');
  mutatedPlanSrc = mutatedPlanSrc.replace('furniture "Sink" #k_sink { after = #k_dw role = "sink" }',
    'furniture "Sink" #k_sink { after = #k_dw width = 750mm role = "sink" }');
  mutatedPlanSrc =
    mutatedPlanSrc.replace('servicePoint "AC ref out" #ac_out {\n      device = "outdoor-unit"\n      face = "east"\n      along = 3200mm\n      offset = -450mm\n      height = 350mm',
    'servicePoint "AC ref out" #ac_out {\n      device = "outdoor-unit"\n      face = "east"\n      along = 3200mm\n      offset = -450mm\n      height = 450mm');

  final mutatedPlan = loadT2(mutatedKit, mutatedPlanSrc);
  final driftReport = KitLockfile.verifyPlan(mutatedPlan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(!driftReport.clean);
  final driftedIds = [for (e in driftReport.drifted()) e.id];
  Expect.equal(driftedIds.length, 5);
  Expect.that(driftedIds.contains("10/w_south/d_entry"));
  Expect.that(driftedIds.contains("10/service_box/sb_db"));
  Expect.that(driftedIds.contains("10/a4/f_wc"));
  Expect.that(driftedIds.contains("10/a1/k_sink"));
  Expect.that(driftedIds.contains("10/hvac/ac_out"));
  Expect.equal(driftReport.cleanEntries().length, 26);

  // Upgrade lockfile to mutated plan and confirm clean re-verification.
  final upgraded = KitLockfile.upgradePlan(mutatedPlan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(upgraded.updatedIds.length, 5);
  Expect.equal(upgraded.unchangedIds.length, 26);
  Expect.that(KitLockfile.verifyPlan(mutatedPlan, upgraded.lockSource,
    domains: AecBuildingDefaults.domains()).unwrap().clean);

  // BlueprintBomBridge.fromPlan feeds all 31 blueprints + 2 ServiceFrame children into QuantityAccount.
  final rawAccount = BlueprintBomBridge.fromPlan(plan, BlueprintBomOptions({
    revision: "T2-raw",
    domains: AecBuildingDefaults.domains()
  })).unwrap();
  Expect.equal(rawAccount.items.length, 33);
  Expect.equal(rawAccount.unresolved().length, 33);
  Expect.that(rawAccount.verifyComplete().isErr());
  Expect.equal(requireItem(rawAccount, "10/w_south/d_entry").quantity.unit, "un");
  Expect.equal(requireItem(rawAccount, "10/w_south/w_liv_s").quantity.unit, "un");
  Expect.equal(requireItem(rawAccount, "10/service_box/sb_db").quantity.unit, "ea");
  Expect.equal(requireItem(rawAccount, "10/service_box/sb_ati").quantity.unit, "ea");
  Expect.equal(requireItem(rawAccount, "10/component/c_ac_liv").quantity.unit, "ea");
  Expect.equal(requireItem(rawAccount, "10/hvac/ac_out").quantity.unit, "ea");
  Expect.equal(requireItem(rawAccount, "10/a4/f_wc").quantity.unit, "ea");
  Expect.equal(requireItem(rawAccount, "10/a1/k_sink").quantity.unit, "ea");

  final suppliedOpts = BlueprintBomOptions({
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
    revision: "T2-reconciled"
  });
  final fullAccount = BlueprintBomBridge.fromPlan(plan, suppliedOpts).unwrap();
  Expect.that(fullAccount.verifyComplete().isOk());
  Expect.equal(fullAccount.items.length, 33);
  approx(fullAccount.total("un", QuantityBasis.Net), 12.0);
  approx(fullAccount.total("ea", QuantityBasis.Net), 19.0);
  Expect.equal(requireItem(fullAccount, "10/service_box/sb_db").status, SupplyStatus.Supplied("LOT-ELEC-ITED"));
  Expect.equal(requireItem(fullAccount, "10/component/c_ac_liv").status, SupplyStatus.Supplied("LOT-HVAC"));
  Expect.equal(requireItem(fullAccount, "10/a5/f_wash").status, SupplyStatus.Supplied("LOT-SANITARY"));
  Expect.equal(requireItem(fullAccount, "10/a1/k_pan").status, SupplyStatus.Supplied("LOT-KITCHEN"));
}

@:test function fullBuildingPanelsVariantPinsAndExpandsServiceFrameSubAssemblies():Void {
  function loadPanels(?planOverride:String):Plan {
    final sources = [
      "../../arch/examples/kits/casa-patio-lgs.hxon" => casaPatioKitSource,
      "kits/casa-patio-t2-plan.hxon" => planOverride ?? housingT2PlanSource,
      "housing-t2.hxon" => housingT2Source,
      "housing-panels.hxon" => housingPanelsSource,
      "housing-t2-panels.hxon" => housingT2PanelsSource
    ];
    final composed = DocumentVariant.load("housing-t2-panels.hxon", path -> {
      final text = sources.get(path);
      return text == null ? Err('Missing $path') : Ok(text);
    }).unwrap() ?? throw Exception("Expected panels variant");
    return Plan.load(composed.source).unwrap();
  }

  final plan = loadPanels();
  final pins = KitLockfile.pinsFromPlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final serviceFramePins = [for (p in pins) if (p.blueprint.componentId == ServiceFrameBlueprint.ID) p];
  Expect.equal(serviceFramePins.length, 1);
  Expect.equal(pins.length, 31);

  final lock = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final parsed = ComponentLockfile.parse(lock).unwrap();
  Expect.equal(parsed.packages.length, 7);
  Expect.equal(parsed.occurrences.length, 31);
  Expect.that(KitLockfile.verifyPlan(plan, lock, domains: AecBuildingDefaults.domains()).unwrap().clean);

  // Mutate Bath wet-wall #c_sf_bath width and verify drift on 10/component/c_sf_bath.
  final editedPlan = loadPanels(housingT2PlanSource.replace('set "width" { value = 1900mm }',
    'set "width" { value = 1750mm }'));
  final editedReport = KitLockfile.verifyPlan(editedPlan, lock, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(!editedReport.clean);
  Expect.equal(editedReport.drifted().length, 1);
  Expect.equal(editedReport.drifted()[0].id, "10/component/c_sf_bath");

  // BlueprintBomBridge.fromPlan recursively expands ServiceFrameBlueprint SubAssembly children
  // (c_sf_bath -> basin, wc) with explicit Included ownership!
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
    revision: "T2-panels"
  });
  final account = BlueprintBomBridge.fromPlan(plan, opts).unwrap();
  Expect.that(account.verifyComplete().isOk());
  // 31 top-level blueprints + 2 recursive ServiceFrame SubAssembly children = 33 physical items.
  Expect.equal(account.items.length, 33);
  Expect.equal(requireItem(account, "10/component/c_sf_bath").status, SupplyStatus.Supplied("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/component/c_sf_bath/wc").status, SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/component/c_sf_bath/basin").status, SupplyStatus.Included("LOT-PREFAB-SF"));
  // Supplied totals exclude Included subassembly children (no double-counting!): 12 un + 19 ea supplied.
  approx(account.total("un", QuantityBasis.Net), 12.0);
  approx(account.total("ea", QuantityBasis.Net), 19.0);
}

// ============================================================================
// 5. Explicit ADR-006 plan.components (clean-kit-house.hxon) Lockfile & BOM
// ============================================================================

@:test function cleanKitHousePinsExplicitComponentsDetectsDriftAndReconcilesBom():Void {
  function loadCleanKit(source:String):Plan
    return Plan.loadWithImports(source, path -> switch path {
      case "kits/casa-patio-lgs.hxon": Ok(casaPatioKitSource);
      default: Err('Missing $path');
    }).unwrap();

  final plan = loadCleanKit(cleanKitHouseSource);
  Expect.equal(plan.components.length, 3);

  final pins = KitLockfile.pinsFromPlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  function byId(id:String):Null<KitBlueprintPin> return pins.find(p -> p.id == id);

  // Explicit ADR-006 `use`/`component` blocks are pinned directly under `<levelId>/component/<id>`.
  final acPin = byId("10/component/ac_living") ?? throw Exception("Missing ac_living pin");
  final sfPin = byId("10/component/sf_bath") ?? throw Exception("Missing sf_bath pin");
  final itedPin = byId("10/component/comp_ited") ?? throw Exception("Missing comp_ited pin");
  Expect.equal(acPin.blueprint.componentId, HvacUnitBlueprint.ID);
  Expect.equal(sfPin.blueprint.componentId, ServiceFrameBlueprint.ID);
  Expect.equal(itedPin.blueprint.componentId, ElectricalCabinetBlueprint.ID);

  // Legacy room-owned serviceBox, face-hosted openings, and kitchen furniture remain pinned alongside without dupes.
  final boardPin = byId("10/service_box/sb_board") ?? throw Exception("Missing sb_board pin");
  Expect.equal(boardPin.blueprint.componentId, ElectricalCabinetBlueprint.ID);
  Expect.equal(pins.count(p -> p.blueprint.componentId == WindowBlueprint.ID), 2);
  Expect.equal(pins.count(p -> p.blueprint.componentId == DoorBlueprint.ID), 4);
  Expect.equal(pins.count(p -> p.blueprint.componentId == KitchenCabinetBlueprint.ID), 5);
  Expect.equal(pins.length, 15);

  // Deterministic lockfile capture & clean verification.
  final lockA = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  final lockB = KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(lockA, lockB);
  final parsed = ComponentLockfile.parse(lockA).unwrap();
  Expect.equal(parsed.occurrences.length, 15);
  final cleanReport = KitLockfile.verifyPlan(plan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 15);

  // Mutating an explicit ADR-006 component parameter causes exact drift on 10/component/ac_living only.
  final mutatedPlan = loadCleanKit(cleanKitHouseSource.replace('value = 12000', 'value = 18000'));
  final paramDrift = KitLockfile.verifyPlan(mutatedPlan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(!paramDrift.clean);
  Expect.equal(paramDrift.drifted().length, 1);
  Expect.equal(paramDrift.drifted()[0].id, "10/component/ac_living");
  Expect.equal(paramDrift.cleanEntries().length, 14);

  // Supplying a custom registry rebuilds plan.components so silent generator drift is detected cleanly.
  final customReg = ComponentRegistry(CadPartFormatProvider());
  final origHvac = HvacUnitBlueprint.descriptor();
  for (d in AecComponentRegistry.descriptors().concat([KitchenCabinetBlueprint.descriptor()])) {
    if (d.id == HvacUnitBlueprint.ID) {
      customReg.register(ComponentDescriptor({
        id: HvacUnitBlueprint.ID,
        label: origHvac.label,
        version: origHvac.version,
        sourceKind: Code
      },
        [for (i in origHvac.inputs) i], [for (h in origHvac.hostInputs) h], (inputs, host) -> {
          final bp = try origHvac.build(inputs, host);
          final facets = [for (f in bp.facets) f];
          facets.push(BlueprintFacet("archkit.drift-probe", ["rev" => Text("mutated")]));
          return Ok(Blueprint(bp.componentId, bp.version, bp.body, bp.ports, facets, bp.findings));
        })).unwrap();
    } else {
      customReg.register(d).unwrap();
    }
  }
  final regDrift = KitLockfile.verifyPlan(plan, lockA, customReg, AecBuildingDefaults.domains()).unwrap();
  Expect.that(!regDrift.clean);
  Expect.equal(regDrift.drifted().length, 1);
  Expect.equal(regDrift.drifted()[0].id, "10/component/ac_living");

  // Upgrade lockfile to mutated plan and verify clean.
  final upgraded = KitLockfile.upgradePlan(mutatedPlan, lockA, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(upgraded.updatedIds.length, 1);
  Expect.equal(upgraded.updatedIds[0], "10/component/ac_living");
  Expect.that(KitLockfile.verifyPlan(mutatedPlan, upgraded.lockSource,
    domains: AecBuildingDefaults.domains()).unwrap().clean);

  // BlueprintBomBridge.fromPlan reconciles openings, furniture, serviceBox, and explicit plan.components
  // including recursive SubAssembly expansion of 10/component/sf_bath (basin, wc, shower).
  final opts = BlueprintBomOptions({
    domains: AecBuildingDefaults.domains(),
    supplyLines: [
      WindowBlueprint.ID => "LOT-WINDOWS",
      DoorBlueprint.ID => "LOT-DOORS",
      ElectricalCabinetBlueprint.ID => "LOT-ELEC-ITED",
      HvacUnitBlueprint.ID => "LOT-HVAC",
      KitchenCabinetBlueprint.ID => "LOT-KITCHEN",
      ServiceFrameBlueprint.ID => "LOT-PREFAB-SF"
    ],
    includedOwners: [
      "10/component/sf_bath/basin" => "LOT-PREFAB-SF",
      "10/component/sf_bath/wc" => "LOT-PREFAB-SF",
      "10/component/sf_bath/shower" => "LOT-PREFAB-SF"
    ],
    revision: "clean-kit-R1"
  });
  final account = BlueprintBomBridge.fromPlan(plan, opts).unwrap();
  Expect.that(account.verifyComplete().isOk());
  // 15 top-level blueprints + 3 recursive ServiceFrame SubAssembly children = 18 physical items.
  Expect.equal(account.items.length, 18);
  Expect.equal(requireItem(account, "10/component/ac_living").status, SupplyStatus.Supplied("LOT-HVAC"));
  Expect.equal(requireItem(account, "10/component/comp_ited").status, SupplyStatus.Supplied("LOT-ELEC-ITED"));
  Expect.equal(requireItem(account, "10/component/sf_bath").status, SupplyStatus.Supplied("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/component/sf_bath/basin").status, SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/component/sf_bath/wc").status, SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/component/sf_bath/shower").status, SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal(requireItem(account, "10/service_box/sb_board").status, SupplyStatus.Supplied("LOT-ELEC-ITED"));
  // Supplied net totals: 6 un (2 windows + 4 doors) + 9 ea (1 board + 5 kitchen + 1 AC + 1 ITED + 1 SF).
  approx(account.total("un", QuantityBasis.Net), 6.0);
  approx(account.total("ea", QuantityBasis.Net), 9.0);
}
