package materia.cad.ui.tests;

import haxeon.ui.hxon.HxonCodeState;
import materia.cad.ui.HxonDocumentSession;
import std.schema.HxonSourceLinks;

/** Mechanical `.part.hxon` source links: feature, sketch, constraint and parameter lookup, and `HxonCodeState` focus. */
class PartSourceLinkTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("PartSourceLinkTests failed: " + message);
  }

  static function lineOf(source:String, needle:String):Int {
    final idx = source.find(needle);
    check(idx != null, 'Expected "$needle" in fixture source');
    if (idx == null) return -1;
    final prefix = source.slice(source.startIndex(), idx);
    return prefix.split("\n").length;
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

  static function testMechanicalPartSourceLinks():Void {
    final session = HxonDocumentSession.openPart(SAMPLE_PART, "pivot-lug.part.hxon").unwrap();
    defer session.dispose();

    final reachLine = lineOf(SAMPLE_PART, 'param "reach" #p_reach');
    final sketchLine = lineOf(SAMPLE_PART, 'constrained "Outline" #sk_main');
    final distLine = lineOf(SAMPLE_PART, 'distance "Reach" #c_reach');
    final extrudeLine = lineOf(SAMPLE_PART, 'extrude "Body" #ext_body');
    final portLine = lineOf(SAMPLE_PART, 'port "base" #pt_base');

    final parsedDoc = session.parsedDocument ?? throw Exception("Expected parsedDocument for .part.hxon");
    final ids = HxonSourceLinks.allBlockIds(parsedDoc);
    for (expected in ["lug_root", "p_reach", "p_thick", "sk_main", "c_reach", "ext_body", "pt_base"]) {
      check(ids.contains(expected), '.part.hxon allBlockIds includes #$expected');
    }

    // Forward lookup by #id, 2-segment block path, and part:<id> scene key
    final paramLoc = session.sourceLocation("#p_reach") ?? throw Exception("Missing #p_reach");
    check(paramLoc.blockId == "p_reach" && paramLoc.kind == "param" && paramLoc.line == reachLine
      && paramLoc.fileName() == "pivot-lug.part.hxon" && !paramLoc.imported,
      'unexpected #p_reach location: ${paramLoc.describe()}');

    final paramByPath = session.sourceLocation("param.reach") ?? throw Exception("Missing param.reach");
    check(paramByPath == paramLoc, "2-segment path param.reach matches #p_reach location");

    final rootBySceneKey = session.sourceLocation("part:lug_root") ?? throw Exception("Missing part:lug_root");
    check(rootBySceneKey.blockId == "lug_root" && rootBySceneKey.kind == "part",
      'part:lug_root resolved to ${rootBySceneKey.describe()}');

    final sketchLoc = session.sourceLocation("sk_main") ?? throw Exception("Missing #sk_main");
    check(sketchLoc.line == sketchLine && sketchLoc.kind == "constrained", "sketch #sk_main matches exact line");

    final distLoc = session.sourceLocation("c_reach") ?? throw Exception("Missing #c_reach");
    check(distLoc.line == distLine && distLoc.kind == "distance", "constraint #c_reach matches exact line");

    final extrudeLoc = session.sourceLocation("ext_body") ?? throw Exception("Missing #ext_body");
    check(extrudeLoc.line == extrudeLine && extrudeLoc.kind == "extrude", "extrude #ext_body matches exact line");

    // Reverse line lookup
    check(session.blockIdAtLine(1) == null, "top comment in .part.hxon has no block ID");
    check(session.blockIdAtLine(reachLine) == "p_reach", "param line maps back to #p_reach");
    check(session.blockIdAtLine(sketchLine) == "sk_main", "sketch header line maps back to #sk_main");
    check(session.blockIdAtLine(distLine) == "c_reach", "distance constraint line maps back to #c_reach");
    check(session.blockIdAtLine(extrudeLine + 1) == "ext_body", "extrude body line maps back to #ext_body");
    check(session.blockIdAtLine(portLine + 2) == "pt_base", "port body line maps back to #pt_base");

    // Programmatic focus in HxonCodeState
    final codeState = HxonCodeState();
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

  public static function run():Void {
    testMechanicalPartSourceLinks();
  }
}

@:test function partSourceLinks():Void PartSourceLinkTests.run();
