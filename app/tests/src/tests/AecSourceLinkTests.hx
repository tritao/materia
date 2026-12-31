package tests;

import materia.building.BuildingSteel.BuildingSteelFinding;
import materia.building.BuildingRules.BuildingRuleStatus;
import app.core.testing.UiQuery;
import app.project.ProjectDocumentSession;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.hxon.HxonCodeState;
import haxeon.ui.theme.Theme;
import materia.bim.ui.ArchKitPanel;
import materia.bim.ui.ArchitectureGeometry;
import materia.bim.ui.ArchitectureInspector;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.BuildingPanel;
import materia.building.BuildingReportView;
import materia.cad.ui.HxonDocumentSession;
import materia.project.scene.RepositoryFiles;
import std.fs.Files;
import std.fs.TempDir;

/**
 * Source navigation between a building's 3D scene or delivery panel and its HXON `#id` blocks, through the editor:
 *  1. 3D scene record ID -> `#id` -> exact `HxonCodeState` line/span focus
 *  2. reverse lookup (`blockIdAtLine` & `selectAtLine`) and imported kit symbol resolution
 *  3. `BuildingPanel` clickable source-link actions without clobbering unsaved drafts
 * Site, part and assembly documents are covered by `materia-bim-ui-tests`, `materia-cad-ui-tests` and `materia-sim-blueprint-tests`.
 */
class AecSourceLinkTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("AecSourceLinkTests failed: " + message);
  }

  static function lineOf(source:String, needle:String):Int {
    final idx = source.find(needle);
    check(idx != null, 'Expected "$needle" in fixture source');
    if (idx == null) return -1;
    final prefix = source.slice(source.startIndex(), idx);
    return prefix.split("\n").length;
  }

  static final SAMPLE_HOUSE = '// Bidirectional source-link test house
Building "Link House" #1 {
  exterior = #e0
  partition = #e1
  assembly "Outer Wall" #e0 {
    layer "Core" #e01 { thickness = 200mm }
  }
  assembly "Inner Wall" #e1 {
    layer "Board" #e11 { thickness = 100mm }
  }
  doorType "Entry Door" #dt1 {
    width = 950mm
    height = 2100mm
  }
  doorType "Tight Door" #dt_narrow {
    width = 800mm
    height = 2000mm
  }
  windowType "Standard Window" #wt1 {
    width = 1200mm
    height = 1200mm
    sill = 900mm
  }
  level "Ground" #10 {
    elevation = 0mm
    height = 2800mm
    slab = 200mm
    space "Living" #a1 {
      use = "living"
      x = 0mm
      y = 0mm
      width = 5000mm
      depth = 4000mm
      furniture "Kitchen Sink" #f_sink {
        face = "north"
        along = 600mm
        width = 800mm
        depth = 600mm
        role = "sink"
      }
    }
    partition "Kitchen Run Wall" #p_kit {
      assembly = #e1
      startX = 1000mm
      startY = 2200mm
      endX = 3600mm
      endY = 2200mm
      baseRun "Kitchen Cabinets" #cab1 {
        along = 200mm
        count = 3
        side = "positive"
      }
    }
  }
  wall "South Facade" #w_south {
    owner = #a1
    face = "south"
    assembly = #e0
    door "Entry" #d_entry {
      along = 800mm
      type = #dt1
    }
    door "Utility" #d_narrow {
      along = 2600mm
      type = #dt_narrow
    }
    window "Front" #win_front {
      along = 3500mm
      type = #wt1
    }
  }
  servicePoint "Pipe Start" #sp_a {
    level = #10
    x = 500mm
    y = 500mm
    z = 1500mm
  }
  servicePoint "Pipe End" #sp_b {
    level = #10
    x = 1200mm
    y = -200mm
    z = 1500mm
  }
  serviceRun "Clash Run" #sr_clash {
    system = "cold"
    diameter = 25mm
    path = [#sp_a, #sp_b]
  }
}
';

  static function testSceneToHxonAndReverseLookup():Void {
    scoped var temp = TempDir.create().unwrap();
    final housePath = temp.path.join("link-house.hxon").toString();
    Files.writeText(housePath, SAMPLE_HOUSE).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw Exception("Expected ArchitectureSession for link-house");

    final wallLine = lineOf(SAMPLE_HOUSE, 'wall "South Facade" #w_south');
    final doorLine = lineOf(SAMPLE_HOUSE, 'door "Entry" #d_entry');
    final windowLine = lineOf(SAMPLE_HOUSE, 'window "Front" #win_front');
    final spaceLine = lineOf(SAMPLE_HOUSE, 'space "Living" #a1');
    final furnitureLine = lineOf(SAMPLE_HOUSE, 'furniture "Kitchen Sink" #f_sink');
    final cabinetLine = lineOf(SAMPLE_HOUSE, 'baseRun "Kitchen Cabinets" #cab1');
    final runLine = lineOf(SAMPLE_HOUSE, 'serviceRun "Clash Run" #sr_clash');

    var codeOpenedCount = 0;
    editor.openCodePanel = () -> codeOpenedCount++;

    // 1a. Wall 3D record ID -> #w_south -> exact HxonCodeState line/span
    final southWall = editor.plan.levels[0].walls.find(w -> w.owner == "a1" && w.face == "south")
      ?? throw Exception("Missing south wall of #a1");
    final wallRecordId = "hxon:" + southWall.id;
    check(editor.resolveSceneRecordId(wallRecordId) == "w_south",
      'wall record $wallRecordId should resolve to #w_south (got ${editor.resolveSceneRecordId(wallRecordId)})');
    check(editor.focusSceneRecord(wallRecordId), "focusSceneRecord succeeded for south wall");
    check(editor.code.focusedBlockId == "w_south", "HxonCodeState focused #w_south");
    check(editor.code.focusLine == wallLine,
      'expected wall line $wallLine, got ${editor.code.focusLine}');
    check(!editor.code.focusImported && editor.code.focusRange != null, "main-file wall has codepoint focusRange");
    check(codeOpenedCount == 1, "openCodePanel hook fired on focusSceneRecord");

    // 1b. Derived opening frame 3D record ID -> #d_entry -> exact line
    check(editor.resolveSceneRecordId("hxon:d_entry:derived:frame") == "d_entry",
      "derived door frame resolves to #d_entry");
    check(editor.focusSceneRecord("hxon:d_entry:derived:frame"), "focusSceneRecord succeeded for door frame");
    check(editor.code.focusedBlockId == "d_entry" && editor.code.focusLine == doorLine,
      'expected #d_entry at line $doorLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1c. Window 3D record ID -> #win_front -> exact line
    check(editor.focusSceneRecord("hxon:win_front"), "focusSceneRecord succeeded for window");
    check(editor.code.focusedBlockId == "win_front" && editor.code.focusLine == windowLine,
      'expected #win_front at line $windowLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1d. Room hierarchy key & floor slab 3D record -> #a1 -> exact line
    check(editor.resolveSceneRecordId("arch:space:10:a1") == "a1", "arch:space key resolves to #a1");
    final slab = editor.plan.levels[0].slabs.find(s -> s.space.id == "a1")
      ?? throw Exception("Missing slab for #a1");
    check(editor.focusSceneRecord("hxon:" + slab.id), "focusSceneRecord succeeded for room slab");
    check(editor.code.focusedBlockId == "a1" && editor.code.focusLine == spaceLine,
      'expected #a1 at line $spaceLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1e. Cabinet derived 3D panel record -> #cab1 (baseRun) -> exact line
    final cabRecord = session.scene.records().find(r -> r.id.contains(":derived:cab1/cabinet/"))
      ?? throw Exception("Missing derived cabinet panel record for #cab1");
    check(editor.resolveSceneRecordId(cabRecord.id) == "cab1",
      'cabinet panel ${cabRecord.id} resolves to #cab1 (got ${editor.resolveSceneRecordId(cabRecord.id)})');
    check(editor.focusSceneRecord(cabRecord.id), "focusSceneRecord succeeded for cabinet panel");
    check(editor.code.focusedBlockId == "cab1" && editor.code.focusLine == cabinetLine,
      'expected #cab1 at line $cabinetLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1f. Furniture block #f_sink & serviceRun #sr_clash
    final sinkLoc = editor.sourceLocation("f_sink") ?? throw Exception("Missing sourceLocation for #f_sink");
    check(sinkLoc.blockId == "f_sink" && sinkLoc.line == furnitureLine && !sinkLoc.imported,
      'expected #f_sink at line $furnitureLine, got ${sinkLoc.describe()}');
    check(editor.focusBlock("f_sink"), "focusBlock succeeded for #f_sink");
    check(editor.code.focusedBlockId == "f_sink" && editor.code.focusLine == furnitureLine,
      "HxonCodeState focused #f_sink");

    check(editor.resolveSceneRecordId("hxon:sr_clash:derived:segment/1") == "sr_clash",
      "service segment record resolves to #sr_clash");
    check(editor.focusSceneRecord("hxon:sr_clash:derived:segment/1"), "focusSceneRecord succeeded for service segment");
    check(editor.code.focusedBlockId == "sr_clash" && editor.code.focusLine == runLine,
      'expected #sr_clash at line $runLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1g. ArchitectureInspector "Show in HXON" action & descriptor
    _ = session.scene.select("hxon:win_front");
    final props = ArchitectureInspector.properties(editor, "hxon:win_front");
    check(props.exists(p -> p.label == "Source location"), "ArchitectureInspector includes Source location row");
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(380, 900);
    var inspectorOpenedCode = false;
    final inspectorTree = ui.submit(ArchKitPanel.build(session, false, () -> inspectorOpenedCode = true, null,
      Theme.light().tokens), frame);
    final showBtn = UiQuery.find(inspectorTree, "Show in HXON");
    check(showBtn != null, "ArchitectureInspector / ArchKitPanel renders Show in HXON button");
    if (showBtn != null) UiQuery.click(ui, showBtn);
    check(inspectorOpenedCode, "clicking Show in HXON opens the Code tab");
    check(editor.code.focusedBlockId == "win_front" && editor.code.focusLine == windowLine,
      "clicking Show in HXON focuses #win_front in HxonCodeState");

    // 2. Reverse lookup: blockIdAtLine & selectAtLine
    check(editor.blockIdAtLine(1) == null, "top comment line has no block ID");
    check(editor.blockIdAtLine(wallLine) == "w_south", 'line $wallLine maps back to #w_south');
    check(editor.blockIdAtLine(doorLine) == "d_entry", 'line $doorLine maps back to #d_entry');
    check(editor.blockIdAtLine(doorLine + 1) == "d_entry", "line inside #d_entry body maps back to #d_entry");
    check(editor.blockIdAtLine(windowLine) == "win_front", 'line $windowLine maps back to #win_front');
    check(editor.blockIdAtLine(spaceLine) == "a1", 'line $spaceLine maps back to #a1');
    check(editor.blockIdAtLine(furnitureLine) == "f_sink", 'line $furnitureLine maps back to #f_sink');
    check(editor.blockIdAtLine(cabinetLine) == "cab1", 'line $cabinetLine maps back to #cab1');

    check(editor.selectAtLine(doorLine) == "d_entry", "selectAtLine returns #d_entry");
    check(session.scene.selectedId == "hxon:d_entry",
      'selectAtLine selected hxon:d_entry (got ${session.scene.selectedId})');
    check(editor.selectAtLine(wallLine) == "w_south", "selectAtLine returns #w_south");
    check(ArchitectureGeometry.sourceId(session.scene.selectedId) == southWall.id,
      'selectAtLine selected south wall ${southWall.id} (got ${session.scene.selectedId})');
  }

  static function testImportedKitSymbolResolution():Void {
    final housePath = RepositoryFiles.resolve("aec/framing/examples/housing-t2.hxon");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw Exception("Expected ArchitectureSession for housing-t2.hxon");

    // Main document symbol (#w_south)
    final mainLoc = editor.sourceLocation("w_south") ?? throw Exception("Missing #w_south in housing-t2.hxon");
    check(!mainLoc.imported && mainLoc.fileName() == "housing-t2.hxon" && mainLoc.line > 1,
      'main symbol #w_south resolves in housing-t2.hxon (${mainLoc.describe()})');

    // Imported LGS kit symbol (#fe3 windowType & #c2 Exterior 153 assembly in casa-patio-lgs.hxon)
    final fe3 = editor.sourceLocation("fe3") ?? throw Exception("Missing imported #fe3 in housing-t2.hxon");
    check(fe3.imported, "#fe3 is marked imported");
    check(fe3.kind == "windowType" && fe3.blockId == "fe3",
      'expected windowType #fe3, got ${fe3.kind} #${fe3.blockId}');
    check(fe3.fileName() == "casa-patio-lgs.hxon" && fe3.line > 100 && fe3.column >= 1,
      'expected casa-patio-lgs.hxon line > 100, got ${fe3.describe()}');

    final c2 = editor.sourceLocation("c2") ?? throw Exception("Missing imported #c2 in housing-t2.hxon");
    check(c2.imported && c2.kind == "assembly" && c2.fileName() == "casa-patio-lgs.hxon" && c2.line > 20,
      'expected imported assembly #c2 in casa-patio-lgs.hxon, got ${c2.describe()}');

    // Imported T2 plan fragment symbol (#a1 space & #d_entry door in casa-patio-t2-plan.hxon)
    final a1 = editor.sourceLocation("a1") ?? throw Exception("Missing imported #a1 in housing-t2.hxon");
    check(a1.imported && a1.kind == "space" && a1.fileName() == "casa-patio-t2-plan.hxon" && a1.line > 50,
      'expected imported space #a1 in casa-patio-t2-plan.hxon, got ${a1.describe()}');

    // Focusing an imported symbol reports its imported file & line cleanly without crashing or jumping wrong lines
    var opened = false;
    editor.openCodePanel = () -> opened = true;
    check(editor.focusBlock("fe3"), "focusBlock succeeded for imported #fe3");
    check(opened, "focusBlock invoked openCodePanel for imported #fe3");
    check(editor.code.focusedBlockId == "fe3" && editor.code.focusImported, "HxonCodeState marks #fe3 as imported");
    check(editor.code.focusLine == fe3.line && editor.code.focusRange == null,
      "imported focus keeps exact imported line and avoids highlighting a wrong line in main buffer");
    check(editor.code.focusNotice.contains("casa-patio-lgs.hxon") && editor.code.focusNotice.contains('${fe3.line}'),
      'imported focus notice reports file and line: "${editor.code.focusNotice}"');

    // Code panel renders the imported-file notice cleanly headlessly
    final ui = UiContext(null, TestPaths.hostFonts());
    final codeTree = ui.submit(ArchKitPanel.build(session, true, null, null, Theme.light().tokens),
      LayoutFrame(640, 480));
    check(UiQuery.find(codeTree, editor.code.focusNotice) != null,
      "HxonCodePanel displays imported kit location notice");
  }

  static function testDeliveryPanelSourceLinksAndDraftSafety():Void {
    scoped var temp = TempDir.create().unwrap();
    final housePath = temp.path.join("delivery-links.hxon").toString();
    Files.writeText(housePath, SAMPLE_HOUSE).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw Exception("Expected ArchitectureSession for delivery-links");

    editor.refreshBuildingState(housePath);

    // Capture a kit lockfile, then introduce a drift on #d_entry to test drifted kit-lock jump buttons too.
    final captured = editor.buildingState.captureKitLockfile(editor.plan).unwrap();
    final driftedLock = captured.replace('blueprintSha256 = "', 'blueprintSha256 = "0000');
    final report = editor.buildingState.verifyKitLockfile(editor.plan, driftedLock).unwrap();
    check(!report.clean, "modified lockfile reports drift");

    // Verify DeliveryPanel link resolvers for clashes, steel findings, failed PT rules, and drifted kit pins.
    check(editor.buildingState.serviceClashes.length > 0, "fixture produces a service clash on #sr_clash");
    check(BuildingPanel.resolveClashBlockId(editor, editor.buildingState.serviceClashes[0]) == "sr_clash",
      "service clash resolves to #sr_clash");
    final syntheticSteel = BuildingSteelFinding("error", "MISSING_FASTENER", "w_south", "stud/1", "f1",
      "Test steel error");
    check(BuildingPanel.resolveIssueBlockId(editor, BuildingReportView.steelIssue(syntheticSteel)) == "w_south",
      "steel finding resolves host #w_south");
    final failedNarrowDoor = editor.buildingState.ruleResults.find(r -> r.subject == "Utility"
      && r.status == BuildingRuleStatus.Fail);
    check(failedNarrowDoor != null, "fixture produces a failed PT rule on narrow door #d_narrow");
    if (failedNarrowDoor != null) {
      check(BuildingPanel.resolveRuleBlockId(editor, BuildingReportView.rule(failedNarrowDoor)) == "d_narrow",
        "failed PT door rule resolves to #d_narrow");
    }
    final links = BuildingPanel.sourceLinks(editor.buildingState, editor);
    check(links.exists(l -> l.category == "clash" && l.blockId == "sr_clash"), "sourceLinks includes clash #sr_clash");
    check(links.exists(l -> l.category == "rule" && l.blockId == "d_narrow"), "sourceLinks includes PT rule #d_narrow");
    check(links.exists(l -> l.category == "kit-lock" && l.blockId == "d_entry"),
      "sourceLinks includes drifted kit lock #d_entry");

    // Create an unsaved user draft with 2 extra lines at the top: jumping from Delivery MUST NOT clobber the draft!
    final unsavedDraft = "// unsaved user comment 1\n// unsaved user comment 2\n" + editor.accepted;
    editor.input(unsavedDraft);
    check(editor.hasUnappliedDraft() && editor.draft == unsavedDraft, "unsaved draft active before delivery jump");

    var revealedCount = 0;
    editor.openCodePanel = () -> revealedCount++;

    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(720, 1800);
    final tokens = Theme.light().tokens;
    final deliveryTree = ui.submit(BuildingPanel.build(editor.buildingState, editor, tokens, housePath), frame);

    // Click #d_narrow jump button from failed PT rule
    final ruleBtn = UiQuery.find(deliveryTree, "#d_narrow");
    check(ruleBtn != null, "BuildingPanel renders clickable #d_narrow button for failed PT rule");
    if (ruleBtn != null) UiQuery.click(ui, ruleBtn);
    check(editor.draft == unsavedDraft && editor.hasUnappliedDraft(),
      "clicking PT rule jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "d_narrow", "focused #d_narrow from PT rule button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'door "Utility" #d_narrow'),
      'focused live shifted line in unsaved draft (got ${editor.code.focusLine})');
    check(editor.code.focusRange != null && revealedCount == 1, "PT rule jump highlighted range and revealed Code");

    // Click #sr_clash jump button from service clash
    final clashBtn = UiQuery.find(deliveryTree, "#sr_clash");
    check(clashBtn != null, "BuildingPanel renders clickable #sr_clash button for service clash");
    if (clashBtn != null) UiQuery.click(ui, clashBtn);
    check(editor.draft == unsavedDraft, "clicking service clash jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "sr_clash", "focused #sr_clash from service clash button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'serviceRun "Clash Run" #sr_clash'),
      'focused live shifted #sr_clash line in unsaved draft (got ${editor.code.focusLine})');
    check(revealedCount == 2, "clash jump revealed Code");

    // Click #d_entry jump button from drifted kit lockfile entry
    final lockBtn = UiQuery.find(deliveryTree, "#d_entry");
    check(lockBtn != null, "BuildingPanel renders clickable #d_entry button for drifted kit lockfile entry");
    if (lockBtn != null) UiQuery.click(ui, lockBtn);
    check(editor.draft == unsavedDraft, "clicking kit lockfile jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "d_entry", "focused #d_entry from drifted kit lockfile button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'door "Entry" #d_entry'),
      'focused live shifted #d_entry line in unsaved draft (got ${editor.code.focusLine})');
    check(revealedCount == 3, "kit lockfile jump revealed Code");

    // Verify HxonCodePanel renders with active focusRange while unsaved draft is intact
    final codeTree = ui.submit(ArchKitPanel.build(session, true, null, null, tokens), LayoutFrame(640, 480));
    check(editor.pending && UiQuery.find(codeTree, "Checking changes…") != null
      && UiQuery.find(codeTree, "In sync") == null,
      "HxonCodePanel keeps unsaved draft status after programmatic focus");
    check(HxonCodeState.lineAtOffset(unsavedDraft, editor.code.focusRange?.anchor ?? 0) == editor.code.focusLine,
      "focusRange anchor matches focused line in unsaved draft");
  }

  public static function run():Void {
    TestPaths.fromRepository(() -> {
      testSceneToHxonAndReverseLookup();
      testImportedKitSymbolResolution();
      testDeliveryPanelSourceLinksAndDraftSafety();
    });
  }

  public static function main():Int {
    run();
    println("AEC source link tests passed");
    return 0;
  }
}
