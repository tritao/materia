import materia.motion.robot.PlanCheck;
import materia.toolpath.router.RouterCut;
class SheetRouterCuttingChecks {
  static function check(v:Bool, s:String) {
    if (!v) throw s;
  }
  static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    final c = SheetRouterCutting.cut("plywood-birch", 6, 6);
    check(Math.abs(c.feedMPerMinute - 5.4) < 1e-9, "18krpm * 2 * 0.15 = 5.4 m/min");
    check(Math.abs(c.powerW - 388.8) < 1e-6, "specific energy * removal rate");
    final acrylic = SheetRouterCutting.cut("acrylic", 18, 6, 0.01);
    check(acrylic.meltingRisk, "acrylic under-chip melting risk");
    final overload = RouterCut.evaluate({
      operation: "deep acrylic slot",
      bit: SheetRouterCutting.bit(),
      rpm: 18000,
      chipMm: 0.18,
      minChipMm: 0.05,
      maxChipMm: 0.18,
      energyJPerMm3: 0.30,
      depthMm: 25,
      widthMm: 6,
      maxFeedMPerMinute: 20,
      maxRpm: 24000
    });
    var refused = false;
    try PlanCheck.spindle(overload.operation,
      overload.powerW,
      overload.torqueNm,
      4500,
      6000 / (24000 * 2 * Math.PI / 60)) catch (e:Exception) {
      refused = '$e'.contains("deep acrylic slot");
    }
    check(refused, "named spindle overload refused");
    final clamped = RouterCut.evaluate({
      operation: "clamped",
      bit: SheetRouterCutting.bit(),
      rpm: 30000,
      chipMm: 0.25,
      minChipMm: 0.08,
      maxChipMm: 0.25,
      energyJPerMm3: 0.12,
      depthMm: 18,
      widthMm: 6,
      maxFeedMPerMinute: 4,
      maxRpm: 24000
    });
    check(clamped.rpm == 24000 && clamped.feedMPerMinute == 4, "rpm/feed machine clamps");
    var tooHeavy = false;
    try SheetRouterCutting.cut("acrylic", 18, 6) catch (e:Exception) {
      tooHeavy = '$e'.contains("acrylic profile");
    }
    check(tooHeavy, "full-depth acrylic rejected by process force limit");
    final output = materia.project.CanonicalJson.write({
      checks: 6,
      cut: c,
      forceEnvelopeN: SheetRouterCutting.forceEnvelopeN(),
      acrylic: acrylic
    });
    if (args.length > 0) std.fs.Files.writeText(args[0], output + "\n").unwrap();
    println(output);
  }
}
