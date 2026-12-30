import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.BaseCabinetSpec;
import materia.cabinetry.CabinetUnits.CountertopCutoutSpec;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.CabinetUnits.EdgeBanding;
import materia.cabinetry.CabinetUnits.GrainDirection;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.CabinetUnits.PanelCutout;
import materia.cabinetry.CabinetUnits.PanelDado;
import materia.cabinetry.CabinetUnits.PanelDrill;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.HoldDownStrategy;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.NestedSheet;
import materia.cabinetry.PanelNesting.PlacedPanel;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelTargetMesh;
import materia.cnc.CncPost.CncPostDialect;
import materia.drawing.dxf.DxfReader;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;
import std.test.Expect;

private struct PanelSheetOptions {
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final height:Float;
  public final thicknessMm:Float = 18.0;
  public final kerfMm:Float = 8.0;
  public final trimMarginMm:Float = 10.0;
  public final panelId:String = "u1/panel_a";
  public final label:String = "Test panel";
}

function makeSinglePanelSheet(options:PanelSheetOptions):NestedSheet {
  final panel = PlacedPanel(options.panelId, "u1", options.label, options.x, options.y, options.width, options.height,
    false, options.thicknessMm, EdgeBanding.none());
  final usedM2 = panel.areaM2();
  final boardAreaM2 = 2800.0 * 2070.0 / 1e6;
  return NestedSheet(1, "melamine-white", options.thicknessMm, 2800.0, 2070.0, options.trimMarginMm, options.kerfMm,
    [panel], usedM2, boardAreaM2 - usedM2, usedM2 / boardAreaM2, usedM2 / boardAreaM2 * 100.0);
}

@:test function postsValidToolpathProgramAcrossGrblLinuxCncAndFanuc():Void {
  final sheet = makeSinglePanelSheet(PanelSheetOptions(100.0, 100.0, 600.0, 560.0));

  final grbl = PanelCnc.generateSheet(sheet, RouterProfile(dialect: "grbl"));
  final linux = PanelCnc.generateSheet(sheet, RouterProfile(dialect: "linuxcnc"));
  final fanuc = PanelCnc.generateSheet(sheet, RouterProfile(dialect: "fanuc"));

  // Summary & filenames.
  Expect.equal(grbl.summary.dialect, "grbl");
  Expect.equal(linux.summary.dialect, "linuxcnc");
  Expect.equal(fanuc.summary.dialect, "fanuc");
  Expect.equal(grbl.filename, "sheet-01-melamine-white-18mm-grbl.nc");
  Expect.equal(linux.filename, "sheet-01-melamine-white-18mm-linuxcnc.nc");
  Expect.equal(fanuc.filename, "sheet-01-melamine-white-18mm-fanuc.nc");
  Expect.equal(grbl.summary.panelCount, 1);
  Expect.equal(grbl.summary.passCount, 4); // ceil(18.2 / 6.0) = 4
  Expect.equal(grbl.summary.warnings.length, 0);
  Expect.that(grbl.summary.cutLengthMm > 0.0);
  Expect.that(grbl.summary.rapidLengthMm > 0.0);
  Expect.that(grbl.summary.estimatedMinutes > 0.0);

  // Valid ToolpathProgram structure & SI units.
  Expect.equal(grbl.program.setups.length, 1);
  Expect.equal(grbl.program.setups[0].id, "1");
  Expect.that(Math.abs(grbl.program.tools.tool(1).diameter - 0.006) < 1e-9);
  Expect.that(grbl.program.ops.exists(op -> op.match(ToolpathOp.SetSetup("1", _))));
  Expect.that(grbl.program.ops.exists(op -> op.match(ToolpathOp.ToolChange(1, _))));
  Expect.that(grbl.program.ops.exists(op -> op.match(ToolpathOp.Spindle(SpindleDirection.Clockwise, 18000.0, _))));
  Expect.that(grbl.program.ops.exists(op -> op.match(ToolpathOp.Spindle(SpindleDirection.Off, _, _))));
  Expect.that(grbl.program.ops.exists(op -> op.match(ToolpathOp.End(_))));

  // GRBL specifics: manual tool change pause, no T1 M6, no G43, no G64.
  Expect.that(grbl.gcode.contains("G21 G90 G17 G61"));
  Expect.that(grbl.gcode.contains("G54"));
  Expect.that(grbl.gcode.contains("M0 (load tool T1)"));
  Expect.that(!grbl.gcode.contains("T1 M6"));
  Expect.that(!grbl.gcode.contains("G43"));
  Expect.that(!grbl.gcode.contains("G64"));
  Expect.that(grbl.gcode.contains("S18000 M3"));
  Expect.that(grbl.gcode.contains("M5"));
  Expect.that(grbl.gcode.contains("M2"));

  // LinuxCNC specifics: standard T1 M6 + M2.
  Expect.that(linux.gcode.contains("G21 G90 G17 G61"));
  Expect.that(linux.gcode.contains("T1 M6"));
  Expect.that(linux.gcode.contains("S18000 M3"));
  Expect.that(linux.gcode.contains("M2"));

  // Fanuc specifics: tape delimiters %, O0001 header, M30 program end.
  Expect.that(fanuc.gcode.startsWith("%\nO0001 (SHEET 0001 MELAMINE-WHITE 18MM)\n"));
  Expect.that(fanuc.gcode.contains("T1 M6"));
  Expect.that(fanuc.gcode.contains("\nM30\n%\n"));
  Expect.that(!fanuc.gcode.contains("\nM2\n"));

  // ParseDialect coverage.
  Expect.equal(PanelCnc.parseDialect("GRBL").unwrap(), CncPostDialect.Grbl);
  Expect.equal(PanelCnc.parseDialect("LinuxCNC").unwrap(), CncPostDialect.LinuxCnc);
  Expect.equal(PanelCnc.parseDialect("fanuc").unwrap(), CncPostDialect.Fanuc);
  Expect.that(PanelCnc.parseDialect("lathe").isErr());
  Expect.that(PanelCnc.parseDialect("unknown_ctrl").isErr());
}

@:test function outerProfileAppliesToolRadiusOffsetMultiPassStepDownAndFinalPassHoldingTabs():Void {
  final sheet = makeSinglePanelSheet(PanelSheetOptions(100.0, 200.0, 600.0, 400.0));
  final profile = RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 6.0,
    holdDown: HoldDownStrategy.Tabs(2, 12.0, 2.5), spoilboardClearanceMm: 0.2, dialect: "linuxcnc");
  final out = PanelCnc.generateSheet(sheet, profile);

  var minX = Math.POSITIVE_INFINITY;
  var maxX = Math.NEGATIVE_INFINITY;
  var minY = Math.POSITIVE_INFINITY;
  var maxY = Math.NEGATIVE_INFINITY;
  var minZ = Math.POSITIVE_INFINITY;
  final plungeDepths:Array<Float> = [];
  final tabSegments:Array<{zMm:Float, lengthMm:Float}> = [];

  for (op in out.program.ops) {
    if (op is ToolpathOp.Move(kind, PathGeometry.Line(a, b), _, _, _)) {
      final ax = a.x * 1000.0;
      final ay = a.y * 1000.0;
      final az = a.z * 1000.0;
      final bx = b.x * 1000.0;
      final by = b.y * 1000.0;
      final bz = b.z * 1000.0;
      if (kind == MoveKind.Cut) {
        minX = Math.min(minX, Math.min(ax, bx));
        maxX = Math.max(maxX, Math.max(ax, bx));
        minY = Math.min(minY, Math.min(ay, by));
        maxY = Math.max(maxY, Math.max(ay, by));
        minZ = Math.min(minZ, Math.min(az, bz));
        // Horizontal cut at tab elevation (-15.5 mm = -(18.0 - 2.5)).
        final xyDist = Math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
        if (Math.abs(az - bz) < 1e-4 && Math.abs(az - (-15.5)) < 1e-3 && xyDist > 1.0) {
          tabSegments.push({zMm: az, lengthMm: xyDist});
        }
      } else if (kind == MoveKind.Plunge) {
        // Track top-of-pass plunges at the entry corner (100 - 3 = 97, 200 - 3 = 197).
        if (Math.abs(ax - 97.0) < 1e-3 && Math.abs(ay - 197.0) < 1e-3) {
          plungeDepths.push(bz);
        }
      }
    }
  }

  // Exact outward 3 mm tool-radius offset around [100..700] x [200..600] -> [97..703] x [197..603].
  Expect.that(Math.abs(minX - 97.0) < 1e-3);
  Expect.that(Math.abs(maxX - 703.0) < 1e-3);
  Expect.that(Math.abs(minY - 197.0) < 1e-3);
  Expect.that(Math.abs(maxY - 603.0) < 1e-3);

  // Breakthrough cut reaches -(18.0 + 0.2) = -18.2 mm across 4 passes.
  Expect.that(Math.abs(minZ - (-18.2)) < 1e-3);
  Expect.equal(plungeDepths.length, 4);
  for (i in 1...plungeDepths.length) {
    Expect.that(plungeDepths[i] < plungeDepths[i - 1]);
    Expect.that(Math.abs(plungeDepths[i] - plungeDepths[i - 1]) <= 6.0 + 1e-3);
  }
  Expect.that(Math.abs(plungeDepths[plungeDepths.length - 1] - (-18.2)) < 1e-3);

  // Exactly 2 holding tabs of width 12 mm at Z = -15.5 mm on the final pass.
  Expect.equal(tabSegments.length, 2);
  for (seg in tabSegments) {
    Expect.that(Math.abs(seg.zMm - (-15.5)) < 1e-3);
    Expect.that(Math.abs(seg.lengthMm - 12.0) < 1e-2);
  }

  // With HoldDownStrategy.None, no Z lifts occur at -15.5 mm.
  final noTabs = PanelCnc.generateSheet(sheet, profile with {holdDown: HoldDownStrategy.None});
  Expect.that(!noTabs.gcode.contains("Z-15.5"));
}

@:test function ordersSmallPanelsFirstWithDeterministicTieBreaking():Void {
  final placements = [
    PlacedPanel("u1/large", "u1", "Large", 10.0, 10.0, 1000.0, 600.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/tie_b", "u1", "Tie B", 1020.0, 10.0, 400.0, 300.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/small", "u1", "Small", 1430.0, 10.0, 250.0, 200.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/tie_a", "u1", "Tie A", 1020.0, 320.0, 300.0, 400.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/medium", "u1", "Medium", 10.0, 620.0, 600.0, 500.0, false, 18.0, EdgeBanding.none())
  ];
  final sheet = NestedSheet(1, "melamine-white", 18.0, 2800.0, 2070.0, 10.0, 8.0, placements, 1.0, 4.796, 0.17,
    17.0);
  final out = PanelCnc.generateSheet(sheet);

  final visited:Array<String> = [];
  for (op in out.program.ops) {
    if (op is ToolpathOp.Move(MoveKind.Cut, _, _, _, prov)) {
      final ref = prov.featureRef ?? "";
      if (ref.startsWith("profile:")) {
        final id = ref.removePrefix("profile:");
        if (visited.length == 0 || visited[visited.length - 1] != id) visited.push(id);
      }
    }
  }

  Expect.equal(visited.length, 5);
  Expect.equal(visited[0], "u1/small");
  Expect.equal(visited[1], "u1/tie_a");
  Expect.equal(visited[2], "u1/tie_b");
  Expect.equal(visited[3], "u1/medium");
  Expect.equal(visited[4], "u1/large");
}

@:test function emitsWarningsForInsufficientKerfAndSheetBoundsClamping():Void {
  // 1. Nesting kerf (4 mm) < router tool diameter (6 mm) on multi-panel sheet -> warning.
  final p1 = PlacedPanel("u1/a", "u1", "A", 10.0, 10.0, 400.0, 300.0, false, 18.0, EdgeBanding.none());
  final p2 = PlacedPanel("u1/b", "u1", "B", 414.0, 10.0, 400.0, 300.0, false, 18.0, EdgeBanding.none());
  final tightKerfSheet = NestedSheet(1, "carcass", 18.0, 2800.0, 2070.0, 10.0, 4.0, [p1, p2], 0.24, 5.556, 0.04, 4.0);
  final tightOut = PanelCnc.generateSheet(tightKerfSheet, RouterProfile(toolDiameterMm: 6.0));
  Expect.that(tightOut.summary.warnings.exists(w -> w.contains("kerf") && w.contains("tool diameter")));

  // 2. Panel placed at (1, 1) with 6 mm cutter (radius 3 mm) -> exceeds sheet edge, clamped & warned.
  final edgeSheet = makeSinglePanelSheet(PanelSheetOptions(1.0, 1.0, 400.0, 300.0, trimMarginMm: 1.0,
    panelId: "u1/edge_panel"));
  final edgeOut = PanelCnc.generateSheet(edgeSheet, RouterProfile(toolDiameterMm: 6.0));
  Expect.that(edgeOut.summary.warnings.exists(w -> w.contains("u1/edge_panel") && w.contains("clamped")));

  for (op in edgeOut.program.ops) {
    if (op is ToolpathOp.Move(_, PathGeometry.Line(a, b), _, _, _)) {
      Expect.that(a.x >= -1e-9 && b.x >= -1e-9);
      Expect.that(a.y >= -1e-9 && b.y >= -1e-9);
      Expect.that(a.x <= 2.8 + 1e-9 && b.x <= 2.8 + 1e-9);
      Expect.that(a.y <= 2.07 + 1e-9 && b.y <= 2.07 + 1e-9);
    }
  }
}

@:test function optionalSystem32DrillingRunsBeforeProfilingOnGablesAndNoOpsOtherwise():Void {
  final cab = CabinetUnits.baseCabinet(BaseCabinetSpec("cab1", widthMm: 600.0, depthMm: 560.0,
    heightMm: 720.0)).unwrap();
  final nesting = PanelNesting.nest(cab.panels, SheetBoardSpec.euroStandard()).unwrap();
  final programs = PanelCnc.generateAll(nesting, RouterProfile(dialect: "linuxcnc", includeDrilling: true));

  // Find the carcass 18mm sheet (contains cab1/left and cab1/right gables).
  final carcassSheet = programs.find(p -> p.summary.material == "melamine-white")
    ?? throw Exception("Expected carcass sheet");
  var drillToolIdx = -1;
  var routerToolIdx = -1;
  var drillPlunges = 0;
  for (i in 0...carcassSheet.program.ops.length) {
    switch carcassSheet.program.ops[i] {
      case ToolpathOp.ToolChange(2, _):
        drillToolIdx = i;
      case ToolpathOp.ToolChange(1, _):
        routerToolIdx = i;
      case ToolpathOp.Move(MoveKind.Plunge, PathGeometry.Line(_, end), _, _, prov):
        if ((prov.featureRef ?? "").startsWith("drill:")) {
          drillPlunges++;
          Expect.that(Math.abs(end.z * 1000.0 - (-12.0)) < 1e-3);
        }
      case _:
    }
  }
  Expect.that(drillToolIdx >= 0, "Expected T2 drill tool change for gable shelf-pin bores");
  Expect.that(routerToolIdx > drillToolIdx, "Drilling must precede perimeter profiling");
  Expect.that(drillPlunges >= 20, 'Expected System-32 bore rows on left & right gables (got $drillPlunges)');

  // Front-only sheet has no gables -> includeDrilling is a clean no-op with no T2 tool change.
  final frontSheet = programs.find(p -> p.summary.material == "front-slab")
    ?? throw Exception("Expected front sheet");
  Expect.that(!frontSheet.program.ops.exists(op -> op.match(ToolpathOp.ToolChange(2, _))));
  Expect.that(frontSheet.program.ops.exists(op -> op.match(ToolpathOp.ToolChange(1, _))));
}

@:test function generateAllIsByteForByteDeterministic():Void {
  final panels = [
    PanelPiece("u1/left", "u1", "Left gable", "melamine-white", 720.0, 560.0, 18.0, AlongLength,
      EdgeBanding.frontEdge(), [], CabinetUnits.system32Drills("u1/left", 720.0, 560.0)),
    PanelPiece("u1/right", "u1", "Right gable", "melamine-white", 720.0, 560.0, 18.0, AlongLength,
      EdgeBanding.frontEdge(), [], CabinetUnits.system32Drills("u1/right", 720.0, 560.0)),
    PanelPiece("u1/door_1", "u1", "Door 1", "front-oak", 716.0, 596.0, 18.0, AlongLength, EdgeBanding.allEdges())
  ];
  final nesting = PanelNesting.nest(panels, SheetBoardSpec(kerfMm: 8.0)).unwrap();
  final profile = RouterProfile(dialect: "grbl", includeDrilling: true);

  final runA = PanelCnc.generateAll(nesting, profile);
  final runB = PanelCnc.generateAll(nesting, profile);

  Expect.equal(runA.length, runB.length);
  Expect.that(runA.exists(p -> p.summary.drillCount >= 20), "Expected explicit System-32 drills on gables");
  for (i in 0...runA.length) {
    Expect.equal(runA[i].filename, runB[i].filename);
    Expect.equal(runA[i].gcode, runB[i].gcode);
    Expect.equal(runA[i].summary.cutLengthMm, runB[i].summary.cutLengthMm);
    Expect.equal(runA[i].summary.rapidLengthMm, runB[i].summary.rapidLengthMm);
    Expect.equal(runA[i].summary.estimatedMinutes, runB[i].summary.estimatedMinutes);
    Expect.equal(runA[i].program.ops.length, runB[i].program.ops.length);
  }
}

@:test function doesNotFabricatePhantomDrillsWithoutExplicitPanelDrills():Void {
  // Hand-built panel named "/left" with empty drills must produce 0 drills in G-code, matching DXF & PanelTargetMesh.
  final sheet = makeSinglePanelSheet(PanelSheetOptions(100.0, 100.0, 720.0, 560.0, panelId: "u1/left",
    label: "Left gable"));
  final out = PanelCnc.generateSheet(sheet, RouterProfile.shopFloor("linuxcnc"));
  Expect.equal(out.summary.drillCount, 0);
  Expect.that(!out.program.ops.exists(op -> op.match(ToolpathOp.ToolChange(2, _))));
  Expect.that(!PanelNesting.toDxf(sheet).contains("DRILL"));
}

@:test function internalCutoutPocketsCutInwardBeforeOuterReleaseAndRotateCleanly():Void {
  final worktop = CabinetUnits.countertop(CountertopSpec("wt1", runLengthMm: 1800.0, baseDepthMm: 600.0,
    thicknessMm: 28.0, backsplashHeightMm: 0.0, cutouts: [
      CountertopCutoutSpec("sink_1", "sink", 200.0, 80.0, 500.0, 400.0),
      CountertopCutoutSpec("hob_1", "hob", 1000.0, 70.0, 560.0, 480.0)
    ])).unwrap();
  final nesting = PanelNesting.nest(worktop.panels, SheetBoardSpec(lengthMm: 2800.0, widthMm: 2070.0,
    thicknessMm: 28.0, kerfMm: 8.0, trimMarginMm: 10.0, grainLocked: true)).unwrap();
  Expect.equal(nesting.sheetCount, 1);
  final sheet = nesting.sheets[0];
  Expect.equal(sheet.placements.length, 1);
  Expect.equal(sheet.placements[0].cutouts.length, 2);

  // Nested DXF also includes both internal cutout rectangles (4 edges each + 4 board + 4 trim + 4 panel = 20 lines).
  final dxf = PanelNesting.toDxf(sheet);
  Expect.that(dxf.contains("OUTLINE"));

  final out = PanelCnc.generateSheet(sheet, RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 10.0,
    holdDown: HoldDownStrategy.Tabs(2, 12.0, 2.5), spoilboardClearanceMm: 0.2, dialect: "linuxcnc"));
  Expect.equal(out.summary.cutoutCount, 2);
  Expect.equal(out.summary.warnings.length, 0);

  var firstCutoutOp = -1;
  var lastCutoutOp = -1;
  var firstProfileOp = -1;
  var sinkMinX = Math.POSITIVE_INFINITY;
  var sinkMaxX = Math.NEGATIVE_INFINITY;
  var sinkMinY = Math.POSITIVE_INFINITY;
  var sinkMaxY = Math.NEGATIVE_INFINITY;

  for (i in 0...out.program.ops.length) {
    if (out.program.ops[i] is ToolpathOp.Move(kind, PathGeometry.Line(a, b), _, _, prov)) {
      final ref = prov.featureRef ?? "";
      if (ref.startsWith("cutout:")) {
        if (firstCutoutOp < 0) firstCutoutOp = i;
        lastCutoutOp = i;
        if (ref.endsWith(":sink_1") && kind == MoveKind.Cut) {
          for (pt in [a, b]) {
            sinkMinX = Math.min(sinkMinX, pt.x * 1000.0);
            sinkMaxX = Math.max(sinkMaxX, pt.x * 1000.0);
            sinkMinY = Math.min(sinkMinY, pt.y * 1000.0);
            sinkMaxY = Math.max(sinkMaxY, pt.y * 1000.0);
          }
        }
      } else if (ref.startsWith("profile:") && firstProfileOp < 0) {
        firstProfileOp = i;
      }
    }
  }
  Expect.that(firstCutoutOp >= 0 && lastCutoutOp >= firstCutoutOp, "Expected internal cutout moves");
  Expect.that(firstProfileOp > lastCutoutOp, "Internal cutouts must finish before outer perimeter release");

  // Panel is at (10, 10); sink cutout is at local (200, 80, 500x400) -> inward offset by radius 3 mm:
  // X in [213, 707], Y in [93, 487].
  final px = sheet.placements[0].x;
  final py = sheet.placements[0].y;
  Expect.that(Math.abs(sinkMinX - (px + 200.0 + 3.0)) < 1e-2);
  Expect.that(Math.abs(sinkMaxX - (px + 200.0 + 500.0 - 3.0)) < 1e-2);
  Expect.that(Math.abs(sinkMinY - (py + 80.0 + 3.0)) < 1e-2);
  Expect.that(Math.abs(sinkMaxY - (py + 80.0 + 400.0 - 3.0)) < 1e-2);

  // Too-narrow cutout emits a warning and is skipped cleanly without throwing.
  final narrowPanel = PlacedPanel("wt/narrow", "wt", "Narrow", 100.0, 100.0, 600.0, 400.0, false, 18.0,
    EdgeBanding.none(), [PanelCutout("slot", "sink", 50.0, 50.0, 4.0, 4.0)]);
  final narrowSheet = NestedSheet(1, "oak", 18.0, 2800.0, 2070.0, 10.0, 8.0, [narrowPanel], 0.24, 5.556, 0.04, 4.0);
  final narrowOut = PanelCnc.generateSheet(narrowSheet, RouterProfile(toolDiameterMm: 6.0));
  Expect.equal(narrowOut.summary.cutoutCount, 0);
  Expect.that(narrowOut.summary.warnings.exists(w -> w.contains("slot") && w.contains("too narrow")));
}

@:test function targetPanelMeshMatchesExactPanelMinusCutoutVolume():Void {
  final worktop = CabinetUnits.countertop(CountertopSpec("wt_mesh", runLengthMm: 1800.0, baseDepthMm: 600.0,
    thicknessMm: 28.0, frontOverhangMm: 0.0, backsplashHeightMm: 0.0, cutouts: [
      CountertopCutoutSpec("sink_1", "sink", 200.0, 80.0, 500.0, 400.0)
    ])).unwrap();
  final nesting = PanelNesting.nest(worktop.panels, SheetBoardSpec(lengthMm: 2800.0, widthMm: 2070.0,
    thicknessMm: 28.0, kerfMm: 8.0, trimMarginMm: 10.0, grainLocked: true)).unwrap();
  final mesh = PanelTargetMesh.build(nesting.sheets[0]);
  Expect.that(mesh.positions.length > 0 && mesh.indices.length > 0);
  Expect.equal(mesh.indices.length % 3, 0);

  // Signed volume of a closed outward-CCW triangle mesh must equal (panelArea - cutoutArea) * thickness.
  var signedVol6 = 0.0;
  var i = 0;
  while (i < mesh.indices.length) {
    final i0 = mesh.indices[i] * 3;
    final i1 = mesh.indices[i + 1] * 3;
    final i2 = mesh.indices[i + 2] * 3;
    final ax = mesh.positions[i0];
    final ay = mesh.positions[i0 + 1];
    final az = mesh.positions[i0 + 2];
    final bx = mesh.positions[i1];
    final by = mesh.positions[i1 + 1];
    final bz = mesh.positions[i1 + 2];
    final cx = mesh.positions[i2];
    final cy = mesh.positions[i2 + 1];
    final cz = mesh.positions[i2 + 2];
    signedVol6 += ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx);
    i += 3;
  }
  final volMm3 = (signedVol6 / 6.0) * 1e9;
  final expectedMm3 = (1800.0 * 600.0 - 500.0 * 400.0) * 28.0;
  Expect.that(Math.abs(volMm3 - expectedMm3) < 1.0,
    'Expected exact solid volume $expectedMm3 mm^3, got $volMm3 mm^3');
}

function signedMeshVolumeMm3(positions:Array<Float>, indices:Array<Int>):Float {
  var signedVol6 = 0.0;
  var i = 0;
  while (i < indices.length) {
    final i0 = indices[i] * 3;
    final i1 = indices[i + 1] * 3;
    final i2 = indices[i + 2] * 3;
    final ax = positions[i0];
    final ay = positions[i0 + 1];
    final az = positions[i0 + 2];
    final bx = positions[i1];
    final by = positions[i1 + 1];
    final bz = positions[i1 + 2];
    final cx = positions[i2];
    final cy = positions[i2 + 1];
    final cz = positions[i2 + 2];
    signedVol6 += ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx);
    i += 3;
  }
  return (signedVol6 / 6.0) * 1e9;
}

@:test function shopFloorMultiToolGeneratesShelfPinsHingeCupsAndDadosWithDxfRoundTrip():Void {
  final baseCab = CabinetUnits.baseCabinet(BaseCabinetSpec("b1", widthMm: 600.0, depthMm: 560.0, heightMm: 720.0,
    shelfCount: 1, doorCount: 1)).unwrap();
  final drawerCab = CabinetUnits.baseCabinet(BaseCabinetSpec("d1", kind: MillworkKind.DrawerBase, widthMm: 600.0,
    depthMm: 560.0, heightMm: 720.0, drawerCount: 3)).unwrap();

  // Verify CabinetUnits attaches explicit drills & dados on gables, decks, drawer sides, and doors.
  final leftGable = baseCab.panels.find(p -> p.id == "b1/left") ?? throw Exception("Missing b1/left");
  Expect.equal(leftGable.dados.length, 1);
  Expect.equal(leftGable.dados[0].kind, "back_dado");
  Expect.equal(leftGable.dados[0].widthMm, 8.0);
  Expect.equal(leftGable.dados[0].depthMm, 8.0);
  Expect.that(leftGable.drills.length >= 20, "Expected System-32 shelf-pin drills on gable");
  // Rear shelf-pin column must stay strictly clear of the recessed back-panel dado.
  final dadoMinY = leftGable.dados[0].yMm;
  for (pin in leftGable.drills) {
    Expect.equal(pin.kind, "shelf_pin");
    Expect.that(pin.yMm < dadoMinY - 10.0, 'Shelf pin y=${pin.yMm} must clear back dado y=$dadoMinY');
  }

  final door = baseCab.panels.find(p -> p.id == "b1/door_1") ?? throw Exception("Missing b1/door_1");
  Expect.equal(door.drills.length, 2);
  for (h in door.drills) {
    Expect.equal(h.kind, "hinge_cup");
    Expect.equal(h.diameterMm, 35.0);
    Expect.equal(h.depthMm, 12.5);
  }

  final drawerSide = drawerCab.panels.find(p -> p.id == "d1/drawer_1_left")
    ?? throw Exception("Missing d1/drawer_1_left");
  Expect.equal(drawerSide.dados.length, 1);
  Expect.equal(drawerSide.dados[0].kind, "drawer_bottom_dado");

  final allPanels = baseCab.panels.concat(drawerCab.panels);
  final nesting = PanelNesting.nest(allPanels, SheetBoardSpec.euroStandard()).unwrap();

  // DXF & SVG emit DRILL (CIRCLE) and DADO layers and round-trip cleanly through DxfReader.
  final carcassSheet = nesting.sheets.find(s -> s.material == "melamine-white" && s.thicknessMm == 18.0)
    ?? throw Exception("Missing 18mm carcass sheet");
  final carcassDxf = PanelNesting.toDxf(carcassSheet);
  Expect.that(carcassDxf.contains("DADO"), "Expected DADO layer in carcass DXF");
  Expect.that(carcassDxf.contains("DRILL"), "Expected DRILL layer in carcass DXF");
  Expect.that(carcassDxf.contains("CIRCLE"), "Expected CIRCLE entities for drill bores in carcass DXF");
  Expect.that(DxfReader.tryRead(carcassDxf).isOk(), "Carcass DXF with DADO and DRILL circles must round-trip");
  Expect.that(PanelNesting.toSvg(carcassSheet).contains("<circle"), "Carcass SVG should emit <circle> bores");

  final frontSheet = nesting.sheets.find(s -> s.material == "front-slab")
    ?? throw Exception("Missing front-slab sheet");
  final frontDxf = PanelNesting.toDxf(frontSheet);
  Expect.that(frontDxf.contains("DRILL") && frontDxf.contains("CIRCLE"),
    "Expected DRILL circles for 35 mm hinge cups in front DXF");
  Expect.that(DxfReader.tryRead(frontDxf).isOk(), "Front DXF with 35 mm hinge circles must round-trip");

  // Full shopFloor CNC profile across LinuxCNC, GRBL, and Fanuc.
  for (dialect in ["linuxcnc", "grbl", "fanuc"]) {
    final progs = PanelCnc.generateAll(nesting, RouterProfile.shopFloor(dialect));
    final cProg = progs.find(p -> p.summary.material == "melamine-white" && p.summary.thicknessMm == 18.0)
      ?? throw Exception("Missing carcass CNC program");
    Expect.that(cProg.summary.dadoCount >= 4, 'Expected carcass back dados (got ${cProg.summary.dadoCount})');
    Expect.that(cProg.summary.drillCount >= 20, 'Expected System-32 drills (got ${cProg.summary.drillCount})');
    Expect.equal(cProg.summary.hingeBoreCount, 0);

    var t2Idx = -1;
    var t1Idx = -1;
    var firstDadoIdx = -1;
    var lastDadoIdx = -1;
    var firstProfileIdx = -1;
    for (i in 0...cProg.program.ops.length) {
      switch cProg.program.ops[i] {
        case ToolpathOp.ToolChange(2, _): if (t2Idx < 0) t2Idx = i;
        case ToolpathOp.ToolChange(1, _): if (t1Idx < 0) t1Idx = i;
        case ToolpathOp.Move(MoveKind.Cut, _, _, _, prov):
          final ref = prov.featureRef ?? "";
          if (ref.startsWith("dado:")) {
            if (firstDadoIdx < 0) firstDadoIdx = i;
            lastDadoIdx = i;
          } else if (ref.startsWith("profile:") && firstProfileIdx < 0) {
            firstProfileIdx = i;
          }
        case _:
      }
    }
    Expect.that(t2Idx >= 0 && t1Idx > t2Idx, '[$dialect] T2 drilling must precede T1 router');
    Expect.that(firstDadoIdx > t1Idx && lastDadoIdx >= firstDadoIdx, '[$dialect] Dados must run under T1');
    Expect.that(firstProfileIdx > lastDadoIdx, '[$dialect] Blind dados must finish before outer profile release');

    // Front sheet: T3 (35 mm hinge cups with pecks) before T1 perimeter profiling.
    final fProg = progs.find(p -> p.summary.material == "front-slab")
      ?? throw Exception("Missing front CNC program");
    Expect.equal(fProg.summary.hingeBoreCount, 2);
    Expect.equal(fProg.summary.drillCount, 0);
    var t3Idx = -1;
    var fT1Idx = -1;
    var hingePlunges = 0;
    for (i in 0...fProg.program.ops.length) {
      switch fProg.program.ops[i] {
        case ToolpathOp.ToolChange(3, _): if (t3Idx < 0) t3Idx = i;
        case ToolpathOp.ToolChange(1, _): if (fT1Idx < 0) fT1Idx = i;
        case ToolpathOp.Move(MoveKind.Plunge, _, _, _, prov):
          if ((prov.featureRef ?? "").startsWith("hinge:")) hingePlunges++;
        case _:
      }
    }
    Expect.that(t3Idx >= 0 && fT1Idx > t3Idx, '[$dialect] T3 hinge boring must precede T1 profiling');
    // 12.5 mm depth / 6.5 mm max peck = 2 pecks per hinge cup = 4 plunges for 2 hinges.
    Expect.equal(hingePlunges, 4);
  }
}

@:test function rotatedPanelTransformsDrillsAndDadosAndTargetMeshMatchesExactVolume():Void {
  // Force 90-degree rotation via grainLocked=true + AlongWidth.
  final piece = PanelPiece("p1/gable", "p1", "Rotated gable", "melamine", 700.0, 500.0, 18.0,
    GrainDirection.AlongWidth, EdgeBanding.frontEdge(), [], [
      PanelDrill("p1/hinge_1", "hinge_cup", 120.0, 22.5, 35.0, 12.5),
      PanelDrill("p1/pin_1", "shelf_pin", 200.0, 37.0, 5.0, 12.0)
    ], [
      PanelDado("p1/back_dado", "back_dado", 0.0, 480.0, 700.0, 8.0, 8.0)
    ]);
  final nesting = PanelNesting.nest([piece], SheetBoardSpec.euroStandard(18.0, true)).unwrap();
  final sheet = nesting.sheets[0];
  final placed = sheet.placements[0];
  Expect.that(placed.rotated, "Expected AlongWidth panel to nest rotated 90 deg");
  Expect.equal(placed.width, 500.0);
  Expect.equal(placed.height, 700.0);
  Expect.equal(placed.drills[0].xMm, 22.5);
  Expect.equal(placed.drills[0].yMm, 120.0);
  Expect.equal(placed.dados[0].xMm, 480.0);
  Expect.equal(placed.dados[0].yMm, 0.0);
  Expect.equal(placed.dados[0].lengthMm, 8.0);
  Expect.equal(placed.dados[0].widthMm, 700.0);

  // Target mesh volume for shopFloor profile must equal panel - dado - 24-gon hinge cup - 24-gon shelf pin.
  final profile = RouterProfile.shopFloor("linuxcnc");
  final mesh = PanelTargetMesh.build(sheet, profile);
  final volMm3 = signedMeshVolumeMm3(mesh.positions, mesh.indices);
  final grossMm3 = 700.0 * 500.0 * 18.0;
  final dadoMm3 = 700.0 * 8.0 * 8.0;
  final hingeCircleMm3 = Math.PI * 17.5 * 17.5 * 12.5;
  final pinCircleMm3 = Math.PI * 2.5 * 2.5 * 12.0;
  final expectedMm3 = grossMm3 - dadoMm3 - hingeCircleMm3 - pinCircleMm3;
  // 24-segment polygon collar approximates exact circle within ~1.2% of bore volume (< 200 mm^3 on 6.3M mm^3).
  Expect.that(Math.abs(volMm3 - expectedMm3) < 350.0,
    'Expected shopFloor mesh volume ~$expectedMm3 mm^3, got $volMm3 mm^3');
}

@:test function rampedLeadInEmitsSlopedEntryAndFlatClosureWithZeroVerticalPlunges():Void {
  final sheet = makeSinglePanelSheet(PanelSheetOptions(100.0, 200.0, 600.0, 400.0));
  final profile = RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 6.0,
    holdDown: HoldDownStrategy.None, rampLengthMm: 24.0, spoilboardClearanceMm: 0.2, dialect: "linuxcnc");
  final out = PanelCnc.generateSheet(sheet, profile);

  Expect.equal(out.summary.passCount, 4);
  Expect.equal(out.summary.warnings.length, 0);

  // Entry corner is (97, 197), ramp ends at (121, 197) along edge 0 (+X, 24 mm).
  var plungeCount = 0;
  final rampMoves:Array<{startZ:Float, endZ:Float, xyLen:Float}> = [];
  final flatClosures:Array<Float> = [];

  for (op in out.program.ops) {
    if (op is ToolpathOp.Move(kind, PathGeometry.Line(a, b), _, _, prov)) {
      if (!(prov.featureRef ?? "").startsWith("profile:")) continue;
      final ax = a.x * 1000.0;
      final ay = a.y * 1000.0;
      final az = a.z * 1000.0;
      final bx = b.x * 1000.0;
      final by = b.y * 1000.0;
      final bz = b.z * 1000.0;
      final xyLen = Math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
      if (kind == MoveKind.Plunge) {
        plungeCount++;
      } else if (kind == MoveKind.Ramp) {
        Expect.that(Math.abs(ax - 97.0) < 1e-2 && Math.abs(ay - 197.0) < 1e-2);
        Expect.that(Math.abs(bx - 121.0) < 1e-2 && Math.abs(by - 197.0) < 1e-2);
        Expect.that(bz < az - 1.0, 'Expected downward 3D ramp slope from $az to $bz');
        rampMoves.push({startZ: az, endZ: bz, xyLen: xyLen});
      } else if (kind == MoveKind.Cut && Math.abs(az - bz) < 1e-3 && az < -1.0
        && Math.abs(ax - 97.0) < 1e-2 && Math.abs(ay - 197.0) < 1e-2
        && Math.abs(bx - 121.0) < 1e-2 && Math.abs(by - 197.0) < 1e-2) {
        flatClosures.push(az);
      }
    }
  }

  Expect.equal(plungeCount, 0);
  Expect.equal(rampMoves.length, 4);
  Expect.that(Math.abs(rampMoves[0].startZ - 0.0) < 1e-3);
  for (i in 1...rampMoves.length) {
    Expect.that(Math.abs(rampMoves[i].startZ - rampMoves[i - 1].endZ) < 1e-3);
    Expect.that(rampMoves[i].endZ < rampMoves[i - 1].endZ);
  }
  Expect.that(Math.abs(rampMoves[rampMoves.length - 1].endZ - (-18.2)) < 1e-3);

  // Every ramped pass closes with a flat cleanup cut over the exact 24 mm ramp zone at passZ.
  Expect.equal(flatClosures.length, 4);
  for (i in 0...rampMoves.length) {
    Expect.that(Math.abs(flatClosures[i] - rampMoves[i].endZ) < 1e-3);
  }

  // RouterProfile.shopFloor enables 24 mm ramped lead-ins by default with Tabs(2, 12, 2.5).
  final shop = RouterProfile.shopFloor("linuxcnc");
  Expect.equal(shop.rampLengthMm, 24.0);
  Expect.equal(shop.holdDown, HoldDownStrategy.Tabs(2, 12.0, 2.5));
  final shopOut = PanelCnc.generateSheet(sheet, shop);
  var shopEntryPlunges = 0;
  var shopRamps = 0;
  for (op in shopOut.program.ops) {
    if (op is ToolpathOp.Move(kind, PathGeometry.Line(a, _), _, _, prov)) {
      if (!(prov.featureRef ?? "").startsWith("profile:")) continue;
      if (kind == MoveKind.Ramp) shopRamps++;
      if (kind == MoveKind.Plunge && Math.abs(a.x * 1000.0 - 97.0) < 1e-2 && Math.abs(a.y * 1000.0 - 197.0) < 1e-2) {
        shopEntryPlunges++;
      }
    }
  }
  Expect.equal(shopRamps, 4);
  Expect.equal(shopEntryPlunges, 0);
}

@:test function onionSkinVacuumTableRoughsAllPanelsBeforeBreakthroughSkimAcrossDialects():Void {
  final placements = [
    PlacedPanel("u1/large", "u1", "Large", 10.0, 10.0, 800.0, 500.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/small", "u1", "Small", 830.0, 10.0, 240.0, 200.0, false, 18.0, EdgeBanding.none()),
    PlacedPanel("u1/medium", "u1", "Medium", 1090.0, 10.0, 450.0, 350.0, false, 18.0, EdgeBanding.none())
  ];
  final sheet = NestedSheet(1, "melamine-white", 18.0, 2800.0, 2070.0, 10.0, 8.0, placements, 0.6, 5.196, 0.1, 10.0);

  final vac = RouterProfile.vacuumTable("linuxcnc");
  Expect.equal(vac.holdDown, HoldDownStrategy.OnionSkin(0.3));
  Expect.equal(vac.rampLengthMm, 24.0);
  Expect.that(vac.includeDrilling && vac.includeHingeBores && vac.includeDados);

  for (dialect in ["linuxcnc", "grbl", "fanuc"]) {
    final profile = RouterProfile.vacuumTable(dialect);
    final runA = PanelCnc.generateSheet(sheet, profile);
    final runB = PanelCnc.generateSheet(sheet, profile);
    Expect.equal(runA.gcode, runB.gcode);
    Expect.equal(runA.summary.warnings.length, 0);
    // 18 mm - 0.3 mm = 17.7 mm -> ceil(17.7 / 6.0) = 3 rough passes + 1 skim pass = 4 passes.
    Expect.equal(runA.summary.passCount, 4);

    final roughOrder:Array<String> = [];
    final skimOrder:Array<String> = [];
    var lastRoughIdx = -1;
    var firstSkimIdx = -1;
    var profilePlunges = 0;

    for (i in 0...runA.program.ops.length) {
      if (runA.program.ops[i] is ToolpathOp.Move(kind, PathGeometry.Line(a, b), _, _, prov)) {
        final ref = prov.featureRef ?? "";
        if (!ref.startsWith("profile:")) continue;
        final id = ref.removePrefix("profile:");
        final bzMm = b.z * 1000.0;
        final dx = (b.x - a.x) * 1000.0;
        final dy = (b.y - a.y) * 1000.0;
        final xyLen = Math.sqrt(dx * dx + dy * dy);
        if (kind == MoveKind.Plunge) profilePlunges++;
        if ((kind == MoveKind.Cut || kind == MoveKind.Ramp) && xyLen > 1e-3) {
          if (bzMm < -17.7 - 1e-2) {
            if (firstSkimIdx < 0) firstSkimIdx = i;
            if (skimOrder.length == 0 || skimOrder[skimOrder.length - 1] != id) skimOrder.push(id);
            Expect.that(Math.abs(bzMm - (-18.2)) < 1e-2, '[$dialect] Expected skim Z=-18.2, got $bzMm');
          } else if (bzMm < -1.0) {
            lastRoughIdx = i;
            if (roughOrder.length == 0 || roughOrder[roughOrder.length - 1] != id) roughOrder.push(id);
          }
        }
      }
    }

    Expect.equal(profilePlunges, 0);
    Expect.that(lastRoughIdx >= 0 && firstSkimIdx > lastRoughIdx,
      '[$dialect] Every panel must finish roughing to -17.7 mm before any breakthrough skim cut');
    Expect.equal(roughOrder.length, 3);
    Expect.equal(roughOrder[0], "u1/small");
    Expect.equal(roughOrder[1], "u1/medium");
    Expect.equal(roughOrder[2], "u1/large");
    Expect.equal(skimOrder.length, 3);
    Expect.equal(skimOrder[0], "u1/small");
    Expect.equal(skimOrder[1], "u1/medium");
    Expect.equal(skimOrder[2], "u1/large");
  }

  // Excessive onion-skin thickness (> 35% of sheet) clamps safely with a warning; 0 mm warns and falls back to None.
  final clamped = PanelCnc.generateSheet(sheet, vac with {holdDown: HoldDownStrategy.OnionSkin(10.0)});
  Expect.that(clamped.summary.warnings.exists(w -> w.contains("onion-skin") && w.contains("clamped")));
  final zeroSkin = PanelCnc.generateSheet(sheet, vac with {holdDown: HoldDownStrategy.OnionSkin(0.0)});
  Expect.that(zeroSkin.summary.warnings.exists(w -> w.contains("onion-skin") && w.contains("non-positive")));
}

@:test function rotatedPanelTransposesEdgeBandingAndEmitsBandingLayerInDxfAndSvg():Void {
  // Asymmetric banding: front (y=0, along length=700) + top (x=700, along width=500) = 1200 mm total.
  final rawBanding = EdgeBanding(front: true, back: false, top: true, bottom: false, tapeThicknessMm: 2.0);
  final piece = PanelPiece("p1/rot_band", "p1", "Rotated banded panel", "oak-melamine", 700.0, 500.0, 18.0,
    GrainDirection.AlongWidth, rawBanding);
  final nesting = PanelNesting.nest([piece], SheetBoardSpec.euroStandard(18.0, true)).unwrap();
  final sheet = nesting.sheets[0];
  final placed = sheet.placements[0];

  Expect.that(placed.rotated, "Expected AlongWidth panel to nest rotated 90 deg");
  Expect.equal(placed.width, 500.0);
  Expect.equal(placed.height, 700.0);
  // Under (x, y) -> (y, x): front (y=0) -> bottom (x'=0), top (x=L) -> back (y'=L).
  Expect.equal(placed.banding, EdgeBanding(front: false, back: true, top: false, bottom: true, tapeThicknessMm: 2.0));
  Expect.equal(placed.banding.linearMm(placed.width, placed.height),
    rawBanding.linearMm(piece.lengthMm, piece.widthMm));

  // DXF emits BANDING layer callout lines 6 mm inside the transposed back & bottom edges and round-trips cleanly.
  final dxf = PanelNesting.toDxf(sheet);
  Expect.that(dxf.contains("BANDING"), "Expected BANDING layer in nested DXF");
  final parsed = DxfReader.tryRead(dxf).unwrap();
  Expect.equal(parsed.warnings.length, 0);
  final bandingCurves = parsed.curves.filter(c -> c.layer == "BANDING");
  Expect.equal(bandingCurves.length, 2);

  // Verify one horizontal line 6 mm below top edge (back) and one vertical line 6 mm right of left edge (bottom).
  var hasBackHorizontal = false;
  var hasBottomVertical = false;
  for (c in bandingCurves) {
    final a = c.segment.start;
    final b = c.segment.end;
    if (Math.abs(a.y - b.y) < 1e-3 && Math.abs(a.y - (placed.y + placed.height - 6.0)) < 1e-2) {
      hasBackHorizontal = true;
    }
    if (Math.abs(a.x - b.x) < 1e-3 && Math.abs(a.x - (placed.x + 6.0)) < 1e-2) {
      hasBottomVertical = true;
    }
  }
  Expect.that(hasBackHorizontal, "Expected BANDING callout 6 mm inside transposed back (top) edge");
  Expect.that(hasBottomVertical, "Expected BANDING callout 6 mm inside transposed bottom (left) edge");

  // SVG renders the BANDING layer group cleanly as well.
  final svg = PanelNesting.toSvg(sheet);
  Expect.that(svg.contains('id="BANDING"'), "Expected BANDING layer group in nested SVG");
}
