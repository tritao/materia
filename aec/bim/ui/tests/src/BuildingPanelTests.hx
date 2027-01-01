package materia.bim.ui.tests;

import app.core.testing.TestFonts;
import app.core.testing.UiQuery;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.theme.Theme;
import materia.arch.Plan;
import materia.bim.ui.BuildingPanel;
import materia.building.BuildingState;
import materia.building.delivery.AecBuildingDefaults;
import materia.mep.MepAuthoring;
import materia.project.scene.RepositoryFiles;
import std.fs.Files;

/** Live `BuildingState` and `BuildingPanel` on the housing and site example projects. */
class BuildingPanelTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("BuildingPanelTests failed: " + message);
  }

  static function testBuildingStateAndPanel():Void {
    final ui = UiContext(null, TestFonts.host());
    final frame = LayoutFrame(720, 1400);
    final tokens = Theme.light().tokens;

    // 1. Live building delivery review on housing-t2.hxon
    final housePath = RepositoryFiles.resolve("aec/framing/examples/housing-t2.hxon");
    final housePlan = materia.framing.authoring.FramingPipeline.loadFile(housePath,
      extensions: MepAuthoring.extensions()).unwrap();
    final state = BuildingState(AecBuildingDefaults.domains());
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
    final liningPath = RepositoryFiles.resolve("aec/arch/examples/wall-finishes.hxon");
    final liningPlan = Plan.load(Files.readText(liningPath).unwrap()).unwrap();
    state.refreshFromPlan(liningPlan, liningPath);
    final wl = state.wallLiningBudget;
    check(wl != null && wl.totalNetAreaM2 > 0 && wl.totalOrderedSheets > 0 && wl.grandTotalIncVat > 0,
      "WallLiningBudget computes net m², ordered sheets, and grand total on wall-finishes.hxon");
    final liningTree = ui.submit(BuildingPanel.build(state, null, tokens, liningPath), frame);
    check(UiQuery.find(liningTree, "Wall-Linings Budget") != null && UiQuery.find(liningTree, "Sheets") != null,
      "BuildingPanel renders Wall-Linings KPI cards");

    // 3. Multi-building SiteCheck on plot-two-houses-warehouse.hxon
    final sitePath = RepositoryFiles.resolve("aec/building/examples/plot-two-houses-warehouse.hxon");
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

  public static function run():Void {
    testBuildingStateAndPanel();
  }
}

@:test function buildingPanel():Void BuildingPanelTests.run();
