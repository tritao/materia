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
import deliverykit.KitLockfile;
import framingkit.ConnectionAudit;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import framingkit.authoring.MepIntent.CircuitIntent;
import framingkit.authoring.MepIntent.MepEndpoint;
import framingkit.authoring.MepIntent.MepPlanIntent;
import framingkit.authoring.MepIntent.RoutingCorridor;
import framingkit.authoring.MepRouter;
import projectkit.authoring.DocumentVariant;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;
import supplykit.SupplyAccounting.QuantityBasis;
import supplykit.SupplyAccounting.SupplyStatus;
import framingkit.authoring.FramingPipeline;

final cleanT1Path = "../examples/housing-t1-clean.hxon";
final cleanT2Path = "../examples/housing-t2-clean.hxon";
final cleanT3Path = "../examples/housing-t3-clean.hxon";
final m3HousePath = "../examples/housing-t2-m3.hxon";
final kitSource = Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon");
final cleanT2Embedded = Embed.text("../../examples/housing-t2-clean.hxon");
final m3HouseEmbedded = Embed.text("../../examples/housing-t2-m3.hxon");
final t1VariantEmbedded = Embed.text("../../examples/housing-t1.hxon");
final t3VariantEmbedded = Embed.text("../../examples/housing-t3.hxon");

function approx(actual:Float, expected:Float, tol:Float = 1e-4):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

function loadCleanWithSource(source:String):Plan
  return FramingPipeline.loadWithImports(source, path -> switch path {
    case "../../archkit/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    default: Err('Missing import "$path"');
  }).unwrap();

function loadReferenceVariant(variantSource:String):Plan
  return FramingPipeline.load(DocumentVariant.compose(variantSource, m3HouseEmbedded).unwrap()).unwrap();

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

function assertCleanHouseIntegrity(path:String, maxLines:Int, reference:Plan, roomIds:Array<String>):Plan {
  final diskText = Files.readText(Path.of(path)).unwrap();
  final lineCount = diskText.trim().split("\n").length;
  Expect.that(lineCount < maxLines, 'Expected $path < $maxLines lines, got $lineCount');
  Expect.that(diskText.contains('../../archkit/examples/kits/casa-patio-lgs.hxon'),
    'Expected $path to import shared casa-patio-lgs.hxon kit');
  Expect.that(!diskText.contains("variant "), 'Expected $path to be standalone (no variant patching)');
  Expect.that(!diskText.contains("serviceRun "),
    'Expected $path to use declarative mepCircuit/mepPipe (no manual serviceRun)');
  Expect.that(diskText.contains("mepCircuit "), 'Expected $path to declare mepCircuit blocks');
  Expect.that(diskText.contains("mepPipe "), 'Expected $path to declare mepPipe blocks');

  final plan = FramingPipeline.loadFile(path).unwrap();
  assertExactRoomParity(plan, reference, roomIds);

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
  final t1 = assertCleanHouseIntegrity(cleanT1Path, 280, refT1, ["a1", "a2", "a3", "a4", "a5"]);
  Expect.equal(t1.components.length, 3);
  Expect.equal(t1.binding.value.wall.length, 6);
}

@:test function cleanHouseT2ParityAutoMepAndCompliance():Void {
  final refT2 = FramingPipeline.loadFile(m3HousePath).unwrap();
  final m3Lines = Files.readText(Path.of(m3HousePath)).unwrap().trim().split("\n").length;
  final t2Lines = Files.readText(Path.of(cleanT2Path)).unwrap().trim().split("\n").length;
  Expect.that(m3Lines > t2Lines * 9, 'Expected >9x reduction: m3=$m3Lines vs clean=$t2Lines');

  final t2 = assertCleanHouseIntegrity(cleanT2Path, 380, refT2, ["a1", "a2", "a3", "a4", "a5", "a6"]);

  // Exact opening count parity (6 doors + 6 windows) with only 5 structural wall overrides (vs 19 in m3).
  var doors = 0, windows = 0;
  for (w in t2.levels[0].walls) for (o in w.openings) {
    if (o.kind == "door") doors++;
    else if (o.kind == "window") windows++;
  }
  Expect.equal(doors, 6);
  Expect.equal(windows, 6);
  Expect.equal(t2.binding.value.wall.length, 5);
  Expect.equal(refT2.binding.value.wall.length, 19);
  Expect.equal(t2.components.length, 3);
}

@:test function cleanHouseT3ParityAutoMepAndCompliance():Void {
  final refT3 = loadReferenceVariant(t3VariantEmbedded);
  final t3 = assertCleanHouseIntegrity(cleanT3Path, 420, refT3, ["a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8"]);
  Expect.equal(t3.components.length, 3);
  Expect.equal(t3.binding.value.wall.length, 5);

  // Confirm RGEU art. 68 separate sanitary spaces rule actively passes for T3.
  final rules = RuleResult.all(t3).unwrap();
  Expect.that(rules.exists(r -> r.rule == "Instalações sanitárias separadas" && r.status == RuleStatus.Pass));
}

@:test function cleanHouseDeclarativeMepMergesWithManualServiceRunOverride():Void {
  final insertAt = cleanT2Embedded.find('  level "Ground" #10');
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

  final mutated = loadCleanWithSource(cleanT2Embedded.replace("value = 12000", "value = 18000"));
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
  final roofAt = cleanT2Embedded.find('  roof "Gable" #f9');
  Expect.that(roofAt != null);
  final prefix = roofAt == null ? cleanT2Embedded : cleanT2Embedded.slice(cleanT2Embedded.startIndex(), roofAt);
  final zRoofBlock = '  wall "South eave" #zb_s { owner = #a1 face = "south" steelRoofHead = false }
  wall "North 1" #zb_n1 { owner = #a1 face = "north" neighbor = #a2 steelRoofHead = false }
  wall "North 2" #zb_n2 { owner = #a1 face = "north" neighbor = #a6 steelRoofHead = false }
  wall "B1 Hall" #zb_e1 { owner = #a2 face = "east" neighbor = #a3 steelRoofHead = false }
  wall "B1 Bath" #zb_e2 { owner = #a2 face = "east" neighbor = #a4 steelRoofHead = false }
  wall "Hall B2" #zb_e3 { owner = #a3 face = "east" neighbor = #a6 steelRoofHead = false }
  wall "Laun B2" #zb_e4 { owner = #a5 face = "east" neighbor = #a6 steelRoofHead = false }
  roof "Gable" #f9 {
    level = #10
    form = "gable"
    ridge = "x"
    pitch = 20
    thickness = 150mm
    overhang = 200mm
    cassetteCover = #da1
    fascia = true
    fasciaMaterial = #dc5
    soffit = "horizontal"
    soffitMaterial = #dc4
    rimAssembly = #de6
    gutter = "rectangular"
    gutterMaterial = #dc6
    downpipeMaterial = #dc7
    purlins "Z purlins" #ff1 {
      profile = "Z150-2.0"
      lines = 3
      walls = [#zb_e2, #zb_e4]
      carrierSpacing = 1200mm
      carrierRise = 115mm
      girder "West beam" #ff2 {
        profile = "IPE160"
        line = #zb_e1
        start = #zb_s
        end = #zb_n1
        endOverhang = 100mm
      }
      girder "East beam" #ff3 {
        profile = "IPE160"
        line = #zb_e3
        start = #zb_s
        end = #zb_n2
        endOverhang = 100mm
      }
    }
  }
}
';
  final zPlan = loadCleanWithSource(prefix + zRoofBlock);
  final zFraming = new ResolvedFraming(zPlan.building);

  // Confirm both IPE160 girders resolved cleanly over the clean house's interior walls.
  final purlins = PurlinRoof.resolve(zPlan.building)[0];
  final girders = purlins.parts.filter(p -> p.role == "girder");
  Expect.equal(girders.length, 2);

  // Route the clean house's MEP intent over the Z-purlin roof: automatically hops girders with 0 clashes!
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
