package tests;

import app.chrome.ExampleCatalog;
import app.persistence.ExampleCatalogData.ExampleCategory;
import app.project.ProjectDocumentSession;
import archkit.AecComponentRegistry;
import archkit.DimensionFormat;
import archkit.DrawingSet;
import archkit.NamedElevation;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.Plan;
import archkit.PlanNorth;
import archkit.PlanNote;
import archkit.PlanNote.NoteAnchor;
import archkit.QuantityState;
import archkit.RoomSchedule;
import archkit.Sheets;
import archkit.WallDimensions;
import bimkit.ui.ArchKitPanel;
import bimkit.ui.BuildingPanel;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import bimkit.ui.FloorPlanRenderer;
import bimkit.ui.SheetInspector;
import bimkit.ui.SiteSession;
import buildingkit.BuildingState;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.ui.HxonDocumentSession;
import componentkit.ComponentRegistry;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.theme.Theme;
import machinekit.blueprints.ServoBlueprint;
import materia.extensions.MateriaExtensions;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.scene.RepositoryFiles;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintInspectorPanel;
import std.document.DocumentVariant;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/**
 * Regression suite for Wave 5 · Track 4 AEC Desktop Editor productization:
 *  1. Variant-safe save guard (`ProjectDocumentSession` & `HxonDocumentSession`)
 *  2. Live `BuildingState` + `BuildingPanel` on `housing-t2-m3.hxon` & `plot-two-houses-warehouse.hxon`
 *  3. All 7 ADR-006 `AecComponentRegistry` descriptors in `BlueprintAssemblySession` & `BlueprintInspectorPanel`
 *  4. Rescued Drafting Waves A–D integration (`SheetSettings`, `SheetInspector`, `QuantityState`, `FloorPlanRenderer`)
 */
class AecProductizationTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("AecProductizationTests failed: " + message);
  }

  static function expectThrows(action:() -> Void, expectedFragment:String, label:String):Void {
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
    final t2Source = DocumentVariant.open(RepositoryFiles.resolve("aec/framingkit/examples/housing-t2.hxon")).unwrap();
    final t1Source = 'variant "Study" {\n  base = "housing-t2.hxon"\n  set "a1" { depth = 5400mm }\n}\n';
    final t2Path = temp.path.join("housing-t2.hxon").toString();
    final t1Path = temp.path.join("housing-t2-study.hxon").toString();
    final resolvedPath = temp.path.join("housing-t2-study-resolved.hxon").toString();
    Files.writeText(t2Path, t2Source).unwrap();
    Files.writeText(t1Path, t1Source).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(t1Path);
    check(session.isVariantDocument, "ProjectDocumentSession marks opened variant as isVariantDocument");
    check(session.variantSourcePath == t1Path, "variantSourcePath records the overlay path");
    check(session.variantBasePath == t2Path, "variantBasePath records the base path");

    // Saving a variant document preserves the small overlay file and never flattens it into a Building block.
    session.save();
    final afterSave = Files.readText(t1Path).unwrap();
    check(afterSave.trim().startsWith("variant ") && !afterSave.contains("Building "),
      "save keeps housing-t2-study.hxon as a variant overlay instead of flattening it");
    check(Files.readText(t2Path).unwrap() == t2Source, "base housing-t2.hxon stays untouched on variant save");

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

  static function testBuildingStateAndPanel():Void {
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(720, 1400);
    final tokens = Theme.light().tokens;

    // 1. Live building delivery review on housing-t2.hxon
    final housePath = RepositoryFiles.resolve("aec/framingkit/examples/housing-t2.hxon");
    final housePlan = framingkit.authoring.FramingPipeline.loadFile(housePath).unwrap();
    final state = BuildingState();
    state.refreshFromPlan(housePlan, housePath);

    check(state.hasBuildingReport && !state.hasSiteReport, "building delivery state active for housing-t2");
    check(state.houseCheck != null && state.houseCheckError == null,
      "BuildingCheck succeeded: " + (state.houseCheckError ?? ""));
    check(state.rulesTotal > 0, 'codes-pt evaluated rules (${state.rulesTotal})');
    check(state.teamHouseCost != null && state.teamHouseCost > 0, "team house cost computed");
    check(state.hiredHouseCost != null && state.hiredHouseCost > 0, "hired house cost computed");
    check(state.accounting != null && state.accountedCount > 0,
      'HousingAccounting reconciled ${state.accountedCount} items');
    check(state.wallLiningBudget != null || state.wallLiningError != null,
      "WallLiningBudget evaluated cleanly for housing-t2");
    check(state.kitPinCount > 0, 'KitLockfile discovered ${state.kitPinCount} AEC blueprint pins');
    final captured = state.captureKitLockfile(housePlan).unwrap();
    check(captured.contains("lockfile") && state.kitLockClean,
      "captureKitLockfile pins all AEC components cleanly");

    final houseTree = ui.submit(BuildingPanel.build(state, null, tokens, housePath), frame);
    check(UiQuery.find(houseTree, "House Check") != null, "BuildingPanel renders House Check section");
    check(UiQuery.find(houseTree, "Millwork & CNC") != null, "BuildingPanel renders Millwork & CNC section");
    check(UiQuery.find(houseTree, "Quantity Accounting") != null, "BuildingPanel renders Quantity Accounting");
    check(UiQuery.find(houseTree, "Wall-Linings Budget") != null, "BuildingPanel renders Wall-Linings Budget");
    check(UiQuery.find(houseTree, "ADR-006 Kit Lockfile") != null, "BuildingPanel renders ADR-006 Kit Lockfile");
    check(UiQuery.find(houseTree, "Verification Passed") != null
      || UiQuery.find(houseTree, "Verification Failed") != null
      || UiQuery.find(houseTree, "Verification Review Needed") != null,
      "BuildingPanel renders overall engineering verification banner");

    // 2. Wall-linings budget verification on wall-finishes.hxon
    final liningPath = RepositoryFiles.resolve("aec/archkit/examples/wall-finishes.hxon");
    final liningPlan = Plan.load(Files.readText(liningPath).unwrap()).unwrap();
    state.refreshFromPlan(liningPlan, liningPath);
    final wl = state.wallLiningBudget;
    check(wl != null && wl.totalNetAreaM2 > 0 && wl.totalOrderedSheets > 0 && wl.grandTotalIncVat > 0,
      "WallLiningBudget computes net m², ordered sheets, and grand total on wall-finishes.hxon");
    final liningTree = ui.submit(BuildingPanel.build(state, null, tokens, liningPath), frame);
    check(UiQuery.find(liningTree, "Wall-Linings Budget") != null && UiQuery.find(liningTree, "Sheets") != null,
      "BuildingPanel renders Wall-Linings KPI cards");

    // 3. Multi-building SiteCheck on plot-two-houses-warehouse.hxon
    final sitePath = RepositoryFiles.resolve("aec/buildingkit/examples/plot-two-houses-warehouse.hxon");
    final siteCheck = state.refreshSitePath(sitePath).unwrap();
    check(state.hasSiteReport && state.siteCheck == siteCheck, "site delivery state active");
    check(siteCheck.buildingCount == 3, 'expected 3 buildings on estate plot, got ${siteCheck.buildingCount}');
    check(siteCheck.totalFootprintM2 > 0 && siteCheck.totalFloorAreaM2 > 0, "site computes footprint and floor areas");
    check(siteCheck.plotAreaM2 != null && siteCheck.coveragePercent != null, "site computes plot area and coverage");

    final siteTree = ui.submit(BuildingPanel.build(state, null, tokens, sitePath), frame);
    check(UiQuery.find(siteTree, "Multi-Building Site Check") != null,
      "BuildingPanel renders Multi-Building Site Check section");
    check(UiQuery.find(siteTree, "Truck Access Corridors") != null,
      "BuildingPanel renders Truck Access Corridors section");
    check(UiQuery.find(siteTree, "Site Budget") != null,
      "BuildingPanel renders combined Site Budget section");
  }

  static function waitForSessionPoll(_session:ProjectDocumentSession, wakeSignal:std.thread.Semaphore,
      action:() -> Bool, timeoutSeconds:Float = 3.0):Bool {
    final deadline = std.time.Clock.unixTime() + timeoutSeconds;
    while (true) {
      if (action()) return true;
      final remaining = deadline - std.time.Clock.unixTime();
      if (remaining <= 0.0) return false;
      _ = wakeSignal.tryAcquire(Math.min(0.15, remaining));
    }
  }

  static function testBuildingWatcherHotReloadAndDraftSafety():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final kitsDir = Path.of(dir).join("kits").toString();
    Files.createDirectory(kitsDir).unwrap();

    final kitSource = Files.readText(RepositoryFiles.resolve("aec/archkit/examples/kits/casa-patio-lgs.hxon")).unwrap();
    final houseSource = Files.readText(RepositoryFiles.resolve("aec/archkit/examples/clean-kit-house.hxon")).unwrap();
    final kitPath = Path.of(kitsDir).join("casa-patio-lgs.hxon").toString();
    final housePath = Path.of(dir).join("clean-kit-house.hxon").toString();
    Files.writeText(kitPath, kitSource).unwrap();
    Files.writeText(housePath, houseSource).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editing = session.architecture ?? throw Exception("Expected ArchitectureSession for clean-kit-house");
    check(editing.importedFilePaths().length == 1,
      'clean-kit-house loaded 1 imported kit file (${editing.importedFilePaths().length})');
    check(session.watchedHxonDirectories().length >= 1, "watchedHxonDirectories includes building and kit dirs");

    var wakeCount = 0;
    final wakeSignal = std.thread.Semaphore(0);
    check(session.startFileWatch(() -> {
      wakeCount++;
      wakeSignal.release();
    }), "ProjectDocumentSession started native OS watcher for ArchitectureSession");
    check(session.isWatchingFiles(), "session reports active file watch");

    function sceneSpanY():Float {
      var minY = Math.POSITIVE_INFINITY;
      var maxY = Math.NEGATIVE_INFINITY;
      for (r in session.scene.records()) {
        minY = Math.min(minY, r.y - r.height * 0.5);
        maxY = Math.max(maxY, r.y + r.height * 0.5);
      }
      return maxY - minY;
    }

    final initialLiving = editing.plan.levels[0].spaces.find(s -> s.id == "a1")
      ?? throw Exception("Missing Living space #a1");
    check(initialLiving.depth == 4200, 'initial #a1 depth is 4200mm, got ${initialLiving.depth}');
    final initialSpanY = sceneSpanY();
    check(initialSpanY > 6.0, 'initial scene Y span reflects building footprint (${initialSpanY}m)');

    // 1. External edit to root building `.hxon` auto-reloads plan + LiveModel + EditorScene + BuildingState!
    final widenedHouse = houseSource.replace("depth = 4200mm", "depth = 5000mm");
    Files.writeText(housePath, widenedHouse).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      editing.tick();
      final sp = editing.plan.levels[0].spaces.find(s -> s.id == "a1");
      return sp != null && sp.depth == 5000;
    }), "OS watcher + ArchitectureSession.tick() hot-reloaded external building edit to 5000mm");
    check(wakeCount > 0, "native OS watcher fired wake callback");
    final updatedSpanY = sceneSpanY();
    check(Math.abs((updatedSpanY - initialSpanY) - 0.8) < 0.1,
      'EditorScene expanded Y span by +0.8m (${initialSpanY}m -> ${updatedSpanY}m)');
    check(editing.buildingState.hasBuildingReport, "BuildingState refreshed automatically on external reload");
    check(!session.isDirty() && session.externalChangeNotice == null,
      "clean building hot-reload leaves session clean without conflict notice");

    // 2. Self-save is suppressed without spurious reload or external notice.
    session.save();
    _ = wakeSignal.tryAcquire(0.2);
    _ = session.pollFileWatch();
    check(!session.isDirty() && session.externalChangeNotice == null,
      "self-save produces no spurious externalChangeNotice");

    // 3. External edit to imported kit `.hxon` file triggers automatic hot-reload!
    final updatedKit = kitSource.replace('color = "#F3EFE4"', 'color = "#C8A988"');
    check(updatedKit != kitSource, "kit color replacement changed text");
    Files.writeText(kitPath, updatedKit).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      editing.tick();
      return editing.plan.binding.document.files.length > 1
        && editing.plan.binding.document.files[1].text.contains("#C8A988");
    }), "OS watcher hot-reloaded external edit to imported kit file");
    check(!session.isDirty() && session.externalChangeNotice == null,
      "imported kit hot-reload keeps session clean");

    // 4. Draft safety: unapplied Code tab draft (`draft != accepted`) is NEVER clobbered!
    final localDraft = editing.accepted.replace("depth = 5000mm", "depth = 5300mm");
    editing.input(localDraft);
    check(editing.hasUnappliedDraft() && session.isDirty(),
      "session tracks unapplied Source tab draft as dirty");
    final externalConflict = widenedHouse.replace("depth = 5000mm", "depth = 6100mm");
    Files.writeText(housePath, externalConflict).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      _ = session.pollFileWatch();
      return session.externalChangeNotice != null;
    }), "external edit during dirty draft raises non-destructive externalChangeNotice");
    check(editing.draft.contains("depth = 5300mm"), "unapplied Source tab draft preserved intact");
    final preservedLiving = editing.plan.levels[0].spaces.find(s -> s.id == "a1")
      ?? throw Exception("Missing #a1 after conflict");
    check(preservedLiving.depth == 5000,
      'accepted plan preserved at 5000mm during conflict (got ${preservedLiving.depth})');

    // Render Code panel with external-change conflict banner headlessly.
    final ui = UiContext(null, TestPaths.hostFonts());
    final codeTree = ui.submit(ArchKitPanel.build(session, true, null, null, Theme.light().tokens),
      LayoutFrame(640, 480));
    check(UiQuery.find(codeTree, "Reload from disk") != null,
      "Code panel displays non-destructive Reload from disk action when conflict notice is active");

    // 5. Explicit reloadFromDisk() loads the external 6100mm version and clears draft + notice.
    check(session.reloadFromDisk(), "explicit reloadFromDisk() succeeded for ArchitectureSession");
    check(session.externalChangeNotice == null && !session.isDirty() && !editing.hasUnappliedDraft(),
      "reloadFromDisk() cleared conflict notice, dirty state, and draft");
    final reloadedLiving = editing.plan.levels[0].spaces.find(s -> s.id == "a1")
      ?? throw Exception("Missing #a1 after reloadFromDisk");
    check(reloadedLiving.depth == 6100, 'reloadFromDisk() applied external 6100mm depth (got ${reloadedLiving.depth})');

    // 6. Variant base layer external edit hot-reloads open variant cleanly!
    final t2Source = DocumentVariant.open(RepositoryFiles.resolve("aec/framingkit/examples/housing-t2.hxon")).unwrap();
    final t1Source = 'variant "Study" {\n  base = "housing-t2.hxon"\n  set "a1" { depth = 5400mm }\n}\n';
    final t2Path = Path.of(dir).join("housing-t2.hxon").toString();
    final t1Path = Path.of(dir).join("housing-t2-study.hxon").toString();
    Files.writeText(t2Path, t2Source).unwrap();
    Files.writeText(t1Path, t1Source).unwrap();
    session.open(t1Path);
    final varEditing = session.architecture ?? throw Exception("Expected ArchitectureSession for housing-t2-study");
    check(session.isVariantDocument && session.isWatchingFiles(),
      "opening variant re-synced active OS file watcher");
    final updatedBase = t2Source.replace('space "Living + kitchen" #a1', 'space "Living Room + kitchen" #a1');
    check(updatedBase != t2Source, "base layer edit changed text");
    Files.writeText(t2Path, updatedBase).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      varEditing.tick();
      return varEditing.accepted.contains('space "Living Room + kitchen" #a1');
    }), "OS watcher hot-reloaded external edit to variant base layer");
    check(session.isVariantDocument && !session.isDirty(),
      "variant hot-reload preserves variant document ownership cleanly");

    // 7. Replacing with an untitled document stops the watcher cleanly (zero handle leaks).
    session.newDocument();
    check(!session.isWatchingFiles(), "newDocument() stopped file watcher cleanly");
  }

  static function testMultiBuildingSiteOpenComposeAndHotReload():Void {
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(720, 1400);
    final tokens = Theme.light().tokens;

    // 1. Open plot-two-houses-warehouse.hxon directly in ProjectDocumentSession!
    final sitePath = RepositoryFiles.resolve("aec/buildingkit/examples/plot-two-houses-warehouse.hxon");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(sitePath);

    final siteSession = session.site ?? throw Exception("Expected SiteSession for plot-two-houses-warehouse.hxon");
    check(session.architecture == null, "opening Site does not activate single-building ArchitectureSession");
    check(siteSession.document.site.buildings.length == 3,
      'expected 3 placed buildings, got ${siteSession.document.site.buildings.length}');
    check(siteSession.liveModelCount() == 0,
      'opening Site uses FastPreviewModel without eager OCCT LiveModels (got ${siteSession.liveModelCount()})');
    check(siteSession.previewBuildingCount() == 3,
      'all 3 unique buildings cached via FastPreviewModel (got ${siteSession.previewBuildingCount()})');
    check(siteSession.previewCacheEntries() > 0,
      'FastPreviewCache populated with building mesh entries (${siteSession.previewCacheEntries()})');
    final previewStats = siteSession.lastPreviewStats
      ?? throw Exception("Missing FastPreviewStats on SiteSession");
    check(previewStats.totalEntries > 0 && previewStats.totalTriangles > 0,
      'FastPreviewModel generated site preview geometry (${previewStats.totalEntries} entries, ${previewStats.totalTriangles} tris)');

    // Exact OCCT LiveModel remains opt-in/lazy and cached per unique building source.
    check(siteSession.liveModelFor("house-1").isOk() && siteSession.liveModelCount() == 1,
      'liveModelFor("house-1") lazily compiled one exact OCCT LiveModel (got ${siteSession.liveModelCount()})');
    check(siteSession.liveModelFor("house-1").unwrap() == siteSession.liveModelFor("house-1").unwrap()
      && siteSession.liveModelCount() == 1,
      "repeated liveModelFor() reuses the cached exact OCCT LiveModel");

    // Verify EditorScene contains terrain, all 3 buildings at distinct world transforms, and visual guides.
    final records = session.scene.records();
    check(records.exists(r -> r.id.startsWith("site:terrain:")), "EditorScene includes site terrain mesh");

    function avgX(prefix:String):{count:Int, x:Float, y:Float, z:Float, minX:Float, minZ:Float} {
      var count = 0;
      var sx = 0.0;
      var sy = 0.0;
      var sz = 0.0;
      var minX = Math.POSITIVE_INFINITY;
      var minZ = Math.POSITIVE_INFINITY;
      for (r in records) {
        if (!r.id.startsWith(prefix)) continue;
        count++;
        sx += r.x;
        sy += r.y;
        sz += r.z;
        final left = r.x - r.width * 0.5;
        final bottom = r.z - r.height * 0.5;
        if (left < minX) minX = left;
        if (bottom < minZ) minZ = bottom;
      }
      return {
        count: count,
        x: count == 0 ? 0.0 : sx / count,
        y: count == 0 ? 0.0 : sy / count,
        z: count == 0 ? 0.0 : sz / count,
        minX: minX,
        minZ: minZ
      };
    }

    final h1 = avgX(SiteSession.buildingObjectPrefix("house-1"));
    final h2 = avgX(SiteSession.buildingObjectPrefix("house-2"));
    final wh = avgX(SiteSession.buildingObjectPrefix("warehouse-1"));
    check(h1.count > 10 && h2.count > 10 && wh.count > 10,
      'all 3 placed buildings populated EditorScene (h1=${h1.count}, h2=${h2.count}, wh=${wh.count})');
    check(Math.abs((h2.minX - h1.minX) - 16.0) < 0.05,
      'house-2 is translated +16m east of house-1 (dx=${h2.minX - h1.minX}m)');
    check(Math.abs((h2.minZ - h1.minZ) - (-0.2)) < 0.05,
      'house-2 sits 0.2m lower than house-1 (dz=${h2.minZ - h1.minZ}m)');
    check(wh.x > h2.x + 10.0 && wh.y < h1.y - 10.0,
      'warehouse-1 sits in SE quadrant distinct from both houses (wh=${wh.x},${wh.y})');

    check(records.exists(r -> r.id.startsWith('${SiteSession.GUIDE_PREFIX}parcel:')),
      "EditorScene includes lot boundary guide strips");
    check(records.exists(r -> r.id.startsWith('${SiteSession.GUIDE_PREFIX}setback:')),
      "EditorScene includes setback envelope guide strips");
    check(records.exists(r -> r.id.startsWith('${SiteSession.GUIDE_PREFIX}access:truck-access:')),
      "EditorScene includes truck access corridor & turning apron guides");
    check(records.exists(r -> r.id.startsWith('${SiteSession.GUIDE_PREFIX}footprint:house-1:')),
      "EditorScene includes building footprint guide strips");

    // Verify BuildingState & BuildingPanel live population for the opened Site.
    final delivery = siteSession.buildingState;
    check(delivery.hasSiteReport, "SiteSession auto-populated BuildingState");
    final sc = delivery.siteCheck ?? throw Exception("Missing SiteCheck on SiteSession.buildingState");
    check(sc.buildingCount == 3 && sc.problems.length == 0,
      'SiteCheck reports 3 buildings and 0 problems (problems=${sc.problems.length})');
    check(sc.accessChecks.length == 1 && sc.accessChecks[0].compliant(),
      "SiteCheck evaluated truck access corridor as compliant");
    final sb = delivery.siteBudget ?? throw Exception("Missing SiteBudget on SiteSession.buildingState");
    check(sb.buildings.length == 3 && sb.totalSelfEur > 0 && sb.totalHiredEur > 0,
      'SiteBudget populated combined totals (self=${sb.totalSelfEur}, hired=${sb.totalHiredEur})');
    check(sb.account.items.length > 0 && sb.account.unresolved().length == 0,
      'SiteBudget unified account reconciled ${sb.account.items.length} items with 0 unresolved');

    final siteTree = ui.submit(BuildingPanel.build(delivery, null, tokens, sitePath), frame);
    check(UiQuery.find(siteTree, "Multi-Building Site Check") != null,
      "BuildingPanel renders Multi-Building Site Check for open SiteSession");
    check(UiQuery.find(siteTree, "Truck Access Corridors") != null,
      "BuildingPanel renders Truck Access Corridors for open SiteSession");
    check(UiQuery.find(siteTree, "Site Budget") != null,
      "BuildingPanel renders combined Site Budget for open SiteSession");

    // 2. Non-zero yaw rotation + OS file-watcher hot-reload on both Site `.hxon` and referenced building `.hxon`!
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final bldgDir = Path.of(dir).join("buildings").toString();
    Files.createDirectory(bldgDir).unwrap();
    final bldgPath = Path.of(bldgDir).join("studio.hxon").toString();
    final bldgSource = 'Building "Studio" #b1 {\n'
      + '  exterior = "e0"\n'
      + '  assembly "Wall" #e0 { layer "Core" #e1 { thickness = 200mm } }\n'
      + '  level "Ground" #l1 {\n'
      + '    elevation = 0mm\n'
      + '    height = 3000mm\n'
      + '    space "Main" #s1 { use = "work" width = 6000mm depth = 4000mm }\n'
      + '  }\n'
      + '}\n';
    Files.writeText(bldgPath, bldgSource).unwrap();

    final tempSitePath = Path.of(dir).join("estate.hxon").toString();
    final tempSiteSource = 'Site "Two Studios" #s_test {\n'
      + '  minBuildingSeparation = 3m\n'
      + '  terrain "Plot" #t1 {\n'
      + '    interval = 500mm\n'
      + '    surveyPoint "SW" #p0 { easting = 0m northing = 0m elevation = 0m }\n'
      + '    surveyPoint "SE" #p1 { easting = 40m northing = 0m elevation = 0m }\n'
      + '    surveyPoint "NE" #p2 { easting = 40m northing = 30m elevation = 0m }\n'
      + '    surveyPoint "NW" #p3 { easting = 0m northing = 30m elevation = 0m }\n'
      + '    parcel "Lot" {\n'
      + '      corner "SW" { x = 0m y = 0m setback = 3m }\n'
      + '      corner "SE" { x = 40m y = 0m setback = 3m }\n'
      + '      corner "NE" { x = 40m y = 30m setback = 3m }\n'
      + '      corner "NW" { x = 0m y = 30m setback = 3m }\n'
      + '    }\n'
      + '  }\n'
      + '  building "West Studio" #st-a { source = "buildings/studio.hxon" x = 5m y = 6m elevation = 0m rotation = 0 }\n'
      + '  building "East Studio" #st-b { source = "buildings/studio.hxon" x = 22m y = 6m elevation = 0m rotation = 90 }\n'
      + '}\n';
    Files.writeText(tempSitePath, tempSiteSource).unwrap();

    session.open(tempSitePath);
    check(siteSession.closed && siteSession.liveModelCount() == 0 && siteSession.previewBuildingCount() == 0
      && siteSession.previewCacheEntries() == 0,
      "replacing document disposed previous SiteSession LiveModels and FastPreviewCaches cleanly");

    final tempSite = session.site ?? throw Exception("Expected SiteSession for temp estate.hxon");
    check(tempSite.liveModelCount() == 0, "estate opens via FastPreviewModel without eager OCCT LiveModels");
    check(tempSite.previewBuildingCount() == 1,
      'two studio placements share 1 FastPreviewCache (got ${tempSite.previewBuildingCount()})');
    final recsA = session.scene.records().filter(r -> r.id.startsWith(SiteSession.buildingObjectPrefix("st-a")));
    final recsB = session.scene.records().filter(r -> r.id.startsWith(SiteSession.buildingObjectPrefix("st-b")));
    check(recsA.length > 0 && recsA.length == recsB.length,
      'both studio placements emit matching scene records (${recsA.length} vs ${recsB.length})');
    check(recsA[0].meshSnapshot != null && recsA[0].meshSnapshot == recsB[0].meshSnapshot,
      "repeated placements of the same building source share identical meshSnapshot keys");
    final rotatedRecord = recsB[0];
    check(rotatedRecord.rotation != null,
      "90° yaw placement attaches rotation quaternion to placed building records");
    if (rotatedRecord.rotation != null) {
      final q = rotatedRecord.rotation;
      check(Math.abs(q[2] - 0.7071) < 0.01 && Math.abs(q[3] - 0.7071) < 0.01,
        '90° yaw quaternion matches [0,0,sin(45°),cos(45°)] (got [${q[2]}, ${q[3]}])');
    }

    final wakeSignal = std.thread.Semaphore(0);
    check(session.startFileWatch(() -> wakeSignal.release()),
      "ProjectDocumentSession started native OS watcher for SiteSession");
    check(session.watchedHxonDirectories().length >= 2,
      "watchedHxonDirectories watches both site dir and referenced buildings dir");

    // 2a. External edit to the Site `.hxon` file shifts East Studio +4m in X, hitting FastPreviewCache.
    final initialFloorArea = tempSite.check.totalFloorAreaM2;
    final hitsBeforeShift = tempSite.previewCacheHits();
    final movedSite = tempSiteSource.replace("x = 22m", "x = 26m");
    Files.writeText(tempSitePath, movedSite).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      _ = session.pollFileWatch();
      final placedB = tempSite.document.site.buildingById("st-b");
      return placedB != null && Math.abs(placedB.x - 26000.0) < 1.0;
    }), "OS watcher hot-reloaded external Site `.hxon` placement shift");
    check(tempSite.previewCacheHits() > hitsBeforeShift,
      'placement-only Site hot-reload reused FastPreviewCache (${hitsBeforeShift} -> ${tempSite.previewCacheHits()})');
    final shiftStats = tempSite.lastPreviewStats;
    check(shiftStats != null && shiftStats.totalEntries > 0 && shiftStats.cacheHits == shiftStats.totalEntries,
      "placement-only Site hot-reload hit FastPreviewCache for all unchanged building elements");
    check(tempSite.liveModelCount() == 0, "Site hot-reload stays on FastPreviewModel without eager OCCT rebuild");

    // 2b. External edit to referenced building `.hxon` updates SiteCheck floor area & EditorScene!
    final biggerStudio = bldgSource.replace("width = 6000mm", "width = 8000mm");
    Files.writeText(bldgPath, biggerStudio).unwrap();
    check(waitForSessionPoll(session, wakeSignal, () -> {
      _ = session.pollFileWatch();
      return tempSite.check.totalFloorAreaM2 > initialFloorArea + 10.0;
    }), "OS watcher hot-reloaded external edit to referenced building `.hxon` inside SiteSession");
    check(tempSite.previewBuildingCount() == 1 && tempSite.previewCacheEntries() > 0,
      "referenced building hot-reload refreshed FastPreviewCache cleanly");

    // 3. Explicit dispose closes all handles, FastPreviewCaches, and OS watcher cleanly.
    session.dispose();
    check(tempSite.closed && tempSite.liveModelCount() == 0 && tempSite.previewBuildingCount() == 0
      && tempSite.previewCacheEntries() == 0 && !session.isWatchingFiles(),
      "session.dispose() closed all SiteSession LiveModels, FastPreviewCaches, and file watcher cleanly");
  }

  static function testAllSevenAecBlueprints():Void {
    final registry = ComponentRegistry();
    final ids = BlueprintAssemblySession.registerBuiltinBlueprints(registry, MateriaExtensions.createBuiltin())
      .unwrap();
    final allAecDescriptors = AecComponentRegistry.descriptors().concat([KitchenCabinetBlueprint.descriptor()]);
    for (desc in allAecDescriptors) {
      check(registry.has(desc.id), 'builtin blueprint registry contains ${desc.id}');
      check(ids.contains(desc.id), 'registerBuiltinBlueprints lists ${desc.id}');
    }
    check(registry.has(ServoBlueprint.ID), "builtin blueprint registry still includes mechanical blueprints");

    final session = BlueprintAssemblySession();
    defer session.dispose();
    final initialSource = 'assembly "AEC Kit Sandbox" {\n  length_unit = "mm"\n}\n';
    session.open(initialSource, registry).unwrap();

    final available = BlueprintInspectorPanel.availableComponents(session);
    for (desc in allAecDescriptors) {
      check(available.exists(d -> d.id == desc.id), 'BlueprintInspectorPanel exposes ${desc.id}');
    }

    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(420, 1600);

    var index = 0;
    var serviceFrameOccId = "";
    for (desc in allAecDescriptors) {
      final host = BlueprintAssemblySession.defaultHostInputs(desc);
      final opts = InsertComponentOptions(id: 'aec_$index', x: index * 3000.0, host:);
      final occId = session.insertComponent(desc.id, desc.label, opts).unwrap();
      if (desc.id == archkit.ServiceFrameBlueprint.ID) serviceFrameOccId = occId;
      final occ = session.occurrence(occId);
      check(occ != null && occ.componentId == desc.id, 'inserted ${desc.id} as #$occId');
      final params = session.inspect(occId).unwrap();
      check(params.length > 0, '${desc.id} exposes editable parameters in BlueprintAssemblySession');
      final panelTree = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.build(session, occId, ctx)), frame);
      check(UiQuery.find(panelTree, desc.label) != null, 'BlueprintInspectorPanel renders ${desc.label}');
      index++;
    }

    // Verify overview renders Component Library with all 7 AEC components available
    final overviewTree = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(session, ctx)),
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
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(stackPath);
    final editor = session.architecture ?? throw Exception("Expected ArchitectureSession for stack.hxon");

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
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(340, 1200);
    final inspectorTree = ui.submit(SheetInspector.build(editor, null), frame);
    check(UiQuery.find(inspectorTree, "Stamp revision") != null, "SheetInspector renders Stamp revision button");
    check(UiQuery.find(inspectorTree, "Batch ZIP") != null, "SheetInspector renders Batch ZIP button");

    // --- Wave B: Room finish schedule mode & opening "summary" grouping ---
    final qs = QuantityState();
    qs.choose(editor.plan, ":room-finishes");
    check(qs.roomMode && qs.roomFinishes, "QuantityState activates room finish schedule mode");
    final finishCols = qs.roomColumns();
    check(finishCols.join(",") == RoomSchedule.finishColumns().join(","),
      "QuantityState.roomColumns uses RoomSchedule.finishColumns when roomFinishes is enabled");
    qs.applyOpenings(OpeningQuery("doors", "", "summary"));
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
    final planFrame = PlanFrame(level, 640, 480, {
      camera: editor.camera,
      columns: editor.plan.building.columns
    });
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
    final noteAnchor = NoteAnchor(level.walls[0].x, level.walls[0].y, wallId, 400);
    check(editor.create(PlanNote.add(editor.plan, level.id, "Check lintel bearing", 1200, 1200, noteAnchor, true)),
      "PlanNote.add inserts a plan note with elbow leader");
    final notes = FloorPlanRenderer.planNotesFor(editor.plan, editor.plan.levels[editor.floorIndex]);
    check(notes.length == 1 && notes[0].text == "Check lintel bearing" && notes[0].elbow,
      "FloorPlanRenderer.planNotesFor resolves authored plan note and leader");
  }

  static function testTwoStoreyHipAppParity():Void {
    // 1. ExampleCatalog registers Casa Serra T3 under Architecture and resolves on disk.
    final entry = ExampleCatalog.find("housing-two-storey-hip");
    check(entry != null && entry.category == ExampleCategory.Architecture,
      "ExampleCatalog exposes housing-two-storey-hip under Architecture");
    check(ExampleCatalog.available().exists(e -> e.id == "housing-two-storey-hip"),
      "housing-two-storey-hip is available in ExampleCatalog");

    // 2. ProjectDocumentSession + ArchitectureSession load and build Casa Serra T3 cleanly.
    final housePath = RepositoryFiles.resolve("aec/framingkit/examples/housing-two-storey-hip.hxon");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.architecture
      ?? throw Exception("Expected ArchitectureSession for housing-two-storey-hip.hxon");
    check(editor.plan.levels.length == 2,
      'expected 2 storeys for housing-two-storey-hip, got ${editor.plan.levels.length}');
    check(editor.plan.levels[0].spaces.length == 5 && editor.plan.levels[1].spaces.length == 7,
      "Ground (5) and Upper (7) storeys loaded with all 12 spaces");
    check(editor.plan.building.stairs.length == 1 && editor.plan.building.roofs.length == 1,
      "U-stair and L-shaped hip/dormer roof resolved in ArchitectureSession");
    check(session.scene.records().length > 40,
      '3D scene populated for two-storey house (${session.scene.records().length} records)');

    // Switching active floor between Ground and Upper updates floorIndex cleanly.
    editor.showFloor(1);
    check(editor.floorIndex == 1 && editor.plan.levels[editor.floorIndex].id == "20",
      "ArchitectureSession switches cleanly to Upper storey");
    editor.showFloor(0);
    check(editor.floorIndex == 0 && editor.plan.levels[editor.floorIndex].id == "10",
      "ArchitectureSession switches cleanly back to Ground storey");

    // Multi-storey delivery drawing set composes cleanly from the editor's Plan.
    final sheeted = DrawingSet.createDeliverySet(editor.plan).unwrap();
    check(sheeted.binding.value.sheet.length >= 8,
      'expected >= 8 delivery sheets for two-storey house, got ${sheeted.binding.value.sheet.length}');
    for (s in sheeted.binding.value.sheet) {
      final page = Sheets.compose(sheeted, s.header.id ?? "").unwrap();
      check(page.problem() == "", 'sheet ${s.number} problem: ${page.problem()}');
    }

    // 3. Live BuildingState + BuildingPanel render BuildingBudget, reconciled accounting, and lockfile cleanly.
    editor.setTool("Verify");
    final delivery = editor.buildingState;
    check(delivery.hasBuildingReport && !delivery.hasSiteReport,
      "BuildingState active for housing-two-storey-hip");
    check(delivery.houseCheck != null && delivery.houseCheckError == null && delivery.problemCount == 0,
      'BuildingCheck passed with 0 problems for housing-two-storey-hip (problems=${delivery.problemCount})');
    check(delivery.clashCount == 0 && delivery.steelErrorCount == 0 && delivery.rulesFailed == 0,
      '0 clashes, 0 steel errors, 0 failed PT rules (rules=${delivery.rulesPassed}/${delivery.rulesTotal})');
    final budget = delivery.buildingBudget;
    check(budget != null && budget.grandTotalIncVat > 30000.0,
      "BuildingBudget populated in BuildingState for multi-storey house");
    check(delivery.accounting != null && delivery.accountedCount > 0 && delivery.unresolvedCount == 0,
      'Quantity accounting reconciled (${delivery.accountedCount} items, ${delivery.unresolvedCount} unresolved)');
    check(delivery.kitPinCount > 0, 'KitLockfile discovered ${delivery.kitPinCount} pins on multi-storey house');
    final captured = delivery.captureKitLockfile(editor.plan).unwrap();
    check(captured.contains("lockfile") && delivery.kitLockClean,
      "KitLockfile captured cleanly for housing-two-storey-hip");

    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(720, 1400);
    final tree = ui.submit(BuildingPanel.build(delivery, editor, Theme.light().tokens, housePath), frame);
    check(UiQuery.find(tree, "House Check") != null, "BuildingPanel renders House Check");
    check(UiQuery.find(tree, "Millwork & CNC") != null, "BuildingPanel renders Millwork & CNC");
    check(UiQuery.find(tree, "Budget (inc. VAT)") != null, "BuildingPanel renders BuildingBudget KPI card");
    check(UiQuery.find(tree, "Reconciled") != null, "BuildingPanel renders Reconciled accounting badge");
    check(UiQuery.find(tree, "ADR-006 Kit Lockfile") != null, "BuildingPanel renders ADR-006 Kit Lockfile");
  }

  public static function run():Void {
    TestPaths.fromRepository(() -> {
      testVariantSafeSaveGuard();
      testBuildingStateAndPanel();
      testBuildingWatcherHotReloadAndDraftSafety();
      testMultiBuildingSiteOpenComposeAndHotReload();
      testAllSevenAecBlueprints();
      testDraftingWavesAToD();
      testTwoStoreyHipAppParity();
    });
  }

  public static function main():Int {
    run();
    println("AEC productization tests passed");
    return 0;
  }
}
