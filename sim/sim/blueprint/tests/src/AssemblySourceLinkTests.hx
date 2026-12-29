import haxeon.ui.hxon.HxonCodeState;
import materia.machine.blueprints.ServoBlueprint;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.schema.HxonSourceLinks;

/** Mechanical `.assembly.hxon` source links: occurrence, mate and parameter lookup, and `HxonCodeState` focus. */
class AssemblySourceLinkTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("AssemblySourceLinkTests failed: " + message);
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

  static function testMechanicalAssemblySourceLinks():Void {
    final registry = BlueprintAssemblySession.discoverRegistry([ServoBlueprint.descriptor()], null,
      ["parts/pivot-lug" => SAMPLE_PART]).unwrap();
    final session = BlueprintAssemblySession();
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
    final c1Loc = session.sourceLocation("c1") ?? throw Exception("Missing #c1");
    check(c1Loc.blockId == "c1" && c1Loc.kind == "component" && c1Loc.line == driveLine
      && c1Loc.fileName() == "cell.assembly.hxon" && !c1Loc.imported,
      'unexpected #c1 location: ${c1Loc.describe()}');

    final c1ByScene = session.sourceLocation("blueprint:c1") ?? throw Exception("Missing blueprint:c1");
    check(c1ByScene == c1Loc, "blueprint:c1 scene key matches #c1 location");

    final c1ByPort = session.sourceLocation("c1.flange") ?? throw Exception("Missing c1.flange");
    check(c1ByPort == c1Loc, "port ref c1.flange resolves to #c1 location");

    final mateLoc = session.sourceLocation("#m1") ?? throw Exception("Missing #m1");
    check(mateLoc.blockId == "m1" && mateLoc.kind == "mate" && mateLoc.line == mateLine,
      'expected #m1 at line $mateLine, got ${mateLoc.describe()}');

    final paramLoc = session.sourceLocation("p_span") ?? throw Exception("Missing #p_span");
    final paramByName = session.sourceLocation("rail_span") ?? throw Exception("Missing param rail_span");
    check(paramLoc.line == spanLine && paramByName == paramLoc,
      'param #p_span and name rail_span resolve to line $spanLine');

    final useLoc = session.sourceLocation("servo") ?? throw Exception("Missing use servo");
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
    final codeState = HxonCodeState();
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
    testMechanicalAssemblySourceLinks();
  }
}
