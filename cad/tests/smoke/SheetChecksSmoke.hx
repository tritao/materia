import materia.cad.sheetmetal.BendAttachment;
import materia.cad.sheetmetal.FlangeDepth;
import materia.cad.sheetmetal.ReliefGeometry;
import materia.cad.sheetmetal.ReliefType;
import materia.cad.sheetmetal.SegmentDistance;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetCheckKind;
import materia.cad.sheetmetal.SheetChecks;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Independent clearance queries and crafted parts exercise every manufacturability finding. */
class SheetChecksSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void {
    check(Math.abs(a - b) < 1e-8, label);
  }
  public static function run():Int {
    checks = 0;
    for (part in [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ]) {
      check(SheetChecks.of(part).findings().length == 0,
        "P1-P5 have no manufacturability findings");
    }
    final shortPart = SheetBuilder(SheetDemoParts.materialA());
    final short = shortPart.sheet;
    final base = shortPart.wall(WallOutline.rectangle(30, 30));
    shortPart.flange(base, 1, 2, Math.PI / 2);
    final shortReport = SheetChecks.of(short);
    check(shortReport.has(ShortFlange), "short flange finding");
    for (finding in shortReport.findings()) {
      if (finding.kind == ShortFlange) {
        check(finding.assumed && finding.code == "sheet.short-flange",
          "placeholder tooling rule is explicitly assumed");
        switch (finding.measure) {
          case DistanceMm(actual, minimum):
            near(actual, 2, "actual flange leg");
            near(minimum, 8.4, "0.7V minimum with default V=8T");
          case _:
            throw "wrong flange measurement";
        }
        check(finding.geometry().length > 0, "finding carries its geometry");
      }
    }
    final tapered = SheetDemoParts.p1();
    final taperedBend = tapered.bends()[0];
    tapered.updateWallMaterial(taperedBend.wallB,
      WallOutline.polygon([Vec2(0, 0), Vec2(2, 0), Vec2(20, 100), Vec2(0, 100)]));
    near(FlangeDepth.minimum(tapered.wall(taperedBend.wallB).outline, taperedBend.edgeB),
      2,
      "minimum tapered leg is not its maximum envelope");
    check(SheetChecks.of(tapered).has(ShortFlange), "short tapered end triggers tooling finding");
    final curved = SheetDemoParts.p1();
    final curvedBend = curved.bends()[0];
    final curvedWall = curved.updateWallMaterial(curvedBend.wallB,
      WallOutline([
        Segment.line(Vec2(0, 0), Vec2(20, 0)),
        Segment.line(Vec2(20, 0), Vec2(20, 32)),
        Segment.arc(Vec2(20, 50), 18, -Math.PI / 2, -Math.PI),
        Segment.line(Vec2(20, 68), Vec2(20, 100)),
        Segment.line(Vec2(20, 100), Vec2(0, 100)),
        Segment.line(Vec2(0, 100), Vec2(0, 0))
      ]));
    near(FlangeDepth.minimum(curvedWall.outline, curvedBend.edgeB), 2, "arc notch minimum uses an analytic extremum");
    check(SheetChecks.of(curved).has(ShortFlange), "arc notch shortens the effective flange");
    final stock = SheetDemoParts.materialA();
    final ringPart = SheetBuilder(stock);
    final ring = ringPart.sheet;
    final ringWalls = [for (_ in 0...4) ringPart.wall(WallOutline.rectangle(10, 3))];
    for (i in 0...4) {
      ringPart.bend(ringWalls[i].id,
        WallEdge(1),
        ringWalls[(i + 1) % 4].id,
        WallEdge(3),
        Math.PI / 2,
        1);
    }
    ring.rip(4);
    final ringReport = SheetChecks.of(ring);
    var freeStrip = false;
    for (finding in ringReport.findings()) {
      if (finding.kind == ShortFlange) {
        switch (finding.measure) {
          case DistanceMm(actual, _):
            if (actual == 0) freeStrip = true;
          case _:
            {}
        }
      }
    }
    check(freeStrip, "ripped strip does not borrow the detached wall's return length");
    final limitedPart = SheetBuilder(SheetMaterial(stock.id, stock.thickness, {
      kFactors: stock.kFactors,
      process: stock.process,
      mechanical: stock.mechanical,
      defaultRadiusRatio: 2,
      minRadiusRatio: 1
    }));
    final limited = limitedPart.sheet;
    final root = limitedPart.wall(WallOutline.rectangle(30, 30));
    limitedPart.flange(root, 1, 20, Math.PI / 2, 1);
    check(SheetChecks.of(limited).has(SmallRadius), "explicit material radius minimum");
    limited.updateBend(limited.bends()[0].id, Math.PI / 2, 1.5);
    check(SheetChecks.of(limited).findings().length == 0, "radius equal to the material minimum is accepted");
    final grainedPart = SheetBuilder(SheetMaterial(stock.id,
      stock.thickness,
      {
        kFactors: stock.kFactors,
        process: stock.process,
        mechanical: stock.mechanical,
        grainAngle: Math.PI / 2
      }));
    final grained = grainedPart.sheet;
    final grainRoot = grainedPart.wall(WallOutline.rectangle(30, 30));
    grainedPart.flange(grainRoot, 1, 20, Math.PI / 2);
    check(SheetChecks.of(grained).has(AlongGrain), "parallel grain finding");
    for (offset in [0.0, 0.001]) {
      final angledPart = SheetBuilder(SheetMaterial(stock.id,
        stock.thickness,
        {
          kFactors: stock.kFactors,
          process: stock.process,
          mechanical: stock.mechanical,
          grainAngle: Math.PI / 2 - Math.PI / 12 - offset
        }));
      final angled = angledPart.sheet;
      final angledRoot = angledPart.wall(WallOutline.rectangle(30, 30));
      angledPart.flange(angledRoot, 1, 20, Math.PI / 2);
      check(SheetChecks.of(angled).has(AlongGrain) == (offset == 0), "15-degree grain boundary is inclusive");
    }
    final drilled = SheetDemoParts.p1();
    drilled.cutHole(1, [Segment.arc(Vec2(55, 50), 1, 0, -2 * Math.PI)]);
    final drilledReport = SheetChecks.of(drilled);
    check(drilledReport.has(CutNearBend), "exact hole clearance finding");
    for (finding in drilledReport.findings()) {
      if (finding.kind == CutNearBend) {
        check(finding.assumed, "hole clearance rule is explicitly assumed");
        switch (finding.measure) {
          case DistanceMm(actual, minimum):
            near(actual, 1.5 + Math.PI / 4 * 1.57, "independent exact hole-edge clearance");
            near(minimum, 4.75, "2.5T plus R");
          case _:
            throw "wrong clearance measurement";
        }
      }
    }
    final notched = SheetCutGeometry.apply(SheetDemoParts.p1(),
      1,
      WallOutline([Segment.arc(Vec2(57.5, -1), 2, 0, 2 * Math.PI)]),
      "end-notch");
    check(SheetChecks.of(notched).has(CutNearBend), "outer cut notch also triggers clearance");
    final far = SheetCutGeometry.apply(SheetDemoParts.p1(),
      1,
      WallOutline([Segment.arc(Vec2(-1, 50), 2, 0, 2 * Math.PI)]),
      "far-notch");
    check(SheetChecks.of(far).findings().length == 0, "far notch is silent");
    final relievedPart = SheetBuilder(stock);
    final relieved = relievedPart.sheet;
    final raw = WallOutline.rectangle(30, 30);
    final reliefRoot = relievedPart.wall(ReliefGeometry.cut(raw, raw.segment(0, 1),
      {type: Rectangular, width: 1, depth: 2}, "relief"));
    var selected = -1;
    final identities = reliefRoot.outline.identities()[0];
    for (i in 0...identities.length) {
      if (identities[i] == "0:1") selected = i;
    }
    if (selected < 0) throw "lost authored attachment";
    relievedPart.flange(reliefRoot, selected, 20, Math.PI / 2);
    check(SheetChecks.of(relieved).findings().length == 0, "explicit relief boundaries are exempt from cut clearance");
    final internal = SheetDemoParts.p1();
    final bend = internal.bends()[0];
    final allowance = internal.bendAllowance(bend);
    internal.updateWallMaterial(bend.wallB,
      WallOutline.polygon([
        Vec2(-allowance, -5),
        Vec2(37.5, -5),
        Vec2(37.5, 100),
        Vec2(0, 100),
        Vec2(0, 0),
        Vec2(-allowance, 0)
      ]));
    check(SheetChecks.of(internal).has(MissingRelief), "fold line terminates inside the developed blank");
    final overlappingPart = SheetBuilder(stock);
    final overlapping = overlappingPart.sheet;
    final overlapRoot = overlappingPart.wall(WallOutline.rectangle(20, 20));
    for (edge in [0, 1]) {
      final side = overlappingPart.flange(overlapRoot, edge, 20, Math.PI / 2);
      overlapping.updateWallMaterial(side.id,
        WallOutline.polygon([Vec2(0, -10), Vec2(20, -10), Vec2(20, 30), Vec2(0, 30)]));
    }
    check(SheetChecks.of(overlapping).has(FlatOverlap), "extended adjacent flanges overlap when developed");
    final line = Segment.line(Vec2(-10, 0), Vec2(10, 0));
    near(SegmentDistance.toLine(Segment.arc(Vec2(0, 5), 2, 0, 2 * Math.PI), line),
      3,
      "circle clearance uses its arc, not its chord");
    near(SegmentDistance.toLine(Segment.arc(Vec2(0, 5), 2, 0, Math.PI), line),
      5,
      "excluded radial minimum falls back to arc endpoints");
    near(SegmentDistance.support(Segment.arc(Vec2(0, 0), 2, 0, 2 * Math.PI), Vec2(0.6, 0.8)),
      2,
      "arbitrary-direction support is exact");
    var refused = false;
    try {
      FlangeDepth.minimum(WallOutline.rectangle(10, 10),
        BendAttachment("missing", Segment.line(Vec2(20, 0), Vec2(20, 10))));
    } catch (error:SheetDiagnosis) {
      refused = error.code == "sheet.flange-depth";
    }
    check(refused, "unmeasurable attachment is diagnosed rather than assigned infinite depth");
    return checks;
  }
  static function main():Void {
    trace("Sheet checks smoke passed (" + run() + " assertions)");
  }
}
