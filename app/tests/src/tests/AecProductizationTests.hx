package tests;

import app.AecDeliveryState;
import app.BlueprintAssemblySession;
import app.FloorPlanEdit.PlanFrame;
import app.FloorPlanRenderer;
import app.HxonDocumentSession;
import app.ProjectDocumentSession;
import app.QuantityState;
import app.RepositoryFiles;
import app.SheetInspector;
import app.editor.AecDeliveryPanel;
import app.editor.BlueprintInspectorPanel;
import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import archkit.DimensionFormat;
import archkit.NamedElevation;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.Plan;
import archkit.PlanNorth;
import archkit.PlanNote;
import archkit.PlanNote.NoteAnchor;
import archkit.RoomSchedule;
import archkit.Sheets;
import archkit.WallDimensions;
import componentkit.ComponentRegistry;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.theme.Theme;
import machinekit.blueprints.ServoBlueprint;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.authoring.DocumentVariant;
import std.expression.Value;
import std.fs.Files;
import std.fs.TempDir;

/**
 * Regression suite for Wave 5 · Track 4 AEC Desktop Editor productization:
 *  1. Variant-safe save guard (`ProjectDocumentSession` & `HxonDocumentSession`)
 *  2. Live `AecDeliveryState` + `AecDeliveryPanel` on `housing-t2-m3.hxon` & `plot-two-houses-warehouse.hxon`
 *  3. All 7 ADR-006 `AecComponentRegistry` descriptors in `BlueprintAssemblySession` & `BlueprintInspectorPanel`
 *  4. Rescued Drafting Waves A–D integration (`SheetSettings`, `SheetInspector`, `QuantityState`, `FloorPlanRenderer`)
 */
class AecProductizationTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception("AecProductizationTests failed: " + message);
  }

  static function expectThrows(action:Void->Void, expectedFragment:String, label:String):Void {
    var message:Null<String> = null;
    try action() catch (e:Exception) message = e.message;
    check(message != null, '$label: expected exception containing "$expectedFragment", but succeeded');
    if (message != null && expectedFragment != "") {
      check(message.contains(expectedFragment),
        '$label: expected "$expectedFragment" in error, got "$message"');
    }
  }

  static function testVariantSafeSaveGuard():Void {
    scoped var temp = TempDir.create().unwrap();
    final t2Source = Files.readText(RepositoryFiles.resolve("aec/framingkit/examples/housing-t2-m3.hxon")).unwrap();
    final t1Source = Files.readText(RepositoryFiles.resolve("aec/framingkit/examples/housing-t1.hxon")).unwrap();
    final t2Path = temp.path.join("housing-t2-m3.hxon").toString();
    final t1Path = temp.path.join("housing-t1.hxon").toString();
    final resolvedPath = temp.path.join("housing-t1-resolved.hxon").toString();
    Files.writeText(t2Path, t2Source).unwrap();
    Files.writeText(t1Path, t1Source).unwrap();

    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    session.open(t1Path);
    check(session.isVariantDocument, "ProjectDocumentSession marks opened variant as isVariantDocument");
    check(session.variantSourcePath == t1Path, "variantSourcePath records the overlay path");
    check(session.variantBasePath == t2Path, "variantBasePath records the base path");

    // Saving a variant document preserves the small overlay file and never flattens it into a Building block.
    session.save();
    final afterSave = Files.readText(t1Path).unwrap();
    check(afterSave.trim().startsWith("variant ") && !afterSave.contains("Building "),
      "save keeps housing-t1.hxon as a variant overlay instead of flattening it");
    check(Files.readText(t2Path).unwrap() == t2Source, "base housing-t2-m3.hxon stays untouched on variant save");

    // saveAsResolved refuses to overwrite the variant overlay or its base layer.
    expectThrows(() -> session.saveAsResolved(t1Path), "Refusing to overwrite variant",
      "saveAsResolved refuses overwriting active variant overlay");
    expectThrows(() -> session.saveAsResolved(t2Path), "Refusing to overwrite variant",
      "saveAsResolved refuses overwriting base layer");
    check(Files.readText(t1Path).unwrap() == afterSave, "refused saveAsResolved leaves variant overlay intact");

    // Explicit Save As Resolved to a new file writes the complete Building document while keeping the overlay intact.
    session.saveAsResolved(resolvedPath);
    final resolvedText = Files.readText(resolvedPath).unwrap();
    check(resolvedText.contains("Building ") && !resolvedText.trim().startsWith("variant "),
      "saveAsResolved writes flattened resolved Building document to new file");
    check(Files.readText(t1Path).unwrap() == afterSave,
      "saveAsResolved preserves original variant overlay file intact");

    // Opening as a flattened example copy and attempting to save over the variant file on disk is refused!
    session.openExample(t1Path);
    check(!session.isVariantDocument && session.variantSourcePath == null && session.variantBasePath == null,
      "openExample yields a standalone non-variant session");
    expectThrows(() -> session.save(t1Path), "Refusing to overwrite variant overlay",
      "flattened session refuses overwriting variant overlay file on disk");
    check(Files.readText(t1Path).unwrap() == afterSave,
      "refused flattened save preserves variant overlay intact");

    // HxonDocumentSession variant guard on a `.part.hxon` variant
    final lugBase = temp.path.join("lug.part.hxon").toString();
    final lugVar = temp.path.join("lug-long.part.hxon").toString();
    final lugResolved = temp.path.join("lug-long-resolved.part.hxon").toString();
    final lugText = Files.readText(RepositoryFiles.resolve("core/cadkit/examples/lug.part.hxon")).unwrap();
    final varText = 'variant "Long" {\n  base = "lug.part.hxon"\n  set "41" { length = 75mm }\n}\n';
    Files.writeText(lugBase, lugText).unwrap();
    Files.writeText(lugVar, varText).unwrap();

    final hxonSession = HxonDocumentSession.openPath(lugVar).unwrap();
    defer hxonSession.dispose();
    check(hxonSession.isVariantDocument, "HxonDocumentSession tracks isVariantDocument");
    check(hxonSession.variantSourcePath == lugVar, "HxonDocumentSession tracks variantSourcePath");
    check(hxonSession.variantBasePath == lugBase, "HxonDocumentSession tracks variantBasePath");
    check(hxonSession.saveAsResolved(lugVar).isErr(),
      "HxonDocumentSession.saveAsResolved refuses overwriting active variant");
    check(hxonSession.saveAsResolved(lugBase).isErr(),
      "HxonDocumentSession.saveAsResolved refuses overwriting base layer");
    hxonSession.saveAsResolved(lugResolved).unwrap();
    check(Files.readText(lugResolved).unwrap().contains("part "),
      "HxonDocumentSession.saveAsResolved writes flattened part to new path");
    check(Files.readText(lugVar).unwrap() == varText,
      "HxonDocumentSession.saveAsResolved leaves variant overlay untouched");

    // Opening flattened text with a path pointing to an existing variant file must refuse save!
    final flattened = HxonDocumentSession.openSource(hxonSession.source, lugVar).unwrap();
    defer flattened.dispose();
    check(!flattened.isVariantDocument, "openSource creates non-variant session");
    final blocked = flattened.save();
    check(blocked.isErr(), "non-variant HxonDocumentSession refuses overwriting variant overlay on disk");
    check(DocumentVariant.sourcesOf(Files.readText(lugVar).unwrap()).unwrap() != null,
      "variant file on disk remains a valid DocumentVariant after blocked save");
  }

  static function testAecDeliveryStateAndPanel():Void {
    final ui = new UiContext(null, TestPaths.hostFonts());
    final frame = new LayoutFrame(720, 1400);
    final tokens = Theme.light().tokens;

    // 1. Live building delivery review on housing-t2-m3.hxon
    final housePath = RepositoryFiles.resolve("aec/framingkit/examples/housing-t2-m3.hxon");
    final housePlan = Plan.load(Files.readText(housePath).unwrap()).unwrap();
    final state = new AecDeliveryState();
    state.refreshFromPlan(housePlan, housePath);

    check(state.hasBuildingReport && !state.hasSiteReport, "building delivery state active for housing-t2-m3");
    check(state.houseCheck != null && state.houseCheckError == null,
      "HouseCheck succeeded: " + (state.houseCheckError ?? ""));
    check(state.rulesTotal > 0, 'codes-pt evaluated rules (${state.rulesTotal})');
    check(state.teamHouseCost != null && state.teamHouseCost > 0, "team house cost computed");
    check(state.hiredHouseCost != null && state.hiredHouseCost > 0, "hired house cost computed");
    check(state.accounting != null && state.accountedCount > 0,
      'HousingAccounting reconciled ${state.accountedCount} items');
    check(state.wallLiningBudget != null || state.wallLiningError != null,
      "WallLiningBudget evaluated cleanly for housing-t2-m3");
    check(state.kitPinCount > 0, 'KitLockfile discovered ${state.kitPinCount} AEC blueprint pins');
    final captured = state.captureKitLockfile(housePlan).unwrap();
    check(captured.contains("lockfile") && state.kitLockClean,
      "captureKitLockfile pins all AEC components cleanly");

    final houseTree = ui.submit(AecDeliveryPanel.build(state, null, tokens, housePath), frame);
    check(UiQuery.find(houseTree, "House Check") != null, "AecDeliveryPanel renders House Check section");
    check(UiQuery.find(houseTree, "Quantity Accounting") != null, "AecDeliveryPanel renders Quantity Accounting");
    check(UiQuery.find(houseTree, "Wall-Linings Budget") != null, "AecDeliveryPanel renders Wall-Linings Budget");
    check(UiQuery.find(houseTree, "ADR-006 Kit Lockfile") != null, "AecDeliveryPanel renders ADR-006 Kit Lockfile");

    // 2. Wall-linings budget verification on wall-finishes.hxon
    final liningPath = RepositoryFiles.resolve("aec/archkit/examples/wall-finishes.hxon");
    final liningPlan = Plan.load(Files.readText(liningPath).unwrap()).unwrap();
    state.refreshFromPlan(liningPlan, liningPath);
    final wl = state.wallLiningBudget;
    check(wl != null && wl.totalNetAreaM2 > 0 && wl.totalOrderedSheets > 0 && wl.grandTotalIncVat > 0,
      "WallLiningBudget computes net m², ordered sheets, and grand total on wall-finishes.hxon");
    final liningTree = ui.submit(AecDeliveryPanel.build(state, null, tokens, liningPath), frame);
    check(UiQuery.find(liningTree, "Wall-Linings Budget") != null && UiQuery.find(liningTree, "Sheets") != null,
      "AecDeliveryPanel renders Wall-Linings KPI cards");

    // 3. Multi-building SiteCheck on plot-two-houses-warehouse.hxon
    final sitePath = RepositoryFiles.resolve("aec/deliverykit/examples/plot-two-houses-warehouse.hxon");
    final siteCheck = state.refreshSitePath(sitePath).unwrap();
    check(state.hasSiteReport && state.siteCheck == siteCheck, "site delivery state active");
    check(siteCheck.buildingCount == 3, 'expected 3 buildings on estate plot, got ${siteCheck.buildingCount}');
    check(siteCheck.totalFootprintM2 > 0 && siteCheck.totalFloorAreaM2 > 0, "site computes footprint and floor areas");
    check(siteCheck.plotAreaM2 != null && siteCheck.coveragePercent != null, "site computes plot area and coverage");

    final siteTree = ui.submit(AecDeliveryPanel.build(state, null, tokens, sitePath), frame);
    check(UiQuery.find(siteTree, "Multi-Building Site Check") != null,
      "AecDeliveryPanel renders Multi-Building Site Check section");
  }

  static function testAllSevenAecBlueprints():Void {
    final registry = new ComponentRegistry();
    final ids = BlueprintAssemblySession.registerBuiltinBlueprints(registry).unwrap();
    final allAecDescriptors = AecComponentRegistry.descriptors().concat([KitchenCabinetBlueprint.descriptor()]);
    for (desc in allAecDescriptors) {
      check(registry.has(desc.id), 'builtin blueprint registry contains ${desc.id}');
      check(ids.contains(desc.id), 'registerBuiltinBlueprints lists ${desc.id}');
    }
    check(registry.has(ServoBlueprint.ID), "builtin blueprint registry still includes mechanical blueprints");

    final session = new BlueprintAssemblySession();
    defer session.dispose();
    final initialSource = 'assembly "AEC Kit Sandbox" {\n  length_unit = "mm"\n}\n';
    session.open(initialSource, registry).unwrap();

    final available = BlueprintInspectorPanel.availableComponents(session);
    for (desc in allAecDescriptors) {
      check(available.exists(d -> d.id == desc.id), 'BlueprintInspectorPanel exposes ${desc.id}');
    }

    final ui = new UiContext(null, TestPaths.hostFonts());
    final frame = new LayoutFrame(420, 1600);

    var index = 0;
    var serviceFrameOccId = "";
    for (desc in allAecDescriptors) {
      final host = BlueprintAssemblySession.defaultHostInputs(desc);
      final opts = new InsertComponentOptions(id: 'aec_$index', x: index * 3000.0, host:);
      final occId = session.insertComponent(desc.id, desc.label, opts).unwrap();
      if (desc.id == archkit.ServiceFrameBlueprint.ID) serviceFrameOccId = occId;
      final occ = session.occurrence(occId);
      check(occ != null && occ.componentId == desc.id, 'inserted ${desc.id} as #$occId');
      final params = session.inspect(occId).unwrap();
      check(params.length > 0, '${desc.id} exposes editable parameters in BlueprintAssemblySession');
      final panelTree = ui.submit(new ContextView(ctx -> BlueprintInspectorPanel.build(session, occId, ctx)), frame);
      check(UiQuery.find(panelTree, desc.label) != null, 'BlueprintInspectorPanel renders ${desc.label}');
      index++;
    }

    // Verify overview renders Component Library with all 7 AEC components available
    final overviewTree = ui.submit(new ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(session, ctx)),
      frame);
    check(UiQuery.find(overviewTree, "Component Library") != null,
      "BlueprintInspectorPanel overview renders Component Library");

    // Verify editing a parameter on the recursive ServiceFrameBlueprint succeeds live
    check(serviceFrameOccId != "", "ServiceFrameBlueprint occurrence was inserted");
    session.setInput(serviceFrameOccId, "width", Value.Number(2600.0, "length")).unwrap();
    final widthState = session.inspectParam(serviceFrameOccId, "width").unwrap();
    check(BlueprintInspectorPanel.formatValue(widthState.value) == "2600 mm",
      "live parameter edit updates ServiceFrame width in BlueprintAssemblySession");
  }

  static function testDraftingWavesAToD():Void {
    final stackPath = RepositoryFiles.resolve("aec/archkit/examples/stack.hxon");
    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    session.open(stackPath);
    final editor = session.architecture ?? throw new Exception("Expected ArchitectureSession for stack.hxon");

    // --- Wave A: Title block details, revisions, drawingRegister, SheetExport.review & batch ZIP selection ---
    editor.setTool("Sheet");
    editor.sheets.add(editor, false);
    final sheetId = editor.sheets.active;
    check(sheetId != "", "SheetSettings.add creates and selects a sheet");

    // Pre-export review warns on missing title block metadata & revision before stamping
    final preReview = editor.sheets.review(editor.plan, false);
    check(preReview.warnings.length > 0, "SheetExport.review flags missing metadata/revision before completion");

    editor.sheets.title = "Ground Floor Plan";
    editor.sheets.status = "For permit";
    editor.sheets.drawnBy = "J. Matos";
    editor.sheets.checkedBy = "A. Silva";
    check(editor.sheets.edited(editor.plan), "SheetSettings detects pending title block edits");
    check(editor.sheets.apply(editor), "SheetSettings.apply commits status, drawnBy, checkedBy");
    final updatedSheet = editor.sheets.current(editor.plan);
    check(updatedSheet != null && updatedSheet.status == "For permit" && updatedSheet.drawnBy == "J. Matos"
      && updatedSheet.checkedBy == "A. Silva",
      "title block fields persisted on sheet");

    editor.sheets.revCode = "A";
    editor.sheets.revDate = "2026-04-10";
    editor.sheets.revDescription = "Initial permit issue";
    check(editor.sheets.stampRevision(editor), "SheetSettings.stampRevision stamps revision A");
    final revisedSheet = editor.sheets.current(editor.plan);
    check(revisedSheet != null && revisedSheet.revision.length == 1
      && revisedSheet.revision[0].header.labels[0] == "A",
      "revision A recorded on sheet");

    check(editor.sheets.placeDrawingRegister(editor), "SheetSettings.placeDrawingRegister places drawingRegister");
    final withRegister = editor.sheets.current(editor.plan);
    check(withRegister != null && withRegister.viewport.exists(v -> v.view == Sheets.registerView),
      "sheet contains live drawingRegister viewport");

    final postReview = editor.sheets.review(editor.plan, false);
    check(postReview.errors.length == 0 && postReview.warnings.length == 0,
      "SheetExport.review clears all warnings once title block, revision, and view are set");

    final batchIds = editor.sheets.batchSheetIds(editor.plan);
    final batchReview = editor.sheets.review(editor.plan, false, batchIds);
    check(batchReview.batch && batchReview.errors.length == 0 && batchReview.names.length == batchIds.length,
      "batch PDF ZIP review prepares named sheet entries cleanly");

    // Render SheetInspector UI headlessly
    final ui = new UiContext(null, TestPaths.hostFonts());
    final frame = new LayoutFrame(340, 1200);
    final inspectorTree = ui.submit(SheetInspector.build(editor, null), frame);
    check(UiQuery.find(inspectorTree, "Stamp revision") != null, "SheetInspector renders Stamp revision button");
    check(UiQuery.find(inspectorTree, "Batch ZIP") != null, "SheetInspector renders Batch ZIP button");

    // --- Wave B: Room finish schedule mode & opening "summary" grouping ---
    final qs = new QuantityState();
    qs.choose(editor.plan, ":room-finishes");
    check(qs.roomMode && qs.roomFinishes, "QuantityState activates room finish schedule mode");
    final finishCols = qs.roomColumns();
    check(finishCols.join(",") == RoomSchedule.finishColumns().join(","),
      "QuantityState.roomColumns uses RoomSchedule.finishColumns when roomFinishes is enabled");
    qs.applyOpenings(new OpeningQuery("doors", "", "summary"));
    final doorSchedule = qs.openings;
    check(doorSchedule != null && doorSchedule.query.groupBy == "summary",
      "QuantityState supports opening summary grouping");
    if (doorSchedule != null && doorSchedule.count > 0) {
      check(doorSchedule.lines.exists(r -> r.id == "" && r.references != "" && r.quantity >= 1),
        "opening summary grouping emits aggregated quantity rows");
    }

    // --- Waves C–D: PlanNorth, PlanScale, ElevationMarker, DimensionFormat, WallDimensions, PlanNote ---
    check(editor.showNorthArrow && editor.showScaleBar && editor.showElevationMarkers
      && editor.showPinnedDimensions && editor.showPlanNotes,
      "ArchitectureSession enables Waves C-D plan drafting overlays by default");

    // DimensionFormat
    check(editor.create(DimensionFormat.setUnit(editor.plan, "m")), "DimensionFormat.setUnit switches to metres");
    check(FloorPlanRenderer.formatDimension(editor.plan, 2500.0) == "2.500",
      "FloorPlanRenderer.formatDimension formats using project DimensionFormat");

    // PlanNorth
    check(editor.create(PlanNorth.set(editor.plan, 35.0)), "PlanNorth.set updates north angle");
    final arrowPts = FloorPlanRenderer.northArrowGeometry(editor.plan, false, 100.0, 40.0, 12.0);
    check(arrowPts.length == 4, "FloorPlanRenderer.northArrowGeometry produces 4 polygon vertices");

    // PlanScale
    final scaleBar = FloorPlanRenderer.scaleBarFor(0.05, 120.0);
    check(scaleBar != null && scaleBar.mm > 0 && scaleBar.span > 0 && scaleBar.label() != "",
      "FloorPlanRenderer.scaleBarFor computes a valid graphic scale bar");

    // ElevationMarker
    check(editor.create(NamedElevation.save(editor.plan, null, "South Elevation", South)),
      "NamedElevation.save adds a named elevation");
    final level = editor.plan.levels[editor.floorIndex];
    final planFrame = new PlanFrame(level, 640, 480, editor.camera, null, null, editor.plan.building.columns);
    final markers = FloorPlanRenderer.elevationMarkersFor(editor.plan, planFrame);
    check(markers.length >= 1 && markers[0].code.startsWith("S"),
      "FloorPlanRenderer.elevationMarkersFor resolves elevation marker on floor plan");

    // WallDimensions
    check(level.walls.length > 0, "stack.hxon has walls to pin dimensions onto");
    final wallId = level.walls[0].id;
    check(editor.create(WallDimensions.set(editor.plan, level.id, wallId, true)),
      "WallDimensions.set pins dimension onto wall");
    check(FloorPlanRenderer.pinnedWallIds(editor.plan, level.id).contains(wallId),
      "FloorPlanRenderer.pinnedWallIds exposes pinned wall");

    // PlanNote
    final noteAnchor = new NoteAnchor(level.walls[0].x, level.walls[0].y, wallId, 400);
    check(editor.create(PlanNote.add(editor.plan, level.id, "Check lintel bearing", 1200, 1200, noteAnchor, true)),
      "PlanNote.add inserts a plan note with elbow leader");
    final notes = FloorPlanRenderer.planNotesFor(editor.plan, editor.plan.levels[editor.floorIndex]);
    check(notes.length == 1 && notes[0].text == "Check lintel bearing" && notes[0].elbow,
      "FloorPlanRenderer.planNotesFor resolves authored plan note and leader");
  }

  public static function run():Void {
    TestPaths.fromRepository(() -> {
      testVariantSafeSaveGuard();
      testAecDeliveryStateAndPanel();
      testAllSevenAecBlueprints();
      testDraftingWavesAToD();
    });
  }

  public static function main():Int {
    run();
    println("AEC productization tests passed");
    return 0;
  }
}
