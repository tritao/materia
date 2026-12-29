import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.BaseCabinetSpec;
import materia.cabinetry.CabinetUnits.CountertopCutoutSpec;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.CabinetUnits.EdgeBanding;
import materia.cabinetry.CabinetUnits.GrainDirection;
import materia.cabinetry.CabinetUnits.PanelCutout;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.NestedSheet;
import materia.cabinetry.PanelNesting.PlacedPanel;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cnc.CncPost.CncPostDialect;
import std.test.Expect;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;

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
  final profile = RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 6.0, tabCount: 2, tabWidthMm: 12.0,
    tabHeightMm: 2.5, spoilboardClearanceMm: 0.2, dialect: "linuxcnc");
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

  // With tabCount = 0, no Z lifts occur at -15.5 mm.
  final noTabs = PanelCnc.generateSheet(sheet, profile with {tabCount: 0});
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
      EdgeBanding.frontEdge()),
    PanelPiece("u1/right", "u1", "Right gable", "melamine-white", 720.0, 560.0, 18.0, AlongLength,
      EdgeBanding.frontEdge()),
    PanelPiece("u1/door_1", "u1", "Door 1", "front-oak", 716.0, 596.0, 18.0, AlongLength, EdgeBanding.allEdges())
  ];
  final nesting = PanelNesting.nest(panels, SheetBoardSpec(kerfMm: 8.0)).unwrap();
  final profile = RouterProfile(dialect: "grbl", includeDrilling: true);

  final runA = PanelCnc.generateAll(nesting, profile);
  final runB = PanelCnc.generateAll(nesting, profile);

  Expect.equal(runA.length, runB.length);
  for (i in 0...runA.length) {
    Expect.equal(runA[i].filename, runB[i].filename);
    Expect.equal(runA[i].gcode, runB[i].gcode);
    Expect.equal(runA[i].summary.cutLengthMm, runB[i].summary.cutLengthMm);
    Expect.equal(runA[i].summary.rapidLengthMm, runB[i].summary.rapidLengthMm);
    Expect.equal(runA[i].summary.estimatedMinutes, runB[i].summary.estimatedMinutes);
    Expect.equal(runA[i].program.ops.length, runB[i].program.ops.length);
  }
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
    tabCount: 2, tabWidthMm: 12.0, tabHeightMm: 2.5, spoilboardClearanceMm: 0.2, dialect: "linuxcnc"));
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
  final mesh = PanelCnc.targetPanelMesh(nesting.sheets[0]);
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
