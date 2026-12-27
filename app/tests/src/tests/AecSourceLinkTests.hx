package tests;

import app.bim.ArchKitPanel;
import app.bim.ArchitectureGeometry;
import app.bim.ArchitectureInspector;
import app.blueprint.BlueprintAssemblySession;
import app.cad.HxonCodePanel.HxonCodeState;
import app.cad.HxonDocumentSession;
import app.cad.HxonSourceLinks;
import app.editor.bim.AecDeliveryPanel;
import app.project.ProjectDocumentSession;
import codes.pt.Rule.RuleStatus;
import deliverykit.SiteDocument;
import framingkit.ConnectionAudit.AuditFinding;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.theme.Theme;
import machinekit.blueprints.ServoBlueprint;
import projectkit.scene.RepositoryFiles;
import std.document.Document;
import std.fs.Files;
import std.fs.TempDir;

/**
 * Headless regression suite for bidirectional 3D / Delivery <-> HXON `#id` source navigation
 * and shared `HxonSourceLinks` resolution across all HXON document kinds:
 *  1. Building HXON: 3D scene record ID -> `#id` -> exact `HxonCodeState` line/span focus
 *  2. Building HXON: reverse lookup (`blockIdAtLine` & `selectAtLine`) + imported kit symbol resolution
 *  3. Building HXON: `AecDeliveryPanel` clickable source-link actions without clobbering unsaved drafts
 *  4. Site HXON: `SiteDocument` / `plot-two-houses-warehouse.hxon` lookup, `allBlockIds`, reverse lookup & focus
 *  5. Mechanical `.part.hxon`: `HxonDocumentSession` feature/sketch/constraint/parameter lookup & `HxonCodeState` focus
 *  6. Mechanical `.assembly.hxon`: `BlueprintAssemblySession` occurrence/mate/parameter lookup & `HxonCodeState` focus
 */
class AecSourceLinkTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception("AecSourceLinkTests failed: " + message);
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
    width = 650mm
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

    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.architecture ?? throw new Exception("Expected ArchitectureSession for link-house");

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
      ?? throw new Exception("Missing south wall of #a1");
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
      ?? throw new Exception("Missing slab for #a1");
    check(editor.focusSceneRecord("hxon:" + slab.id), "focusSceneRecord succeeded for room slab");
    check(editor.code.focusedBlockId == "a1" && editor.code.focusLine == spaceLine,
      'expected #a1 at line $spaceLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1e. Cabinet derived 3D panel record -> #cab1 (baseRun) -> exact line
    final cabRecord = session.scene.records().find(r -> r.id.contains(":derived:cab1/cabinet/"))
      ?? throw new Exception("Missing derived cabinet panel record for #cab1");
    check(editor.resolveSceneRecordId(cabRecord.id) == "cab1",
      'cabinet panel ${cabRecord.id} resolves to #cab1 (got ${editor.resolveSceneRecordId(cabRecord.id)})');
    check(editor.focusSceneRecord(cabRecord.id), "focusSceneRecord succeeded for cabinet panel");
    check(editor.code.focusedBlockId == "cab1" && editor.code.focusLine == cabinetLine,
      'expected #cab1 at line $cabinetLine, got ${editor.code.focusedBlockId}@${editor.code.focusLine}');

    // 1f. Furniture block #f_sink & serviceRun #sr_clash
    final sinkLoc = editor.sourceLocation("f_sink") ?? throw new Exception("Missing sourceLocation for #f_sink");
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
    final ui = new UiContext(null, TestPaths.hostFonts());
    final frame = new LayoutFrame(380, 900);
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
    final housePath = RepositoryFiles.resolve("aec/framingkit/examples/housing-t2.hxon");
    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.architecture ?? throw new Exception("Expected ArchitectureSession for housing-t2.hxon");

    // Main document symbol (#w_south)
    final mainLoc = editor.sourceLocation("w_south") ?? throw new Exception("Missing #w_south in housing-t2.hxon");
    check(!mainLoc.imported && mainLoc.fileName() == "housing-t2.hxon" && mainLoc.line > 1,
      'main symbol #w_south resolves in housing-t2.hxon (${mainLoc.describe()})');

    // Imported LGS kit symbol (#fe3 windowType & #c2 Exterior 153 assembly in casa-patio-lgs.hxon)
    final fe3 = editor.sourceLocation("fe3") ?? throw new Exception("Missing imported #fe3 in housing-t2.hxon");
    check(fe3.imported, "#fe3 is marked imported");
    check(fe3.kind == "windowType" && fe3.blockId == "fe3",
      'expected windowType #fe3, got ${fe3.kind} #${fe3.blockId}');
    check(fe3.fileName() == "casa-patio-lgs.hxon" && fe3.line > 100 && fe3.column >= 1,
      'expected casa-patio-lgs.hxon line > 100, got ${fe3.describe()}');

    final c2 = editor.sourceLocation("c2") ?? throw new Exception("Missing imported #c2 in housing-t2.hxon");
    check(c2.imported && c2.kind == "assembly" && c2.fileName() == "casa-patio-lgs.hxon" && c2.line > 20,
      'expected imported assembly #c2 in casa-patio-lgs.hxon, got ${c2.describe()}');

    // Imported T2 plan fragment symbol (#a1 space & #d_entry door in casa-patio-t2-plan.hxon)
    final a1 = editor.sourceLocation("a1") ?? throw new Exception("Missing imported #a1 in housing-t2.hxon");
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
    final ui = new UiContext(null, TestPaths.hostFonts());
    final codeTree = ui.submit(ArchKitPanel.build(session, true, null, null, Theme.light().tokens),
      new LayoutFrame(640, 480));
    check(UiQuery.find(codeTree, editor.code.focusNotice) != null,
      "HxonCodePanel displays imported kit location notice");
  }

  static function testDeliveryPanelSourceLinksAndDraftSafety():Void {
    scoped var temp = TempDir.create().unwrap();
    final housePath = temp.path.join("delivery-links.hxon").toString();
    Files.writeText(housePath, SAMPLE_HOUSE).unwrap();

    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    session.open(housePath);
    final editor = session.architecture ?? throw new Exception("Expected ArchitectureSession for delivery-links");

    editor.delivery.refreshFromPlan(editor.plan, housePath);

    // Capture a kit lockfile, then introduce a drift on #d_entry to test drifted kit-lock jump buttons too.
    final captured = editor.delivery.captureKitLockfile(editor.plan).unwrap();
    final driftedLock = captured.replace('blueprintSha256 = "', 'blueprintSha256 = "0000');
    final report = editor.delivery.verifyKitLockfile(editor.plan, driftedLock).unwrap();
    check(!report.clean, "modified lockfile reports drift");

    // Verify DeliveryPanel link resolvers for clashes, steel findings, failed PT rules, and drifted kit pins.
    check(editor.delivery.serviceClashes.length > 0, "fixture produces a service clash on #sr_clash");
    check(AecDeliveryPanel.resolveClashBlockId(editor, editor.delivery.serviceClashes[0]) == "sr_clash",
      "service clash resolves to #sr_clash");
    final syntheticSteel = new AuditFinding("error", "MISSING_FASTENER", "w_south", "stud/1", "f1", "Test steel error");
    check(AecDeliveryPanel.resolveSteelBlockId(editor, syntheticSteel) == "w_south",
      "steel finding resolves host #w_south");
    final failedNarrowDoor = editor.delivery.ruleResults.find(r -> r.subject == "Utility"
      && r.status == RuleStatus.Fail);
    check(failedNarrowDoor != null, "fixture produces a failed PT rule on narrow door #d_narrow");
    if (failedNarrowDoor != null) {
      check(AecDeliveryPanel.resolveRuleBlockId(editor, failedNarrowDoor) == "d_narrow",
        "failed PT door rule resolves to #d_narrow");
    }
    final links = AecDeliveryPanel.sourceLinks(editor.delivery, editor);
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

    final ui = new UiContext(null, TestPaths.hostFonts());
    final frame = new LayoutFrame(720, 1800);
    final tokens = Theme.light().tokens;
    final deliveryTree = ui.submit(AecDeliveryPanel.build(editor.delivery, editor, tokens, housePath), frame);

    // Click #d_narrow jump button from failed PT rule
    final ruleBtn = UiQuery.find(deliveryTree, "#d_narrow");
    check(ruleBtn != null, "AecDeliveryPanel renders clickable #d_narrow button for failed PT rule");
    if (ruleBtn != null) UiQuery.click(ui, ruleBtn);
    check(editor.draft == unsavedDraft && editor.hasUnappliedDraft(),
      "clicking PT rule jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "d_narrow", "focused #d_narrow from PT rule button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'door "Utility" #d_narrow'),
      'focused live shifted line in unsaved draft (got ${editor.code.focusLine})');
    check(editor.code.focusRange != null && revealedCount == 1, "PT rule jump highlighted range and revealed Code");

    // Click #sr_clash jump button from service clash
    final clashBtn = UiQuery.find(deliveryTree, "#sr_clash");
    check(clashBtn != null, "AecDeliveryPanel renders clickable #sr_clash button for service clash");
    if (clashBtn != null) UiQuery.click(ui, clashBtn);
    check(editor.draft == unsavedDraft, "clicking service clash jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "sr_clash", "focused #sr_clash from service clash button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'serviceRun "Clash Run" #sr_clash'),
      'focused live shifted #sr_clash line in unsaved draft (got ${editor.code.focusLine})');
    check(revealedCount == 2, "clash jump revealed Code");

    // Click #d_entry jump button from drifted kit lockfile entry
    final lockBtn = UiQuery.find(deliveryTree, "#d_entry");
    check(lockBtn != null, "AecDeliveryPanel renders clickable #d_entry button for drifted kit lockfile entry");
    if (lockBtn != null) UiQuery.click(ui, lockBtn);
    check(editor.draft == unsavedDraft, "clicking kit lockfile jump button preserves unsaved draft");
    check(editor.code.focusedBlockId == "d_entry", "focused #d_entry from drifted kit lockfile button");
    check(editor.code.focusLine == lineOf(unsavedDraft, 'door "Entry" #d_entry'),
      'focused live shifted #d_entry line in unsaved draft (got ${editor.code.focusLine})');
    check(revealedCount == 3, "kit lockfile jump revealed Code");

    // Verify HxonCodePanel renders with active focusRange while unsaved draft is intact
    final codeTree = ui.submit(ArchKitPanel.build(session, true, null, null, tokens), new LayoutFrame(640, 480));
    check(UiQuery.find(codeTree, "Not applied") != null,
      "HxonCodePanel keeps unsaved draft status after programmatic focus");
    check(HxonCodeState.lineAtOffset(unsavedDraft, editor.code.focusRange?.anchor ?? 0) == editor.code.focusLine,
      "focusRange anchor matches focused line in unsaved draft");
  }

  static final SAMPLE_PART =
    '// Shared source-link test mechanical part
part "Pivot Lug" #lug_root {
  param "reach" #p_reach { value = 60mm export = true min = 20 max = 200 }
  param "thickness" #p_thick { value = 12mm export = true min = 4 max = 40 }

  constrained "Outline" #sk_main {
    point #10 { x = 0mm y = -20mm }
    point #11 { x = -56mm y = -20mm }
    point #12 { x = -56mm y = 20mm }
    point #13 { x = 0mm y = 20mm }
    line #21 { start = "10" end = "11" }
    line #22 { start = "11" end = "12" }
    line #23 { start = "12" end = "13" }
    line #24 { start = "13" end = "10" }
    fixed #31 { point = "10" }
    fixed #36 { point = "13" }
    horizontal #32 { line = "21" }
    horizontal #33 { line = "23" }
    vertical #34 { line = "22" }
    vertical #35 { line = "24" }
    distance "Reach" #c_reach { start = "10" end = "11" length = param.reach.value }
  }

  extrude "Body" #ext_body {
    source = "sk_main"
    amount = param.thickness.value
  }

  port "base" #pt_base {
    kind = "cadkit.frame"
    anchor = "datum"
    x = -param.reach.value
    y = 0mm
    z = 0mm
    axis = [-1, 0, 0]
  }
}
';

  static final SAMPLE_ASSEMBLY =
    '// Shared source-link test mechanical assembly
assembly "Drive Cell" #asm_cell {
  length_unit = "mm"
  param "rail_span" #p_span { value = 240mm export = true }
  use "servo" { component = "machinekit.motion.servo" version = "1.0.0" }
  use "lug" { component = "parts/pivot-lug" version = "1.0.0" }

  component "Drive Motor" #c1 {
    of = "servo"
    set "power" { value = 400W }
  }

  component "Pivot Bracket" #c2 {
    of = "lug"
    x = 120mm
    set "thickness" { value = 16mm }
  }

  mate "Motor To Bracket" #m1 {
    from = "c1.flange"
    to = "c2.base"
    kind = "fixed"
  }
}
';

  static function testSiteHxonSourceLinks():Void {
    final sitePath = RepositoryFiles.resolve("aec/deliverykit/examples/plot-two-houses-warehouse.hxon");
    final loadedSite = SiteDocument.load(sitePath).unwrap();
    check(loadedSite.site.buildings.length == 3, "plot-two-houses-warehouse.hxon loads 3 placed buildings");

    final siteSource = Files.readText(sitePath).unwrap();
    final siteDoc = Document.parse(siteSource).unwrap();

    final ids = HxonSourceLinks.allBlockIds(siteDoc);
    for (expected in [
      "estate-1",
      "plot-terrain",
      "pad-h1",
      "pad-wh",
      "swale-south",
      "house-1",
      "house-2",
      "warehouse-1",
      "truck-access",
      "ap3"
    ]) {
      check(ids.contains(expected), 'Site allBlockIds includes #$expected');
    }

    final house2Line = lineOf(siteSource, 'building "Casa Pátio T2 North-Center" #house-2');
    final warehouseLine = lineOf(siteSource, 'building "Warehouse 500m²" #warehouse-1');
    final accessLine = lineOf(siteSource, 'access "Heavy Truck Access Drive" #truck-access');
    final padWhLine = lineOf(siteSource, 'platform "Warehouse Pad" #pad-wh');
    final ap2Line = lineOf(siteSource, 'point "South Yard Bend" #ap2');
    final originBodyLine = lineOf(siteSource, "easting = 0m");

    final house2Loc = HxonSourceLinks.sourceLocation(siteDoc, "house-2", sitePath)
      ?? throw new Exception("Missing sourceLocation for #house-2");
    check(house2Loc.blockId == "house-2" && house2Loc.kind == "building" && house2Loc.line == house2Line
      && !house2Loc.imported && house2Loc.fileName() == "plot-two-houses-warehouse.hxon",
      'unexpected #house-2 location: ${house2Loc.describe()}');

    final warehouseLoc = HxonSourceLinks.sourceLocation(siteDoc, "#warehouse-1", sitePath)
      ?? throw new Exception("Missing sourceLocation for #warehouse-1");
    check(warehouseLoc.blockId == "warehouse-1" && warehouseLoc.line == warehouseLine,
      'expected #warehouse-1 at line $warehouseLine, got ${warehouseLoc.describe()}');

    final padFromDoc = HxonSourceLinks.sourceLocation(siteDoc, "pad-wh", sitePath)
      ?? throw new Exception("Missing sourceLocation for #pad-wh");
    final padFromText = HxonSourceLinks.sourceLocationInText(siteSource, "pad-wh", sitePath)
      ?? throw new Exception("Missing sourceLocationInText for #pad-wh");
    check(padFromDoc == padFromText && padFromDoc.line == padWhLine,
      'sourceLocation and sourceLocationInText agree on #pad-wh at line $padWhLine');

    // Reverse line lookups on Site HXON (both Document and raw text helpers)
    check(HxonSourceLinks.blockIdAtLine(siteDoc, house2Line) == "house-2", "Site header line maps to #house-2");
    check(HxonSourceLinks.blockIdAtLine(siteDoc, house2Line + 2) == "house-2", "Site body line maps to #house-2");
    check(HxonSourceLinks.blockIdAtLine(siteDoc, accessLine) == "truck-access", "access line maps to #truck-access");
    check(HxonSourceLinks.blockIdAtLine(siteDoc, ap2Line) == "ap2", "nested access point line maps to #ap2");
    check(HxonSourceLinks.blockIdAtLine(siteDoc, originBodyLine) == "plot-terrain",
      "anonymous origin block line inherits enclosing #plot-terrain");
    check(HxonSourceLinks.blockIdAtLineInText(siteSource, warehouseLine + 1) == "warehouse-1",
      "blockIdAtLineInText maps warehouse body line to #warehouse-1");

    // Tolerant fallback on incomplete/unparseable Site draft text
    final brokenDraft = siteSource + '\n  building "Draft Shed" #draft_shed {\n    x = 1m\n';
    final draftLoc = HxonSourceLinks.sourceLocationInText(brokenDraft, "draft_shed", sitePath)
      ?? throw new Exception("Expected tolerant fallback for #draft_shed");
    check(draftLoc.blockId == "draft_shed" && draftLoc.line == lineOf(brokenDraft, "#draft_shed"),
      'tolerant sourceLocationInText found #draft_shed (${draftLoc.describe()})');
    check(HxonSourceLinks.blockIdAtLineInText(brokenDraft, draftLoc.line + 1) == "draft_shed",
      "tolerant blockIdAtLineInText resolves unclosed #draft_shed body line");

    // Focus a Site block inside HxonCodeState via shared HxonSourceLinks.focusLocation
    final codeState = new HxonCodeState();
    check(HxonSourceLinks.focusLocation(codeState, siteSource, warehouseLoc),
      "focusLocation succeeded for Site #warehouse-1");
    check(codeState.focusedBlockId == "warehouse-1" && codeState.focusLine == warehouseLine
      && codeState.focusRange != null && !codeState.focusImported,
      'HxonCodeState focused Site #warehouse-1 at line $warehouseLine');
  }

  static function testMechanicalPartSourceLinks():Void {
    final session = HxonDocumentSession.openPart(SAMPLE_PART, "pivot-lug.part.hxon").unwrap();
    defer session.dispose();

    final reachLine = lineOf(SAMPLE_PART, 'param "reach" #p_reach');
    final sketchLine = lineOf(SAMPLE_PART, 'constrained "Outline" #sk_main');
    final distLine = lineOf(SAMPLE_PART, 'distance "Reach" #c_reach');
    final extrudeLine = lineOf(SAMPLE_PART, 'extrude "Body" #ext_body');
    final portLine = lineOf(SAMPLE_PART, 'port "base" #pt_base');

    final parsedDoc = session.parsedDocument ?? throw new Exception("Expected parsedDocument for .part.hxon");
    final ids = HxonSourceLinks.allBlockIds(parsedDoc);
    for (expected in ["lug_root", "p_reach", "p_thick", "sk_main", "c_reach", "ext_body", "pt_base"]) {
      check(ids.contains(expected), '.part.hxon allBlockIds includes #$expected');
    }

    // Forward lookup by #id, 2-segment block path, and part:<id> scene key
    final paramLoc = session.sourceLocation("#p_reach") ?? throw new Exception("Missing #p_reach");
    check(paramLoc.blockId == "p_reach" && paramLoc.kind == "param" && paramLoc.line == reachLine
      && paramLoc.fileName() == "pivot-lug.part.hxon" && !paramLoc.imported,
      'unexpected #p_reach location: ${paramLoc.describe()}');

    final paramByPath = session.sourceLocation("param.reach") ?? throw new Exception("Missing param.reach");
    check(paramByPath == paramLoc, "2-segment path param.reach matches #p_reach location");

    final rootBySceneKey = session.sourceLocation("part:lug_root") ?? throw new Exception("Missing part:lug_root");
    check(rootBySceneKey.blockId == "lug_root" && rootBySceneKey.kind == "part",
      'part:lug_root resolved to ${rootBySceneKey.describe()}');

    final sketchLoc = session.sourceLocation("sk_main") ?? throw new Exception("Missing #sk_main");
    check(sketchLoc.line == sketchLine && sketchLoc.kind == "constrained", "sketch #sk_main matches exact line");

    final distLoc = session.sourceLocation("c_reach") ?? throw new Exception("Missing #c_reach");
    check(distLoc.line == distLine && distLoc.kind == "distance", "constraint #c_reach matches exact line");

    final extrudeLoc = session.sourceLocation("ext_body") ?? throw new Exception("Missing #ext_body");
    check(extrudeLoc.line == extrudeLine && extrudeLoc.kind == "extrude", "extrude #ext_body matches exact line");

    // Reverse line lookup
    check(session.blockIdAtLine(1) == null, "top comment in .part.hxon has no block ID");
    check(session.blockIdAtLine(reachLine) == "p_reach", "param line maps back to #p_reach");
    check(session.blockIdAtLine(sketchLine) == "sk_main", "sketch header line maps back to #sk_main");
    check(session.blockIdAtLine(distLine) == "c_reach", "distance constraint line maps back to #c_reach");
    check(session.blockIdAtLine(extrudeLine + 1) == "ext_body", "extrude body line maps back to #ext_body");
    check(session.blockIdAtLine(portLine + 2) == "pt_base", "port body line maps back to #pt_base");

    // Programmatic focus in HxonCodeState
    final codeState = new HxonCodeState();
    check(session.focusBlock("ext_body", codeState), "focusBlock succeeded for #ext_body");
    check(codeState.focusedBlockId == "ext_body" && codeState.focusLine == extrudeLine && codeState.focusRange != null
      && !codeState.focusImported,
      'HxonCodeState focused #ext_body at line $extrudeLine');
    check(HxonCodeState.lineAtOffset(session.source, codeState.focusRange?.anchor ?? 0) == extrudeLine,
      "part focusRange anchor matches extrude line");

    check(session.focusBlock("p_reach", codeState), "focusBlock succeeded for #p_reach");
    check(codeState.focusedBlockId == "p_reach" && codeState.focusLine == reachLine,
      'HxonCodeState focused #p_reach at line $reachLine');
    check(session.source == SAMPLE_PART, "focusBlock does not mutate .part.hxon source");
  }

  static function testMechanicalAssemblySourceLinks():Void {
    final registry = BlueprintAssemblySession.discoverRegistry([ServoBlueprint.descriptor()], null,
      ["parts/pivot-lug" => SAMPLE_PART]).unwrap();
    final session = new BlueprintAssemblySession();
    defer session.dispose();

    final opened = session.open(SAMPLE_ASSEMBLY, registry).unwrap();
    session.attachPath("cell.assembly.hxon");

    final spanLine = lineOf(SAMPLE_ASSEMBLY, 'param "rail_span" #p_span');
    final useServoLine = lineOf(SAMPLE_ASSEMBLY, 'use "servo"');
    final driveLine = lineOf(SAMPLE_ASSEMBLY, 'component "Drive Motor" #c1');
    final bracketLine = lineOf(SAMPLE_ASSEMBLY, 'component "Pivot Bracket" #c2');
    final mateLine = lineOf(SAMPLE_ASSEMBLY, 'mate "Motor To Bracket" #m1');

    final ids = HxonSourceLinks.allBlockIds(opened.document);
    for (expected in ["asm_cell", "p_span", "c1", "c2", "m1"]) {
      check(ids.contains(expected), '.assembly.hxon allBlockIds includes #$expected');
    }

    // Forward lookup by #id, BlueprintScene prefix, port ref, param name, and use alias
    final c1Loc = session.sourceLocation("c1") ?? throw new Exception("Missing #c1");
    check(c1Loc.blockId == "c1" && c1Loc.kind == "component" && c1Loc.line == driveLine
      && c1Loc.fileName() == "cell.assembly.hxon" && !c1Loc.imported,
      'unexpected #c1 location: ${c1Loc.describe()}');

    final c1ByScene = session.sourceLocation("blueprint:c1") ?? throw new Exception("Missing blueprint:c1");
    check(c1ByScene == c1Loc, "blueprint:c1 scene key matches #c1 location");

    final c1ByPort = session.sourceLocation("c1.flange") ?? throw new Exception("Missing c1.flange");
    check(c1ByPort == c1Loc, "port ref c1.flange resolves to #c1 location");

    final mateLoc = session.sourceLocation("#m1") ?? throw new Exception("Missing #m1");
    check(mateLoc.blockId == "m1" && mateLoc.kind == "mate" && mateLoc.line == mateLine,
      'expected #m1 at line $mateLine, got ${mateLoc.describe()}');

    final paramLoc = session.sourceLocation("p_span") ?? throw new Exception("Missing #p_span");
    final paramByName = session.sourceLocation("rail_span") ?? throw new Exception("Missing param rail_span");
    check(paramLoc.line == spanLine && paramByName == paramLoc,
      'param #p_span and name rail_span resolve to line $spanLine');

    final useLoc = session.sourceLocation("servo") ?? throw new Exception("Missing use servo");
    check(useLoc.kind == "use" && useLoc.line == useServoLine,
      'use alias "servo" resolves to line $useServoLine (got ${useLoc.describe()})');

    // Reverse line lookup
    check(session.blockIdAtLine(1) == null, "top comment in .assembly.hxon has no block ID");
    check(session.blockIdAtLine(spanLine) == "p_span", "param line maps back to #p_span");
    check(session.blockIdAtLine(driveLine) == "c1", "occurrence header line maps back to #c1");
    check(session.blockIdAtLine(driveLine + 2) == "c1", "occurrence body line maps back to #c1");
    check(session.blockIdAtLine(bracketLine + 1) == "c2", "second occurrence body line maps back to #c2");
    check(session.blockIdAtLine(mateLine + 1) == "m1", "mate body line maps back to #m1");

    // Programmatic focus in HxonCodeState
    final codeState = new HxonCodeState();
    check(session.focusBlock("m1", codeState), "focusBlock succeeded for mate #m1");
    check(codeState.focusedBlockId == "m1" && codeState.focusLine == mateLine && codeState.focusRange != null
      && codeState.focusFile == "cell.assembly.hxon" && !codeState.focusImported,
      'HxonCodeState focused mate #m1 at line $mateLine');
    check(HxonCodeState.lineAtOffset(session.source, codeState.focusRange?.anchor ?? 0) == mateLine,
      "assembly focusRange anchor matches mate line");

    check(session.focusBlock("blueprint:c2", codeState), "focusBlock succeeded for blueprint:c2");
    check(codeState.focusedBlockId == "c2" && codeState.focusLine == bracketLine,
      'HxonCodeState focused #c2 at line $bracketLine');
    check(session.source == SAMPLE_ASSEMBLY, "focusBlock does not mutate .assembly.hxon source");
  }

  public static function run():Void {
    TestPaths.fromRepository(() -> {
      testSceneToHxonAndReverseLookup();
      testImportedKitSymbolResolution();
      testDeliveryPanelSourceLinksAndDraftSafety();
      testSiteHxonSourceLinks();
      testMechanicalPartSourceLinks();
      testMechanicalAssemblySourceLinks();
    });
  }

  public static function main():Int {
    run();
    println("AEC source link tests passed");
    return 0;
  }
}
