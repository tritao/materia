package deliverykit;

import bimkit.core.Site;
import std.text.Numbers;

/** Summary and problem report for a multi-building Site. */
class SiteCheck {
  public final site:Site;
  public final problems:Array<String> = [];
  public final buildingCount:Int;
  public final totalFootprintM2:Float;
  public final totalFloorAreaM2:Float;
  public final plotAreaM2:Null<Float>;
  public final buildableAreaM2:Null<Float>;
  public final coveragePercent:Null<Float>;
  public final floorAreaRatio:Null<Float>;
  public final excavationM3:Float;
  public final fillM3:Float;
  public final netBalanceM3:Float;

  final lines:Array<String> = [];

  public static function read(site:Site):SiteCheck return new SiteCheck(site);

  function new(site:Site) {
    this.site = site;
    buildingCount = site.buildings.length;
    totalFootprintM2 = site.totalFootprintAreaM2();
    totalFloorAreaM2 = site.totalFloorAreaM2();
    plotAreaM2 = site.plotAreaM2();
    buildableAreaM2 = site.buildableAreaM2();
    final ratio = site.siteCoverageRatio();
    coveragePercent = ratio == null ? null : ratio * 100.0;
    floorAreaRatio = site.floorAreaRatio();

    final work = site.earthworks;
    if (work == null) {
      excavationM3 = 0.0;
      fillM3 = 0.0;
      netBalanceM3 = 0.0;
    } else {
      final stages = work.stages;
      excavationM3 = stages == null ? work.cutM3 : stages.excavationM3;
      fillM3 = stages == null ? work.fillM3 : stages.placedM3();
      netBalanceM3 = work.balanceM3();
    }

    summariseBuildings();
    summariseBenchmarks();
    summariseSetbacks();
    summariseConflicts();
    summariseEarthworks();
    summariseDrainage();
  }

  function summariseBuildings():Void {
    section("Site", '${site.label} (#${site.id})');
    section("Buildings",
      '$buildingCount placed · footprint ${m2(totalFootprintM2)} · floor area ${m2(totalFloorAreaM2)}');
    final plot = plotAreaM2;
    if (plot != null) {
      final buildable = buildableAreaM2 ?? plot;
      final cov = coveragePercent ?? 0.0;
      final far = floorAreaRatio ?? 0.0;
      section("Plot",
        '${m2(plot)} (buildable ${m2(buildable)}) · coverage ${Numbers.fixed(cov, 1)}% · FAR ${Numbers.fixed(far, 2)}');
    }
    for (placed in site.buildings) {
      final rot = placed.rotationDeg == 0 ? "" : ', rot ${Numbers.fixed(placed.rotationDeg, 1)}°';
      lines.push('  ${placed.displayLabel()} (#${placed.id}): ${m2(placed.footprintAreaM2())} footprint, '
        + '${m2(placed.building.areaM2())} floor, at (${metres(placed.x)}, ${metres(placed.y)}, z=${metres(placed.elevation)})$rot');
    }
  }

  function summariseBenchmarks():Void {
    if (site.benchmarks.length == 0) return;
    var ok = 0;
    for (bm in site.benchmarks) if (site.benchmarkResidualMm(bm) != null) ok++;
    section("Benchmarks", '$ok of ${site.benchmarks.length} on surveyed terrain');
    for (bm in site.benchmarks) {
      final residual = site.benchmarkResidualMm(bm);
      if (residual == null) problem('Benchmark ${bm.label} (#${bm.id}) lies outside surveyed terrain');
      else lines.push('  ok  ${bm.label} (#${bm.id}): residual ${signedMm(residual)}');
    }
  }

  function summariseSetbacks():Void {
    if (site.parcel == null) {
      section("Setbacks", "no parcel defined");
      return;
    }
    final checks = site.setbackChecks;
    final passed = checks.filter(c -> c.compliant()).length;
    section("Setbacks", '$passed of ${checks.length} compliant');
    for (c in checks) {
      if (c.compliant()) {
        lines.push('  ok  ${c.label} (#${c.buildingId}): min setback margin +${distance(c.minSetbackMarginMm)} '
          + '(boundary ${distance(c.minBoundaryClearanceMm)})');
      } else {
        final reason = !c.insideBoundary ? "outside property boundary" : "violates setback";
        problem('${c.label} (#${c.buildingId}) $reason (min margin ${signedDistance(c.minSetbackMarginMm)})');
      }
    }
  }

  function summariseConflicts():Void {
    if (site.buildings.length < 2) {
      section("Conflicts", "n/a (single building)");
      return;
    }
    final pairs = site.buildingConflicts;
    final bad = pairs.filter(c -> c.hasConflict()).length;
    section("Conflicts", bad == 0 ? "none" : '$bad of ${pairs.length} pairs');
    for (pair in pairs) {
      if (pair.hasConflict()) {
        final detail = pair.overlaps ? "footprints overlap" : pair.foundationOverlaps
          ? 'foundations overlap (wall separation ${distance(pair.separationMm)})'
          : 'separation ${distance(pair.separationMm)} < required ${distance(pair.requiredSeparationMm)}';
        problem('${pair.labelA} (#${pair.buildingA}) and ${pair.labelB} (#${pair.buildingB}): $detail');
      } else {
        lines.push('  ok  ${pair.labelA} <-> ${pair.labelB}: clear (${distance(pair.separationMm)})');
      }
    }
  }

  function summariseEarthworks():Void {
    final work = site.earthworks;
    if (work == null) {
      section("Earthworks", "none");
      return;
    }
    section("Earthworks",
      'excavation ${m3(excavationM3)} · fill ${m3(fillM3)} · net ${signedM3(netBalanceM3)}');
    final stages = work.stages;
    if (stages != null) {
      final channels = work.channelM3 > 0 ? ', channels ${m3(work.channelM3)}' : "";
      lines.push('  grading cut ${m3(stages.gradingCutM3)}, foundation excavation +${m3(stages.extraCutM3())}, '
        + 'buried concrete ${m3(stages.foundationM3)}, backfill ${m3(stages.backfillM3)}$channels');
    }
    if (work.outsideM2 > 1e-4)
      problem('Foundation excavation extends ${m2(work.outsideM2)} outside surveyed terrain');
    if (work.platformOutsideM2 > 1e-4)
      problem('Grading platforms extend ${m2(work.platformOutsideM2)} outside surveyed terrain');
  }

  function summariseDrainage():Void {
    final flow = site.drainage;
    if (flow == null) {
      section("Drainage", "not configured");
      return;
    }
    final issues = site.drainageIssues;
    final ch = flow.channelM > 0 ? ' · ${Numbers.fixed(flow.channelM, 1)} m channels' : "";
    final issueSummary = switch issues.length {
      case 0: "no issues";
      case 1: "1 issue";
      case n: '$n issues';
    };
    section("Drainage", '${site.downpipes.length} downpipes routed · $issueSummary$ch');
    for (issue in issues) problem('Drainage (${issue.kind}): ${issue.message}');
  }

  function section(name:String, result:String):Void lines.push('$name: $result');

  function problem(text:String):Void {
    problems.push(text);
    lines.push("  PROBLEM: " + text);
  }

  static function m2(value:Float):String return '${Numbers.fixed(value, 1)} m²';
  static function m3(value:Float):String return '${Numbers.fixed(value, 1)} m³';
  static function signedM3(value:Float):String return (value < 0 ? "-" : "+") + m3(Math.abs(value));
  static function metres(mm:Float):String return '${Numbers.fixed(mm / 1000.0, 2)} m';
  static function distance(mm:Float):String
    return Math.abs(mm) >= 1000.0 ? '${Numbers.fixed(mm / 1000.0, 2)} m' : '${Math.round(mm)} mm';
  static function signedDistance(mm:Float):String return (mm < 0 ? "-" : "+") + distance(Math.abs(mm));
  static function signedMm(mm:Float):String return (mm < 0 ? "-" : "+") + '${Math.round(Math.abs(mm))} mm';

  public function report():String {
    final end = switch problems.length {
      case 0: "No problems found.";
      case 1: "1 problem.";
      case n: '$n problems.';
    };
    return lines.concat([end]).join("\n");
  }
}
