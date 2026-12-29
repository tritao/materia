import materia.cad.modeling.Vector;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.RectTube;
import materia.machine.structural.fem.AssemblyFemExport;

class SheetRouterFemChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw "SR5: " + label;
  }
  static function checks():Void {
    final frame = FrameAssembly();
    frame.point("a", 0, 0, 0);
    frame.point("b", 0, 0, 500);
    frame.member("post", "a", "b", RectTube(100, 80, 4));
    final rows = frame.analysisMembers();
    check(rows.length == 1 && rows[0].end.z == frame.length("post"), "analysis length follows authored stock");
    check(rows[0].reference.y == 1, "vertical stock reference matches CAD orientation");
    rows[0] = {
      name: rows[0].name,
      start: Vector(9, 9, 9),
      end: rows[0].end,
      reference: rows[0].reference,
      profile: rows[0].profile
    };
    rows.pop();
    check(frame.analysisMembers()[0].start.x == 0, "analysis data does not mutate frame coordinates");
    final text = "FILE_NAME('2026-10-20T12:34:56');\nDATA;\nPRODUCT('Product 7','Product 7','');\n";
    final normalized = AssemblyFemExport.stepText(text, "a'b/c");
    check(normalized.contains("1970-01-01T00:00:00"), "STEP timestamps normalize");
    check(normalized.contains("a''b/c"), "STEP product label quotes escape");
    check(AssemblyFemExport.stepText(normalized, "a'b/c") == normalized, "STEP normalization is idempotent");
    var rejected = false;
    try AssemblyFemExport.stepText("no data", "part") catch (_:Exception) rejected = true;
    check(rejected, "truncated STEP rejected");
    MillFemChecks.main();
    println("Sheet router SR5: " + assertions + " exporter/centreline assertions passed");
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--export-only")) {
      SheetRouterFemExport.main();
      return;
    }
    if (std.process.Environment.arguments().contains("--baseline")) {
      SheetRouterAxesTests.main();
      return;
    }
    if (std.process.Environment.arguments().contains("--layout")) {
      SheetRouterGuideChecks.main();
      return;
    }
    if (std.process.Environment.arguments().contains("--name")) {
      MillFemExport.main();
      return;
    }
    if (std.process.Environment.arguments().contains("--y-loads")) {
      SheetRouterFemYLoads.main();
      return;
    }
    checks();
    if (!std.process.Environment.arguments().contains("--checks-only")) SheetRouterFemExport.main();
  }
}
