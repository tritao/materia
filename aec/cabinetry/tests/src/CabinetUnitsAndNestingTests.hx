import materia.bim.core.Assembly;
import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlot;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.ServiceBox;
import materia.bim.core.ServiceFrame;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.cabinetry.BaseCabinets;
import materia.cabinetry.CabinetMepAudit;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.PanelNesting;
import materia.drawing.dxf.DxfReader;
import std.test.Expect;

function buildSampleKitchenUnits():Array<MillworkUnit> {
  final drawerBase = CabinetUnits.baseCabinet(BaseCabinetSpec("u_drawers", label: "3-Drawer Base 600",
    kind: DrawerBase, widthMm: 600.0, depthMm: 560.0, heightMm: 720.0, plinthHeightMm: 150.0, drawerCount: 3)).unwrap();
  final sinkBase = CabinetUnits.baseCabinet(BaseCabinetSpec("u_sink", label: "Sink Base 800", kind: SinkBase,
    widthMm: 800.0, depthMm: 560.0, heightMm: 720.0, plinthHeightMm: 150.0)).unwrap();
  final hobBase = CabinetUnits.baseCabinet(BaseCabinetSpec("u_hob", label: "Hob Base 600", kind: HobBase,
    widthMm: 600.0, depthMm: 560.0, heightMm: 720.0, plinthHeightMm: 150.0, shelfCount: 1)).unwrap();
  final wallLeft = CabinetUnits.wallCabinet(WallCabinetSpec("u_wall_1", label: "Wall 600", widthMm: 600.0,
    depthMm: 350.0, heightMm: 720.0, mountElevationMm: 1450.0, shelfCount: 2)).unwrap();
  final wallMid = CabinetUnits.wallCabinet(WallCabinetSpec("u_wall_2", label: "Wall 800 Tall", widthMm: 800.0,
    depthMm: 350.0, heightMm: 1000.0, mountElevationMm: 1450.0, shelfCount: 3)).unwrap();
  final ovenTower = CabinetUnits.tallCabinet(TallCabinetSpec("u_oven_tower", label: "Oven & Microwave Tower",
    widthMm: 600.0, depthMm: 580.0, heightMm: 2100.0, plinthHeightMm: 150.0, adjustableShelfCount: 2, niches: [
      ApplianceNicheSpec("oven", 720.0, 595.0, 50.0),
      ApplianceNicheSpec("microwave", 1333.0, 380.0, 50.0)
    ])).unwrap();
  final pantryTower = CabinetUnits.tallCabinet(TallCabinetSpec("u_pantry", label: "Pantry Tower 600",
    widthMm: 600.0, depthMm: 580.0, heightMm: 2100.0, plinthHeightMm: 150.0, adjustableShelfCount: 5,
    niches: [])).unwrap();
  final worktop = CabinetUnits.countertop(CountertopSpec("u_worktop", label: "Main Worktop", runLengthMm: 2000.0,
    baseDepthMm: 560.0, thicknessMm: 38.0, elevationMm: 870.0, frontOverhangMm: 40.0, leftOverhangMm: 20.0,
    rightOverhangMm: 0.0, backsplashHeightMm: 100.0, cutouts: [
      CountertopCutoutSpec("cut_sink", "sink", 700.0, 70.0, 620.0, 440.0),
      CountertopCutoutSpec("cut_hob", "hob", 1450.0, 60.0, 500.0, 480.0)
    ])).unwrap();

  return [drawerBase, sinkBase, hobBase, wallLeft, wallMid, ovenTower, pantryTower, worktop];
}

@:test function fullKitchenMillworkUnitsAndHardwareBom():Void {
  final units = buildSampleKitchenUnits();
  final drawerBase = units[0];
  final sinkBase = units[1];
  final wallLeft = units[3];
  final wallMid = units[4];
  final ovenTower = units[5];
  final pantryTower = units[6];
  final worktop = units[7];

  // Wall cabinet preserves gables, top/bottom, back, mounting rail, shelves, door, hinge cup bores, and 4-edge banding.
  Expect.equal(wallLeft.kind, Wall);
  Expect.equal(wallLeft.panels.length, 9); // 2 gables + top + bottom + back + rail + 2 shelves + 1 door
  Expect.equal(wallLeft.hingeBores.length, 2); // 1 door <= 900 mm -> 2 hinge cup bores
  Expect.equal(wallLeft.wallBracketSetCount, 2);
  final wallGable = wallLeft.panels.find(p -> p.id == "u_wall_1/left") ?? throw Exception("Missing wall gable");
  Expect.equal(wallGable.lengthMm, 720.0);
  Expect.equal(wallGable.widthMm, 350.0);
  Expect.that(wallGable.banding.front);
  Expect.that(wallGable.banding.bottom);
  Expect.that(!wallGable.banding.top);
  Expect.equal(wallGable.banding.tapeThicknessMm, 0.4);

  // 800 x 1000 mm wall unit has 2 doors (> 600 mm) each 996 mm tall (901-1500 mm -> 3 hinges per door = 6 bores).
  Expect.equal(wallMid.doorHeightsMm.length, 2);
  Expect.equal(wallMid.hingeBores.length, 6);

  // Tall appliance tower reduces fixed shelf & deck depth by the 50 mm rear ventilation gap.
  Expect.equal(ovenTower.kind, TallAppliance);
  final fixedOvenShelf = ovenTower.panels.find(p -> p.id == "u_oven_tower/niche_1_floor")
    ?? throw Exception("Missing fixed oven shelf");
  Expect.equal(fixedOvenShelf.widthMm, 530.0); // 580 - 50 mm rear ventilation gap
  Expect.equal(ovenTower.doorHeightsMm.length, 2); // lower door (716 mm -> 2 hinges) + upper door (383 mm -> 2 hinges)
  Expect.equal(ovenTower.hingeBores.length, 4);

  // Tall pantry tower has full-height 2096 mm door (> 1500 mm -> 4 hinges).
  Expect.equal(pantryTower.kind, TallPantry);
  Expect.equal(pantryTower.doorHeightsMm.length, 1);
  Expect.equal(pantryTower.hingeBores.length, 4);

  // Countertop includes slab (2020 x 600 x 38) + backsplash upstand (2020 x 100 x 20) + 2 cutouts.
  Expect.equal(worktop.panels.length, 2);
  Expect.equal(worktop.widthMm, 2020.0);
  Expect.equal(worktop.depthMm, 600.0);
  Expect.equal(worktop.cutouts.length, 2);

  // Drawer base has 3 drawers and no doors.
  Expect.equal(drawerBase.drawerCount, 3);
  Expect.equal(drawerBase.doorHeightsMm.length, 0);
  Expect.equal(sinkBase.doorHeightsMm.length, 2); // 800 mm wide -> 2 doors

  // Hardware BOM verification across all 8 units:
  // Hinges: drawerBase(0) + sinkBase(2*2=4) + hobBase(1*2=2) + wallLeft(1*2=2)
  //       + wallMid(2*3=6) + ovenTower(2+2=4) + pantryTower(1*4=4) + worktop(0) = 22
  // Drawer slides: 3
  // Handles: 3 drawers + (2 + 1 + 1 + 2 + 2 + 1) doors = 12
  // Adjustable shelves: 0 + 0 + 1 + 2 + 3 + 2 + 5 + 0 = 13 -> 52 shelf pins
  // Plinth legs: 5 floor-standing carcasses * 4 = 20
  // Wall bracket sets: 2 wall cabinets * 2 = 4
  final schedule = CabinetHardware.summarize(units);
  Expect.equal(schedule.hingeCount, 22);
  Expect.equal(schedule.drawerSlidePairs, 3);
  Expect.equal(schedule.handleCount, 12);
  Expect.equal(schedule.shelfPinCount, 52);
  Expect.equal(schedule.plinthLegCount, 20);
  Expect.equal(schedule.wallBracketSets, 4);

  // Edge banding grouped by tape thickness: 0.4 mm carcass vs 2.0 mm fronts/worktop.
  Expect.equal(schedule.edgeBandingByThickness.length, 2);
  Expect.equal(schedule.edgeBandingByThickness[0].tapeThicknessMm, 0.4);
  Expect.equal(schedule.edgeBandingByThickness[1].tapeThicknessMm, 2.0);
  Expect.that(schedule.edgeBandingByThickness[0].lengthM > 20.0);
  Expect.that(schedule.edgeBandingByThickness[1].lengthM > 20.0);
  Expect.equal(schedule.totalEdgeBandingM,
    CabinetModel.round3(schedule.edgeBandingByThickness[0].lengthM + schedule.edgeBandingByThickness[1].lengthM));

  // Bridge from existing CabinetModel.plan produces matching panel count and hinge counts.
  final legacyPlan = CabinetModel.plan(CabinetModel.standardBaseSpec());
  final bridged = CabinetUnits.fromCabinetPlan("legacy_1", "Legacy Base", legacyPlan);
  Expect.equal(bridged.panels.length, legacyPlan.panelCount);
  Expect.equal(bridged.plinthLegCount, 4);
}

@:test function countertopRejectsInvalidCutoutMarginsAndOverlap():Void {
  // Too close to front edge: depth = 600, offsetY = 120, cutoutDepth = 450 -> front margin = 30 < 50 mm.
  final frontFail = CabinetUnits.countertop(CountertopSpec("ct_front", runLengthMm: 1800.0, cutouts: [
    CountertopCutoutSpec("c1", "sink", 200.0, 120.0, 600.0, 450.0)
  ]));
  Expect.that(frontFail.isErr());

  // Too close to back edge: offsetY = 20 < 50 mm.
  final backFail = CabinetUnits.countertop(CountertopSpec("ct_back", runLengthMm: 1800.0, cutouts: [
    CountertopCutoutSpec("c1", "hob", 200.0, 20.0, 560.0, 480.0)
  ]));
  Expect.that(backFail.isErr());

  // Too close to left edge: offsetX = 30 < 50 mm.
  final edgeFail = CabinetUnits.countertop(CountertopSpec("ct_edge", runLengthMm: 1800.0, cutouts: [
    CountertopCutoutSpec("c1", "sink", 30.0, 70.0, 500.0, 440.0)
  ]));
  Expect.that(edgeFail.isErr());

  // Two cutouts closer than minCutoutSpacingMm (80 mm): gap = 750 - 700 = 50 mm.
  final spacingFail = CabinetUnits.countertop(CountertopSpec("ct_gap", runLengthMm: 1800.0, cutouts: [
    CountertopCutoutSpec("c1", "sink", 200.0, 70.0, 500.0, 440.0),
    CountertopCutoutSpec("c2", "hob", 750.0, 70.0, 500.0, 440.0)
  ]));
  Expect.that(spacingFail.isErr());
}

@:test function panelNestingGuaranteesBoundsKerfUtilizationAndDxfRoundTrip():Void {
  final units = buildSampleKitchenUnits();
  // Nest all cabinet wood/melamine panels (excluding 38 mm worktop slab which is a postformed counter blank).
  final panels:Array<PanelPiece> = [];
  for (unit in units) {
    if (unit.kind == Countertop) continue;
    for (panel in unit.panels) panels.push(panel);
  }

  final board = SheetBoardSpec.euroStandard(18.0, false);
  final result = PanelNesting.nest(panels, board).unwrap();
  final resultAgain = PanelNesting.nest(panels, board).unwrap();

  // Deterministic nesting across repeated calls.
  Expect.equal(result.sheetCount, resultAgain.sheetCount);
  Expect.equal(result.panelCount, panels.length);
  Expect.equal(result.utilization, resultAgain.utilization);
  Expect.that(result.sheetCount >= 3); // melamine-white 18mm, front-slab 18mm, mdf-back 8mm, drawer 16mm
  Expect.that(result.utilization > 0.0 && result.utilization <= 1.0);
  Expect.that(result.totalWasteAreaM2 >= 0.0);
  Expect.that(result.totalEdgeBandingM > 0.0);

  var totalPlaced = 0;
  for (sheet in result.sheets) {
    Expect.that(sheet.utilization > 0.0 && sheet.utilization <= 1.0);
    totalPlaced += sheet.placements.length;

    final minX = sheet.trimMarginMm - 1e-3;
    final minY = sheet.trimMarginMm - 1e-3;
    final maxX = sheet.boardLengthMm - sheet.trimMarginMm + 1e-3;
    final maxY = sheet.boardWidthMm - sheet.trimMarginMm + 1e-3;

    // Verify all placements lie within usable board bounds.
    for (p in sheet.placements) {
      Expect.that(p.x >= minX);
      Expect.that(p.y >= minY);
      Expect.that(p.x + p.width <= maxX);
      Expect.that(p.y + p.height <= maxY);
    }

    // Verify zero overlaps and at least kerfMm spacing between every pair of placements on the sheet.
    for (i in 0...sheet.placements.length) {
      final a = sheet.placements[i];
      for (j in (i + 1)...sheet.placements.length) {
        final b = sheet.placements[j];
        final sepX = (a.x + a.width + sheet.kerfMm <= b.x + 1e-3) || (b.x + b.width + sheet.kerfMm <= a.x + 1e-3);
        final sepY = (a.y + a.height + sheet.kerfMm <= b.y + 1e-3) || (b.y + b.height + sheet.kerfMm <= a.y + 1e-3);
        Expect.that(sepX || sepY);
      }
    }

    // Round-trip every nested sheet through AutoCAD R12 DXF via materia.drawing.dxf.DxfReader.tryRead!
    final dxfText = PanelNesting.toDxf(sheet);
    final parsed = DxfReader.tryRead(dxfText).unwrap();
    Expect.equal(parsed.warnings.length, 0);
    // 4 curves for board REFERENCE + 4 for trim ETCH + 4 per panel/cutout on OUTLINE + 4 per dado on DADO
    // + 1 circle per drill on DRILL + 1 callout line per banded edge on BANDING.
    var cutoutCount = 0;
    var dadoCount = 0;
    var drillCount = 0;
    var bandingCount = 0;
    for (p in sheet.placements) {
      cutoutCount += p.cutouts.length;
      dadoCount += p.dados.length;
      drillCount += p.drills.length;
      if (p.banding.front) bandingCount++;
      if (p.banding.back) bandingCount++;
      if (p.banding.top) bandingCount++;
      if (p.banding.bottom) bandingCount++;
    }
    Expect.equal(parsed.curves.length,
      8 + (sheet.placements.length + cutoutCount + dadoCount) * 4 + drillCount + bandingCount);
    Expect.equal(parsed.curves.count(c -> c.layer == "OUTLINE"), (sheet.placements.length + cutoutCount) * 4);
    Expect.equal(parsed.curves.count(c -> c.layer == "DADO"), dadoCount * 4);
    Expect.equal(parsed.curves.count(c -> c.layer == "DRILL"), drillCount);
    Expect.equal(parsed.curves.count(c -> c.layer == "BANDING"), bandingCount);
    Expect.equal(parsed.curves.count(c -> c.layer == "REFERENCE"), 4);
    Expect.equal(parsed.labels.length, sheet.placements.length + 1); // header + 1 label per panel

    // Verify SVG output renders cleanly as well.
    final svg = PanelNesting.toSvg(sheet);
    Expect.that(svg.startsWith("<svg "));
    Expect.that(svg.contains('id="OUTLINE"'));
    Expect.that(svg.contains('id="TEXT"'));
  }
  Expect.equal(totalPlaced, panels.length);

  // Oversized panel exceeding usable board area returns Err.
  final oversized = PanelPiece("too_big", "u_big", "Oversized panel", "melamine-white", 2900.0, 600.0, 18.0,
    AlongLength, EdgeBanding.none());
  Expect.that(PanelNesting.nest([oversized], board).isErr());

  // Grain-locked board refuses rotation of grain-oriented panels even when rotated would fit.
  final grainLockedBoard = SheetBoardSpec.plywoodStandard(18.0, true); // 2440 x 1220 -> usable 2420 x 1200
  final crossGrainPanel = PanelPiece("cross_grain", "u_cg", "Tall narrow panel", "oak-veneer", 1300.0, 600.0, 18.0,
    AlongWidth, EdgeBanding.frontEdge(2.0));
  // AlongWidth requires widthMm (600) along X and lengthMm (1300) along Y -> 1300 > 1200 -> Err!
  Expect.that(PanelNesting.nest([crossGrainPanel], grainLockedBoard).isErr());
}

@:test function mepClearanceAuditPassesCleanKitchenAndCatchesViolations():Void {
  // Build a coordinated 2600 mm kitchen run along X (wall back at y = 0, cabinets extend into y = 0..600):
  //   x =    0.. 600: Drawer base (height 870)
  //   x =  600..1400: Sink base (height 870, gables at x=609 and x=1391)
  //   x = 1400..2000: Hob base (height 870)
  //   x = 2000..2600: Tall fridge/oven appliance tower (height 2250)
  //   x =    0..2000: Countertop at z=870..908 (sink cutout 700..1320, hob cutout 1450..1950)
  //   x =    0.. 600: Wall cabinet at z=1450 (clearance above worktop = 542 mm >= 450 mm)
  //   x =  600..1400: Wall cabinet at z=1450 (clearance above sink worktop = 542 mm >= 450 mm)
  //   (open extraction hood zone above hob at x=1400..2000, z=1600)
  final drawerBase = CabinetUnits.baseCabinet(BaseCabinetSpec("base_1", kind: DrawerBase, widthMm: 600.0,
    drawerCount: 3)).unwrap();
  final sinkBase = CabinetUnits.baseCabinet(BaseCabinetSpec("sink_1", kind: SinkBase, widthMm: 800.0)).unwrap();
  final hobBase = CabinetUnits.baseCabinet(BaseCabinetSpec("hob_1", kind: HobBase, widthMm: 600.0)).unwrap();
  final fridgeTower = CabinetUnits.tallCabinet(TallCabinetSpec("fridge_tower", widthMm: 600.0, depthMm: 580.0,
    heightMm: 2100.0, niches: [ApplianceNicheSpec("fridge", 50.0, 1780.0, 50.0)])).unwrap();
  final countertop = CabinetUnits.countertop(CountertopSpec("ct_main", runLengthMm: 2000.0, thicknessMm: 38.0,
    elevationMm: 870.0, cutouts: [
      CountertopCutoutSpec("cut_sink", "sink", 700.0, 70.0, 620.0, 440.0),
      CountertopCutoutSpec("cut_hob", "hob", 1450.0, 60.0, 500.0, 480.0)
    ])).unwrap();
  final wall1 = CabinetUnits.wallCabinet(WallCabinetSpec("wall_1", widthMm: 600.0, mountElevationMm: 1450.0)).unwrap();
  final wall2 = CabinetUnits.wallCabinet(WallCabinetSpec("wall_2", widthMm: 800.0, mountElevationMm: 1450.0)).unwrap();

  final placedClean:Array<PlacedMillworkUnit> = [
    PlacedMillworkUnit(drawerBase, 0.0, 0.0, 0.0),
    PlacedMillworkUnit(sinkBase, 600.0, 0.0, 0.0),
    PlacedMillworkUnit(hobBase, 1400.0, 0.0, 0.0),
    PlacedMillworkUnit(fridgeTower, 2000.0, 0.0, 0.0),
    PlacedMillworkUnit(countertop, 0.0, 0.0, 870.0),
    PlacedMillworkUnit(wall1, 0.0, 0.0, 1450.0),
    PlacedMillworkUnit(wall2, 600.0, 0.0, 1450.0)
  ];

  // Well-coordinated MEP fixtures:
  // - Electrical panel clear of run at x=3000
  // - ServiceFrame recessed behind wall at y=-150..0 (does not collide with cabinets at y>=0)
  // - Backsplash socket at x=300, z=1100 (between worktop 908 and wall cabinet 1450)
  // - Sink cold/hot water and drain centered in sink cavity at x=925, 1000, 1075 (well clear of gables at 609 & 1391)
  // - Extraction hood duct at x=1700, z=1850 (open space above hob, no overlapping wall cabinet)
  final cleanBoxes = [ServiceBox("sb_main", "Main Panel", "L0", 3000, -80, 1300, 400, 80, 600, 24)];
  final cleanFrames = [ServiceFrame("sf_plumb", "Plumbing Frame", "L0", 600, -150, 800, 150, 1100, 0, South, "40x40",
    400, [500])];
  final cleanPoints = [
    MepServicePoint("sock_counter", "Counter Socket", ElectricalSocket, 300.0, 0.0, 1100.0),
    MepServicePoint("cw_sink", "Cold Water", ColdWater, 1075.0, 0.0, 580.0),
    MepServicePoint("hw_sink", "Hot Water", HotWater, 925.0, 0.0, 580.0),
    MepServicePoint("drain_sink", "Sink Drain", Drain, 1000.0, 0.0, 500.0),
    MepServicePoint("hood_duct", "Extraction Hood", ExtractionHood, 1700.0, 0.0, 1850.0)
  ];

  final cleanIssues = CabinetMepAudit.audit(MepAuditInput(placedClean, cleanBoxes, cleanFrames, cleanPoints,
    MepAuditConfig()));
  Expect.equal(cleanIssues.length, 0);

  // Now introduce the 3 required violation scenarios + extra edge violations:
  // 1. Socket trapped directly behind fixed fridge tower (x=2300, y=0, z=1100)
  // 2. Drain hitting sink-base left gable (x=612 is within 9 + 25 = 34 mm of gable center 609)
  // 3. Wall cabinet mounted too low directly above hob (z=1450 -> clearance 542 mm < 650 mm)
  // 4. Telecom ServiceBox trapped below worktop behind drawer base (x=200, z=400)
  // 5. Low wall cabinet above normal counter (z=1300 -> clearance 392 mm < 450 mm)
  final lowWallAboveHob = CabinetUnits.wallCabinet(WallCabinetSpec("wall_hob_low", widthMm: 600.0,
    mountElevationMm: 1450.0)).unwrap();
  final lowWallAboveCounter = CabinetUnits.wallCabinet(WallCabinetSpec("wall_counter_low", widthMm: 600.0,
    mountElevationMm: 1300.0)).unwrap();

  final badUnits = placedClean.copy();
  badUnits.push(PlacedMillworkUnit(lowWallAboveHob, 1400.0, 0.0, 1450.0));
  badUnits[5] = PlacedMillworkUnit(lowWallAboveCounter, 0.0, 0.0, 1300.0);

  final badBoxes = [
    ServiceBox("sb_telecom_trapped", "Telecom Box", "L0", 150, -50, 350, 250, 80, 300, 0)
  ];
  final badFrames = [
    ServiceFrame("sf_clash", "Intruding Frame", "L0", 600, 100, 800, 150, 1100, 0, South, "40x40", 400, [500])
  ];
  final badPoints = [
    MepServicePoint("sock_behind_fridge", "Fridge Socket", ElectricalSocket, 2300.0, 0.0, 1100.0),
    MepServicePoint("drain_on_gable", "Misaligned Drain", Drain, 612.0, 0.0, 500.0),
    MepServicePoint("cw_wrong_unit", "Water Behind Drawers", ColdWater, 300.0, 0.0, 500.0),
    MepServicePoint("hood_clash", "Hood Extraction", ExtractionHood, 1700.0, 0.0, 1800.0)
  ];

  final issues = CabinetMepAudit.audit(MepAuditInput(badUnits, badBoxes, badFrames, badPoints, MepAuditConfig()));

  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_BEHIND_TALL
    && i.unitId == "fridge_tower" && i.serviceId == "sock_behind_fridge"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_PLUMBING_HITS_GABLE
    && i.unitId == "sink_1" && i.serviceId == "drain_on_gable"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_PLUMBING_OUTSIDE_SINK
    && i.unitId == "base_1" && i.serviceId == "cw_wrong_unit"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_FRAME_COLLISION
    && i.unitId == "sink_1" && i.serviceId == "sf_clash"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_WALL_CLEARANCE_HOB
    && i.unitId == "wall_hob_low" && i.serviceId == "cut_hob"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_WALL_CLEARANCE_WORKTOP
    && i.unitId == "wall_counter_low"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_BELOW_WORKTOP
    && i.serviceId == "sb_telecom_trapped"));
  Expect.that(issues.exists(i -> i.code == CabinetMepAudit.CODE_WALL_OVERLAPS_SERVICE
    && i.unitId == "wall_hob_low" && i.serviceId == "hood_clash"));
}

@:test function sheetBoardSpecForModeMatchesCncRouterAndPanelSawPresets():Void {
  final cnc = SheetBoardSpec.forMode(materia.cabinetry.PanelNesting.SheetCuttingMode.CncRouter);
  Expect.equal(cnc, SheetBoardSpec.euroCnc());
  Expect.equal(cnc.kerfMm, 8.0);
  Expect.equal(cnc.trimMarginMm, 10.0);

  final bigBit = SheetBoardSpec.forMode(materia.cabinetry.PanelNesting.SheetCuttingMode.CncRouter, 18.0, false, 10.0);
  Expect.equal(bigBit.kerfMm, 12.0);
  Expect.equal(bigBit.trimMarginMm, 10.0);

  final saw = SheetBoardSpec.forMode(materia.cabinetry.PanelNesting.SheetCuttingMode.PanelSaw);
  Expect.equal(saw, SheetBoardSpec.euroStandard());
  Expect.equal(saw.kerfMm, 4.0);
}

@:test function baseCabinetsProjectsMixedSlotsAndElevatedWallRuns():Void {
  final asm = Assembly("e1", "Wall", 100.0, [Layer("e11", "Core", 100.0)]);
  final baseRun = CabinetRun("c1", "Kitchen base run", 200, 4, true, [
    CabinetSlot("u1", "3-Drawer Base", CabinetSlotKind.Drawer, 600, 3, 0),
    CabinetSlot("u2", "Sink Base", CabinetSlotKind.Sink, 800, 0, 0),
    CabinetSlot("u3", "Hob Base", CabinetSlotKind.Hob, 600, 0, 1),
    CabinetSlot("u4", "Fridge Tower", CabinetSlotKind.Tall, 600, 0, 4)
  ], 0);
  final wallRun = CabinetRun("w1", "Kitchen upper run", 200, 2, true, [
    CabinetSlot("uw1", "Upper Left", CabinetSlotKind.Wall, 700, 0, 2),
    CabinetSlot("uw2", "Upper Right", CabinetSlotKind.Wall, 700, 0, 2)
  ], 1500);
  // Low window at [1700, 2100] with sill 850, height 550 (top 1400 mm) clears both hob base [0, 720] and wallRun [1500, 2220].
  final lowWin = Opening("win1", "Window", "window", 1700, 400, 550, 850, 0, 0);
  final wall = Wall("a1", "Kitchen Wall", "", "", "", asm, 0, 0, false, 3200, [lowWin], 0, 0, baseRun,
    wallCabinetRuns: [wallRun]);
  final storey = Storey("10", "Ground", 0, 2700, 2700, [], [], [], [wall]);

  final baseParts = BaseCabinets.partsForRun(wall, storey, baseRun);
  final wallParts = BaseCabinets.partsForRun(wall, storey, wallRun);
  final allParts = BaseCabinets.parts(wall, storey);
  Expect.equal(allParts.length, baseParts.length + wallParts.length);

  // Tall fridge tower (slot 4) reaches 2100 mm height and starts at cumulative along 200 + 600 + 800 + 600 = 2200 mm.
  final tallLeft = baseParts.find(p -> p.component.id == "c1/cabinet/4/left")
    ?? throw Exception("Missing tall tower left gable");
  Expect.equal(tallLeft.component.along, 2200.0);
  Expect.equal(tallLeft.component.base + tallLeft.component.height, 2100.0);

  // Sink (slot 2) and hob (slot 3) use open-top front/back stretcher rails instead of a solid top deck.
  Expect.that(baseParts.exists(p -> p.component.id == "c1/cabinet/2/top_front_rail"));
  Expect.that(baseParts.exists(p -> p.component.id == "c1/cabinet/3/top_back_rail"));
  Expect.that(!baseParts.exists(p -> p.component.id == "c1/cabinet/2/top"));

  // Elevated wall run starts at custom elevation 1500 mm, has 320 mm depth, and spans 2 x 700 mm.
  final upperLeft = wallParts.find(p -> p.component.id == "w1/cabinet/1/left")
    ?? throw Exception("Missing upper left gable");
  final upperRight = wallParts.find(p -> p.component.id == "w1/cabinet/2/left")
    ?? throw Exception("Missing upper right gable");
  Expect.equal(upperLeft.component.along, 200.0);
  Expect.equal(upperRight.component.along, 900.0);
  Expect.equal(upperLeft.component.base, 1500.0);
  Expect.equal(upperLeft.component.depth, 320.0);
  Expect.equal(upperLeft.component.height, 720.0);

  // A window overlapping [1500, 2220] horizontally with wallRun throws an intersection error.
  final clashWin = Opening("win2", "Tall Window", "window", 300, 500, 1000, 900, 0, 0);
  final clashWall = wall.with(openings: [clashWin]);
  var threw = false;
  try {
    _ = BaseCabinets.partsForRun(clashWall, storey, wallRun);
  } catch (_:Exception) {
    threw = true;
  }
  Expect.that(threw, "Expected upper wallRun intersecting window to throw");
}
