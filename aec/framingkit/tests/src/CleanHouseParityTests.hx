import archkit.DoorBlueprint;
import archkit.ElectricalCabinetBlueprint;
import archkit.HvacUnitBlueprint;
import archkit.KitchenCabinetBlueprint;
import archkit.Plan;
import archkit.SanitaryFixtureBlueprint;
import archkit.ServiceFrameBlueprint;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import archkit.WindowBlueprint;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import deliverykit.BlueprintBomBridge;
import deliverykit.BlueprintBomBridge.BlueprintBomOptions;
import deliverykit.KitLockfile;
import framingkit.ConnectionAudit;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import framingkit.authoring.MepIntent.CircuitIntent;
import framingkit.authoring.MepIntent.CircuitTopology;
import framingkit.authoring.MepIntent.ManualRunIntent;
import framingkit.authoring.MepIntent.MepEndpoint;
import framingkit.authoring.MepIntent.MepPlanIntent;
import framingkit.authoring.MepIntent.MepWaypoint;
import framingkit.authoring.MepIntent.PipeIntent;
import framingkit.authoring.MepIntent.RoutingCorridor;
import framingkit.authoring.MepRouter;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;
import supplykit.SupplyAccounting.QuantityBasis;
import supplykit.SupplyAccounting.SupplyStatus;

final cleanHousePath = "../examples/housing-t2-clean.hxon";
final m3HousePath = "../examples/housing-t2-m3.hxon";
final kitPath = "../../archkit/examples/kits/casa-patio-lgs.hxon";
final kitSource = Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon");
final cleanHouseEmbedded = Embed.text("../../examples/housing-t2-clean.hxon");
final m3HouseEmbedded = Embed.text("../../examples/housing-t2-m3.hxon");

function approx(actual:Float, expected:Float, tol:Float = 1e-4):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

function loadCleanWithSource(source:String):Plan
  return Plan.loadWithImports(source, path -> switch path {
    case "../../archkit/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    default: Err('Missing import "$path"');
  }).unwrap();

function findWallId(plan:Plan, owner:String, face:String, neighbor:String = ""):String {
  for (w in plan.levels[0].walls) {
    if (w.owner == owner && w.face == face && w.neighbor == neighbor) return w.id;
  }
  throw new Exception('Missing wall owner=$owner face=$face neighbor=$neighbor');
}

function clashSummary(routed:framingkit.authoring.MepRouter.RoutedMep):String
  return [for (c in routed.clashes) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");

function buildCleanHouseMepIntent(plan:Plan):MepPlanIntent {
  final wLivSouth = findWallId(plan, "a1", "south");
  final wLivEast = findWallId(plan, "a1", "east");
  final wLivNorthBed1 = findWallId(plan, "a1", "north", "a2");
  final wLivNorthBed2 = findWallId(plan, "a1", "north", "a6");
  final wBed1West = findWallId(plan, "a2", "west");
  final wBathNorth = findWallId(plan, "a4", "north");
  final wBed2East = findWallId(plan, "a6", "east");

  final endpoints = [
    // Distribution board & ITED ATI cabinet on Living south wall (inside #sb_db & #sb_ati).
    MepEndpoint.onWall("ep_db", "electrical", "board", wLivSouth, 2500.0, 1550.0, 0, -49.0, "a1",
      "Distribution board"),
    MepEndpoint.onWall("ep_ati", "telecom", "cabinet", wLivSouth, 3045.0, 1550.0, 0, -49.0, "a1", "ATI cabinet"),
    MepEndpoint.onWall("ep_ati_pwr", "electrical", "socket", wLivSouth, 2940.0, 1400.0, 0, -49.0, "a1",
      "ATI grounded socket", "03"),
    // Lighting endpoints (circuit 01, north/east of board so trunk leaves ep_db_loft along +Y).
    MepEndpoint.inSpace("ep_l_liv", "electrical", "light", "a1", 5400.0, 2100.0, 0.0, true, "Living light", "01"),
    MepEndpoint.inSpace("ep_l_hall", "electrical", "light", "a3", 1800.0, 750.0, 0.0, true, "Hall light", "01"),
    MepEndpoint.inSpace("ep_l_bath", "electrical", "light", "a4", 1050.0, 1350.0, 0.0, true, "Bathroom light", "01"),
    // Hollow-skirting sockets: Living east (circuit 03), Bedroom 1 west (circuit 04), Bedroom 2 east (circuit 05).
    MepEndpoint.onWall("ep_s_liv_e1", "electrical", "socket", wLivEast, 900.0, 450.0, 0, -49.0, "a1",
      "Living east south socket", "03"),
    MepEndpoint.onWall("ep_s_liv_e2", "electrical", "socket", wLivEast, 3300.0, 450.0, 0, -49.0, "a1",
      "Living east north socket", "03"),
    MepEndpoint.onWall("ep_s_b1_s", "electrical", "socket", wBed1West, 1000.0, 450.0, 0, -49.0, "a2",
      "Bedroom 1 south socket", "04"),
    MepEndpoint.onWall("ep_s_b1_n", "electrical", "socket", wBed1West, 3300.0, 450.0, 0, -49.0, "a2",
      "Bedroom 1 north socket", "04"),
    MepEndpoint.onWall("ep_s_b2_s", "electrical", "socket", wBed2East, 1000.0, 450.0, 0, -49.0, "a6",
      "Bedroom 2 south socket", "05"),
    MepEndpoint.onWall("ep_s_b2_n", "electrical", "socket", wBed2East, 3300.0, 450.0, 0, -49.0, "a6",
      "Bedroom 2 north socket", "05"),
    // ITED telecom star outlets (Living ZAP + Bedroom 1 + Bedroom 2) plus 40mm street & roof entries.
    MepEndpoint.onWall("ep_zap1", "telecom", "main-outlet", wLivNorthBed2, 900.0, 450.0, 0, -39.0, "a1", "ZAP PC"),
    MepEndpoint.onWall("ep_zap2", "telecom", "main-outlet", wLivNorthBed2, 960.0, 450.0, 0, -39.0, "a1", "ZAP CC"),
    MepEndpoint.onWall("ep_zap3", "telecom", "main-outlet", wLivNorthBed2, 1020.0, 450.0, 0, -39.0, "a1", "ZAP FO"),
    MepEndpoint.onWall("ep_t_b1", "telecom", "outlet", wLivNorthBed1, 2800.0, 450.0, 0, -39.0, "a2", "Bedroom 1 data"),
    MepEndpoint.onWall("ep_t_b2", "telecom", "outlet", wBed2East, 2100.0, 450.0, 0, -49.0, "a6", "Bedroom 2 data"),
    MepEndpoint.onWall("ep_t_str", "telecom", "street-entry", wLivSouth, 3045.0, -300.0, 0, -450.0, "a1",
      "Street entry"),
    MepEndpoint.inSpace("ep_t_roof", "telecom", "roof-entry", "a1", 3255.0, 750.0, -240.0, true, "Roof entry"),
    // Wet-core plumbing (cold & hot supply along north bathroom chase + under-slab 2% gravity waste drain).
    MepEndpoint.onWall("ep_cold_m", "cold", "", wBathNorth, 1800.0, 550.0, 0, 40.0, "a4", "Bath cold manifold"),
    MepEndpoint.onWall("ep_cold_b", "cold", "", wBathNorth, 250.0, 550.0, 0, 40.0, "a4", "Bath cold shower"),
    MepEndpoint.onWall("ep_hot_m", "hot", "", wBathNorth, 1800.0, 720.0, 0, 40.0, "a4", "Bath hot manifold"),
    MepEndpoint.onWall("ep_hot_b", "hot", "", wBathNorth, 250.0, 720.0, 0, 40.0, "a4", "Bath hot shower"),
    MepEndpoint.inSpace("ep_w_in", "waste", "", "a4", 350.0, 1050.0, 450.0, false, "Basin trap"),
    MepEndpoint.inSpace("ep_w_out", "waste", "", "a4", 1600.0, 2200.0, -400.0, false, "Bathroom drain stack"),
    // HVAC Living split refrigerant & 2% gravity condensate drain across east exterior wall.
    MepEndpoint.onWall("ep_ac_in", "refrigerant", "", wLivEast, 3200.0, 2400.0, 0, 10.0, "a1",
      "Living AC refrigerant"),
    MepEndpoint.onWall("ep_ac_out", "refrigerant", "outdoor-unit", wLivEast, 3200.0, 350.0, 0, -450.0, "a1",
      "Living AC outdoor"),
    MepEndpoint.onWall("ep_cd_in", "condensate", "", wLivEast, 3280.0, 2370.0, 0, 10.0, "a1", "Living AC condensate"),
    MepEndpoint.onWall("ep_cd_out", "condensate", "", wLivEast, 3280.0, -50.0, 0, -450.0, "a1",
      "Living AC condensate drain")
  ];

  // Each circuit leaves ep_db_loft (2500, 229, 3030) along its own orthogonal axis (+Y, -X, +X, +Z)
  // above wall top tracks (z=3000mm) and clear of the sloped south roof:
  final circuits = [
    new CircuitIntent("rc_01", "electrical", "ep_db", ["ep_l_liv", "ep_l_hall", "ep_l_bath"], 20.0,
      LoftTrunk(-230.0, 30.0), "Lighting trunk", "01", 8, [MepWaypoint.at(2500.0, 2100.0, 3030.0)],
      CircuitTopology.TrunkAndBranch),
    new CircuitIntent("rc_04_b1", "electrical", "ep_db", ["ep_s_b1_s", "ep_s_b1_n"], 20.0,
      HollowSkirting(190.0, 10.0), "Bedroom 1 skirting sockets", "04", 8, [], CircuitTopology.TrunkAndBranch,
      LoftTrunk(-230.0, 30.0)),
    new CircuitIntent("rc_03_liv", "electrical", "ep_db", ["ep_s_liv_e1", "ep_s_liv_e2"], 20.0,
      HollowSkirting(190.0, 10.0), "Living skirting sockets", "03", 8,
      [MepWaypoint.at(2750.0, 229.0, 3030.0), MepWaypoint.at(2750.0, 1100.0, 3030.0)], CircuitTopology.TrunkAndBranch,
      LoftTrunk(-230.0, 30.0)),
    new CircuitIntent("rc_05_b2", "electrical", "ep_db", ["ep_s_b2_s", "ep_s_b2_n"], 20.0,
      HollowSkirting(190.0, 10.0), "Bedroom 2 skirting sockets", "05", 8,
      [
        MepWaypoint.at(2500.0, 229.0, 3060.0),
        MepWaypoint.at(2500.0, 800.0, 3060.0),
        MepWaypoint.at(2500.0, 800.0, 3170.0)
      ],
      CircuitTopology.TrunkAndBranch, LoftTrunk(-370.0, 30.0)),
    new CircuitIntent("rc_ited", "telecom", "ep_ati", ["ep_t_b1", "ep_t_b2", "ep_zap1"], 25.0,
      LoftTrunk(-260.0, 30.0), "ITED star conduits")
  ];

  final pipes = [
    new PipeIntent("rp_cold", "cold", "ep_cold_m", "ep_cold_b", 20.0, ServiceChase(wBathNorth), "Bathroom cold"),
    new PipeIntent("rp_hot", "hot", "ep_hot_m", "ep_hot_b", 20.0, ServiceChase(wBathNorth), "Bathroom hot"),
    new PipeIntent("rp_waste", "waste", "ep_w_in", "ep_w_out", 50.0, UnderSlab(250.0), "Bathroom waste", 2.0),
    new PipeIntent("rp_ref", "refrigerant", "ep_ac_in", "ep_ac_out", 40.0, WallCavity, "Living AC refrigerant"),
    new PipeIntent("rp_cond", "condensate", "ep_cd_in", "ep_cd_out", 20.0, WallCavity, "Living AC condensate", 2.0)
  ];

  // ATI grounded power socket via hollow skirting + dedicated 40mm street/roof entries & twin ZAP conduits.
  final manualRuns = [
    new ManualRunIntent("rm_ati_pwr", "ATI grounded socket", "electrical", 20.0, "10", [
      MepWaypoint.at(2500.0, 40.0, 1550.0, "ep_db"),
      MepWaypoint.at(2500.0, 40.0, 190.0, "rm_ap_1"),
      MepWaypoint.at(2500.0, 99.0, 190.0, "rm_ap_2"),
      MepWaypoint.at(2940.0, 99.0, 190.0, "rm_ap_3"),
      MepWaypoint.at(2940.0, 40.0, 190.0, "rm_ap_4"),
      MepWaypoint.at(2940.0, 40.0, 1400.0, "ep_ati_pwr")
    ], "ep_db", "ep_ati_pwr"),
    new ManualRunIntent("rm_str", "ITED street entry", "telecom", 40.0, "10", [
      MepWaypoint.at(3045.0, 40.0, 1550.0, "ep_ati"),
      MepWaypoint.at(3045.0, 40.0, 200.0, "rm_str_1"),
      MepWaypoint.at(3045.0, -361.0, 200.0, "rm_str_2"),
      MepWaypoint.at(3045.0, -361.0, -300.0, "ep_t_str")
    ], "ep_ati", "ep_t_str"),
    new ManualRunIntent("rm_ati_bus", "ITED rear bus", "telecom", 40.0, "10", [
      MepWaypoint.at(3045.0, 40.0, 1550.0, "ep_ati"),
      MepWaypoint.at(3045.0, 0.0, 1550.0, "rm_ati_back")
    ], "ep_ati", ""),
    new ManualRunIntent("rm_roof", "ITED roof entry", "telecom", 40.0, "10", [
      MepWaypoint.at(3045.0, 0.0, 1550.0, "rm_ati_back"),
      MepWaypoint.at(3045.0, 0.0, 1450.0, "rm_roof_0"),
      MepWaypoint.at(3255.0, 0.0, 1450.0, "rm_roof_1"),
      MepWaypoint.at(3255.0, 0.0, 2700.0, "rm_roof_2"),
      MepWaypoint.at(3255.0, 750.0, 2700.0, "rm_roof_3"),
      MepWaypoint.at(3255.0, 750.0, 3040.0, "ep_t_roof")
    ], "", "ep_t_roof"),
    new ManualRunIntent("rm_zap2", "ITED ZAP CC", "telecom", 25.0, "10", [
      MepWaypoint.at(3045.0, 0.0, 1550.0, "rm_ati_back"),
      MepWaypoint.at(2880.0, 0.0, 1550.0, "rm_z2_1"),
      MepWaypoint.at(2880.0, 0.0, 2760.0, "rm_z2_2"),
      MepWaypoint.at(2880.0, 500.0, 2760.0, "rm_z2_3"),
      MepWaypoint.at(2880.0, 500.0, 2900.0, "rm_z2_4"),
      MepWaypoint.at(8160.0, 500.0, 2900.0, "rm_z2_5"),
      MepWaypoint.at(8160.0, 4000.0, 2900.0, "rm_z2_6"),
      MepWaypoint.at(8160.0, 4000.0, 2760.0, "rm_z2_7"),
      MepWaypoint.at(8160.0, 4180.0, 2760.0, "rm_z2_8"),
      MepWaypoint.at(8160.0, 4180.0, 450.0, "ep_zap2")
    ], "", "ep_zap2"),
    new ManualRunIntent("rm_zap3", "ITED ZAP FO", "telecom", 25.0, "10", [
      MepWaypoint.at(3045.0, 0.0, 1550.0, "rm_ati_back"),
      MepWaypoint.at(3210.0, 0.0, 1550.0, "rm_z3_1"),
      MepWaypoint.at(3210.0, 0.0, 2760.0, "rm_z3_2"),
      MepWaypoint.at(3210.0, 680.0, 2760.0, "rm_z3_3"),
      MepWaypoint.at(3210.0, 680.0, 2850.0, "rm_z3_4"),
      MepWaypoint.at(8220.0, 680.0, 2850.0, "rm_z3_5"),
      MepWaypoint.at(8220.0, 4000.0, 2850.0, "rm_z3_6"),
      MepWaypoint.at(8220.0, 4000.0, 2760.0, "rm_z3_7"),
      MepWaypoint.at(8220.0, 4180.0, 2760.0, "rm_z3_8"),
      MepWaypoint.at(8220.0, 4180.0, 450.0, "ep_zap3")
    ], "", "ep_zap3")
  ];

  return new MepPlanIntent(endpoints, circuits, pipes, manualRuns);
}

/** Strip top-level logical serviceRuns/circuits and room-owned servicePoints so routed HXON replaces them cleanly. */
function stripLogicalServices(source:String):String {
  final lines = source.split("\n");
  final out:Array<String> = [];
  var skipBraceDepth = 0;
  for (line in lines) {
    final trimmed = line.trim();
    if (skipBraceDepth > 0) {
      for (i in 0...trimmed.length) {
        final c = trimmed.charAt(i);
        if (c == "{") skipBraceDepth++;
        else if (c == "}") skipBraceDepth--;
      }
      continue;
    }
    if (trimmed.startsWith("serviceRun ") || trimmed.startsWith("servicePoint ") || trimmed.startsWith("circuit ")) {
      var depth = 0;
      for (i in 0...trimmed.length) {
        final c = trimmed.charAt(i);
        if (c == "{") depth++;
        else if (c == "}") depth--;
      }
      skipBraceDepth = depth;
      continue;
    }
    out.push(line);
  }
  return out.join("\n");
}

@:test function cleanHouseLineCountAndExactRoomAreaParity():Void {
  final cleanDiskText = Files.readText(Path.of(cleanHousePath)).unwrap();
  final m3DiskText = Files.readText(Path.of(m3HousePath)).unwrap();
  final cleanLines = cleanDiskText.trim().split("\n").length;
  final m3Lines = m3DiskText.trim().split("\n").length;

  // Clean Casa Pátio T2 is < 350 lines (> 10x smaller than the 3,689-line housing-t2-m3.hxon!).
  Expect.that(cleanLines < 350, 'Expected clean house < 350 lines, got $cleanLines');
  Expect.that(m3Lines > cleanLines * 10, 'Expected >10x reduction: m3=$m3Lines vs clean=$cleanLines');

  final clean = Plan.loadFile(cleanHousePath).unwrap();
  final m3 = Plan.loadFile(m3HousePath).unwrap();

  // Exact footprint & usable area parity across the entire house and every room a1..a6.
  Expect.equal(clean.levels.length, 1);
  Expect.equal(clean.levels[0].spaces.length, 6);
  approx(clean.areaM2(), m3.areaM2(), 1e-6);
  approx(clean.usableAreaM2(), m3.usableAreaM2(), 1e-6);

  final cleanLevel = clean.levels[0];
  final m3Level = m3.levels[0];
  for (roomId in ["a1", "a2", "a3", "a4", "a5", "a6"]) {
    final cr = cleanLevel.spaces.find(s -> s.id == roomId) ?? throw new Exception('Missing clean $roomId');
    final mr = m3Level.spaces.find(s -> s.id == roomId) ?? throw new Exception('Missing m3 $roomId');
    Expect.equal(cr.x, mr.x);
    Expect.equal(cr.y, mr.y);
    Expect.equal(cr.width, mr.width);
    Expect.equal(cr.depth, mr.depth);
    Expect.equal(cr.use, mr.use);
    approx(cr.areaM2(), mr.areaM2(), 1e-6);
    approx(clean.roomMeasure(cleanLevel, cr).areaM2, m3.roomMeasure(m3Level, mr).areaM2, 1e-6);
  }

  // Exact opening count parity (6 doors + 6 windows) with only 5 structural wall overrides (vs 19 in m3).
  var cleanDoors = 0, cleanWindows = 0;
  for (w in cleanLevel.walls) for (o in w.openings) {
    if (o.kind == "door") cleanDoors++;
    else if (o.kind == "window") cleanWindows++;
  }
  Expect.equal(cleanDoors, 6);
  Expect.equal(cleanWindows, 6);
  Expect.equal(clean.binding.value.wall.length, 5);
  Expect.equal(m3.binding.value.wall.length, 19);
  Expect.equal(clean.components.length, 3);
}

@:test function cleanHouseSteelFramingAndConnectionAuditZeroErrors():Void {
  final clean = Plan.loadFile(cleanHousePath).unwrap();
  final framing = new ResolvedFraming(clean.building);
  final audit = new ConnectionAudit(framing);

  Expect.equal(audit.errors, 0);
  Expect.that(framing.walls.length >= 18);
  Expect.that(framing.cassettes.length > 0);
  Expect.that(audit.verifiedPins > 0);
  Expect.equal(audit.findings.filter(f -> f.code == "DISCONNECTED_GROUP").length, 0);
  Expect.equal(audit.findings.filter(f -> f.code == "ISOLATED_MEMBER").length, 0);
}

@:test function cleanHouseMepRoutingRoundTripAndCodesPtCompliance():Void {
  final clean = Plan.loadFile(cleanHousePath).unwrap();

  // 1. Clean house itself passes Portuguese code compliance (room areas, heights, windows, accessibility, electrical, ITED).
  final cleanRules = RuleResult.all(clean).unwrap();
  final cleanFails = [for (r in cleanRules) if (r.status == RuleStatus.Fail) '${r.rule} (${r.subject}): ${r.found}'];
  Expect.equal(cleanFails.join("; "), "");
  Expect.that(cleanRules.length >= 25);

  // 2. Intent-based MEP routing over clean house framing -> 0 clashes, 0 slope violations.
  final framing = new ResolvedFraming(clean.building);
  final intent = buildCleanHouseMepIntent(clean);
  final routed = MepRouter.route(clean, intent, framing).unwrap();

  Expect.equal(clashSummary(routed), "");
  Expect.equal(routed.slopeViolations.length, 0);
  Expect.that(routed.runs.length >= 12);
  Expect.that(routed.totalLengthM() > 40.0);

  // Skirting runs sit cleanly inside hollow cable skirting.
  final segments = routed.toServiceSegments();
  final skirtingSegs = segments.filter(s -> Math.abs(s.a.z - 190.0) < 0.5 && Math.abs(s.b.z - 190.0) < 0.5
    && s.length() > 100.0);
  Expect.that(skirtingSegs.length >= 2);
  for (s in skirtingSegs) Expect.that(ServiceLayout.inSkirting(clean.building, s));

  // 3. Round-trip generated HXON back through Plan.loadWithImports -> 0 clashes & 0 codes-pt failures!
  final stripped = stripLogicalServices(cleanHouseEmbedded);
  final insertAt = stripped.lastIndexOf("}");
  final circuitsBlock =
    '
  circuit "House lighting" #rcir01 { code = "01" type = "lighting" group = "A" load = 4 }
  circuit "Living sockets" #rcir03 { code = "03" type = "sockets" group = "B" }
  circuit "Bedroom 1 sockets" #rcir04 { code = "04" type = "sockets" group = "A" }
  circuit "Bedroom 2 sockets" #rcir05 { code = "05" type = "sockets" group = "B" }
';
  final routedSource = stripped.substr(0, insertAt) + circuitsBlock + "\n" + routed.toHxon(clean) + "}\n";
  final routedPlan = loadCleanWithSource(routedSource);

  Expect.equal(ServiceLayout.resolve(routedPlan).unwrap().length, segments.length);
  final roundTripClashes = [
    for (c in ServiceReview.clashes(routedPlan).unwrap()) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'
  ];
  Expect.equal(roundTripClashes.join("; "), "");

  final routedRules = RuleResult.all(routedPlan).unwrap();
  final routedFails = [for (r in routedRules) if (r.status == RuleStatus.Fail) '${r.rule} (${r.subject}): ${r.found}'];
  Expect.equal(routedFails.join("; "), "");
  // Verify ITED + RTIEBT rules actively evaluated on the routed plan.
  Expect.that(routedRules.exists(r -> r.rule == "Condutas da zona de acesso privilegiado"
    && r.status == RuleStatus.Pass));
  Expect.that(routedRules.exists(r -> r.rule == "Tomada elétrica no ATI" && r.status == RuleStatus.Pass));
  Expect.that(routedRules.exists(r -> r.rule == "Conduta da câmara na rua ao ATI" && r.status == RuleStatus.Pass));
  Expect.that(routedRules.exists(r -> r.rule == "Conduta da cobertura ao ATI" && r.status == RuleStatus.Pass));
  Expect.that(routedRules.exists(r -> r.rule == "Queda de tensão na habitação" && r.status == RuleStatus.Pass));
}

@:test function cleanHouseAdr006LockfileAndBomReconciliation():Void {
  final clean = Plan.loadFile(cleanHousePath).unwrap();
  final pins = KitLockfile.pinsFromPlan(clean).unwrap();

  function countKind(id:String):Int return pins.count(p -> p.blueprint.componentId == id);
  // 6 windows, 6 doors, 2 serviceBoxes + 1 explicit ITED component = 3 electrical_cabinet,
  // 1 explicit HVAC component, 5 sanitary fixtures, 7 kitchen cabinets (corner, prep_n, hob, sink, pantry, prep_w, counter),
  // 1 explicit service_frame component -> 29 deterministic pins!
  Expect.equal(countKind(WindowBlueprint.ID), 6);
  Expect.equal(countKind(DoorBlueprint.ID), 6);
  Expect.equal(countKind(ElectricalCabinetBlueprint.ID), 3);
  Expect.equal(countKind(HvacUnitBlueprint.ID), 1);
  Expect.equal(countKind(SanitaryFixtureBlueprint.ID), 5);
  Expect.equal(countKind(KitchenCabinetBlueprint.ID), 7);
  Expect.equal(countKind(ServiceFrameBlueprint.ID), 1);
  Expect.equal(pins.length, 29);

  // Explicit ADR-006 plan.components pinned directly under `10/component/<id>`.
  Expect.that(pins.exists(p -> p.id == "10/component/c_ac_liv"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_ited_ati"));
  Expect.that(pins.exists(p -> p.id == "10/component/c_sf_bath"));

  // Deterministic capture & clean verification.
  final lockA = KitLockfile.capturePlan(clean).unwrap();
  final lockB = KitLockfile.capturePlan(clean).unwrap();
  Expect.equal(lockA, lockB);
  final cleanReport = KitLockfile.verifyPlan(clean, lockA).unwrap();
  Expect.that(cleanReport.clean);
  Expect.equal(cleanReport.cleanEntries().length, 29);

  // Mutating an explicit ADR-006 component parameter detects exact drift on that occurrence only.
  final mutated = loadCleanWithSource(cleanHouseEmbedded.replace("value = 12000", "value = 18000"));
  final drift = KitLockfile.verifyPlan(mutated, lockA).unwrap();
  Expect.that(!drift.clean);
  Expect.equal(drift.drifted().length, 1);
  Expect.equal(drift.drifted()[0].id, "10/component/c_ac_liv");
  Expect.equal(drift.cleanEntries().length, 28);

  // Upgrade lockfile to mutated plan and confirm clean re-verification.
  final upgraded = KitLockfile.upgradePlan(mutated, lockA).unwrap();
  Expect.equal(upgraded.updatedIds.length, 1);
  Expect.equal(upgraded.updatedIds[0], "10/component/c_ac_liv");
  Expect.that(KitLockfile.verifyPlan(mutated, upgraded.lockSource).unwrap().clean);

  // BlueprintBomBridge.fromPlan reconciles all 29 top-level components + 2 recursive ServiceFrame SubAssembly children.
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
  Expect.equal(account.items.length, 31);
  Expect.equal((account.byPath("10/component/c_sf_bath") ?? throw new Exception("Missing c_sf_bath")).status,
    SupplyStatus.Supplied("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/basin") ?? throw new Exception("Missing basin")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  Expect.equal((account.byPath("10/component/c_sf_bath/wc") ?? throw new Exception("Missing wc")).status,
    SupplyStatus.Included("LOT-PREFAB-SF"));
  approx(account.total("un", QuantityBasis.Net), 12.0);
  approx(account.total("ea", QuantityBasis.Net), 17.0);
}

@:test function cleanHouseZPurlinRoofClearsGirdersWithZeroClashes():Void {
  // Swap the clean house's cassette roof to a Z-purlin roof with 2 IPE160 girders
  // referencing the clean house's south, north, and interior cross walls.
  final roofIdx = cleanHouseEmbedded.indexOf('  roof "Gable" #f9');
  Expect.that(roofIdx > 0);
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
  final zSource = cleanHouseEmbedded.substr(0, roofIdx) + zRoofBlock;
  final zPlan = loadCleanWithSource(zSource);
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

  Expect.equal(clashSummary(routed), "");
  Expect.equal(routed.slopeViolations.length, 0);
  Expect.that(routed.totalGirderHops() >= 2, 'Expected automatic girder hops, got ${routed.totalGirderHops()}');
  Expect.that(routed.girderClearances.length >= 2);
  for (gc in routed.girderClearances) {
    Expect.that(gc.ok, 'Girder clearance failed on ${gc.runId} vs ${gc.obstacleId}: ${gc.minClearanceMm}mm');
  }
}
