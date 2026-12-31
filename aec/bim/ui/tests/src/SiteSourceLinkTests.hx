package materia.bim.ui.tests;

import materia.building.delivery.AecBuildingDefaults;
import haxeon.ui.hxon.HxonCodeState;
import materia.building.SiteDocument;
import materia.project.scene.RepositoryFiles;
import std.document.Document;
import std.fs.Files;
import std.schema.HxonSourceLinks;

/** Site HXON source links: `#id` lookup, `allBlockIds`, reverse lookup and focus. */
class SiteSourceLinkTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("SiteSourceLinkTests failed: " + message);
  }

  static function lineOf(source:String, needle:String):Int {
    final idx = source.find(needle);
    check(idx != null, 'Expected "$needle" in fixture source');
    if (idx == null) return -1;
    final prefix = source.slice(source.startIndex(), idx);
    return prefix.split("\n").length;
  }

  static function testSiteHxonSourceLinks():Void {
    final sitePath = RepositoryFiles.resolve("aec/building/examples/plot-two-houses-warehouse.hxon");
    final loadedSite = SiteDocument.load(sitePath, AecBuildingDefaults.domains()).unwrap();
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
      ?? throw Exception("Missing sourceLocation for #house-2");
    check(house2Loc.blockId == "house-2" && house2Loc.kind == "building" && house2Loc.line == house2Line
      && !house2Loc.imported && house2Loc.fileName() == "plot-two-houses-warehouse.hxon",
      'unexpected #house-2 location: ${house2Loc.describe()}');

    final warehouseLoc = HxonSourceLinks.sourceLocation(siteDoc, "#warehouse-1", sitePath)
      ?? throw Exception("Missing sourceLocation for #warehouse-1");
    check(warehouseLoc.blockId == "warehouse-1" && warehouseLoc.line == warehouseLine,
      'expected #warehouse-1 at line $warehouseLine, got ${warehouseLoc.describe()}');

    final padFromDoc = HxonSourceLinks.sourceLocation(siteDoc, "pad-wh", sitePath)
      ?? throw Exception("Missing sourceLocation for #pad-wh");
    final padFromText = HxonSourceLinks.sourceLocationInText(siteSource, "pad-wh", sitePath)
      ?? throw Exception("Missing sourceLocationInText for #pad-wh");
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
      ?? throw Exception("Expected tolerant fallback for #draft_shed");
    check(draftLoc.blockId == "draft_shed" && draftLoc.line == lineOf(brokenDraft, "#draft_shed"),
      'tolerant sourceLocationInText found #draft_shed (${draftLoc.describe()})');
    check(HxonSourceLinks.blockIdAtLineInText(brokenDraft, draftLoc.line + 1) == "draft_shed",
      "tolerant blockIdAtLineInText resolves unclosed #draft_shed body line");

    // Focus a Site block inside HxonCodeState via shared HxonSourceLinks.focusLocation
    final codeState = HxonCodeState();
    check(codeState.focusLocation(siteSource, warehouseLoc),
      "focusLocation succeeded for Site #warehouse-1");
    check(codeState.focusedBlockId == "warehouse-1" && codeState.focusLine == warehouseLine
      && codeState.focusRange != null && !codeState.focusImported,
      'HxonCodeState focused Site #warehouse-1 at line $warehouseLine');
  }

  public static function run():Void {
    testSiteHxonSourceLinks();
  }
}

@:test function siteSourceLinks():Void SiteSourceLinkTests.run();
