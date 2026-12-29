import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;
import materia.machine.tooling.CastingFillAnalysis;
import materia.machine.tooling.CastingFillGeometry;
import materia.machine.tooling.ToolingBlock;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.FillAnalysis;

class FillGeometryNativeTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-5,
    message + ": " + a + " vs " + b);
  static function settings():FillSourceSettings return {
    sourceFingerprint: "source",
    processFingerprint: "process",
    cores: [],
    densityKgM3: 2400,
    gravityMps2: 9.80665,
    pourRateMm3PerSecond: 100,
    maximumAirEscapeWidthMm: null,
    extraLevels: [1, 3, 5, 9],
    fillObstructions: [],
    panels: [{id: "wall", bottomMm: 2}]
  };
  static function box(x:Float, z:Float, width:Float, height:Float):MoldBox return {
    x: x,
    y: 0,
    z: z,
    width: width,
    depth: 2,
    height: height
  };
  static function source(boxes:Array<MoldBox>):Part
    return PartRecordings.evaluate(b -> b.unionAll([for (box in boxes) b.boxBetween(box.x, box.x + box.width, box.y,
      box.y + box.depth, box.z, box.z + box.height)]));
  /** The washer is against the anchor's head, not clamped against the insert.
   * Its clearance bore is open below; the real head closes its upper end. */
  static function anchorWasherPocket():Void {
    final scope = materia.cad.modeling.Scope();
    final cache = PosedParts();
    defer {
      scope.close();
      cache.close();
    }
    final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12,
      materia.machine.standard.PropertyClass.Steel88);
    final washer = materia.machine.standard.FlatWasher.metric("M3");
    final boltPose = F.translation(0, 0, 8);
    final washerPose = AssemblyFrame(0, 0, 8, 1, 0, 0, 0);
    final bolt = scope.own(cache.posed(screw, boltPose));
    final washerPart = scope.own(cache.posed(washer, washerPose));
    bolt.shape.setThreadedFaces([]);
    final body = scope.own(PartRecordings.evaluate(b -> b.block(20, 20, 14)));
    final resin = scope.own(body.subtractAll([bolt, washerPart]));
    final nearMiss = scope.own(PartRecordings.evaluate(b -> b.cylinderZ(1.49, 7.5, 8)));
    final boundaries:Array<materia.machine.tooling.CastingFillAnalysis.NativeFillPart> = [
      {id: "anchor-A-bolt", sourceIds: ["seat-A", "back-anchor"], part: bolt},
      {id: "anchor-A-washer", sourceIds: ["seat-A", "back-anchor"], part: washerPart},
      {id: "near-miss", part: nearMiss}
    ];
    final s = settings();
    final report = CastingFillAnalysis.analyze("washer-fixture", resin, 14, s, boundaries);
    check(report.trappedPockets.length == 1, "a resin-accessible under-head washer clearance remains a real trap");
    final pocket = report.trappedPockets[0];
    near(pocket.volumeMm3,
      Math.PI * (1.6 * 1.6 - 1.5 * 1.5) * 0.5,
      "trap is the exact M3 washer/shank clearance annulus");
    near(pocket.sealedAtMm, 7.5, "washer mouth seals at its actual lower face");
    near(pocket.proposedVentPoint.z, 8, "screw head is the actual pocket ceiling");
    check(pocket.sourceIds.join(",") == "anchor-A-bolt,anchor-A-washer,back-anchor,seat-A",
      "touching boundary faces name both hardware members, the source anchor and insert; a near miss contributes nothing");
    final geometry = CastingFillGeometry("washer-fixture", resin);
    {
      defer geometry.close();
      final before = geometry.airComponents(7.49);
      check(before.length == 1, "washer bore actually connects to the resin domain before the mouth seals");
      for (part in before) part.close();
      switch pocket.geometry {
        case CadAirAbove(height, key):
          final regions = geometry.airComponents(height);
          final annulus = scope.own(PartRecordings.evaluate(b -> b.subtract(b.cylinderZ(1.6, 7.5, 8),
            b.cylinderZ(1.5, 7.5, 8))));
          var matches = 0;
          for (region in regions) {
            if (CastingFillGeometry.componentKey(region) == key) {
              matches++;
              final missing = scope.own(region.subtract(annulus));
              final extra = scope.own(annulus.subtract(region));
              near(missing.volume() + extra.volume(),
                0,
                "componentKey resolves to exactly the washer annulus by symmetric difference");
            }
            region.close();
          }
          check(matches == 1, "recorded hardware pocket has one exact source region");
        case Rectilinear(_, _):
          throw "Expected native washer pocket";
      }
    }
    boundaries.reverse();
    final reordered = CastingFillAnalysis.analyze("washer-fixture", resin, 14, s, boundaries);
    check(materia.tooling.ToolingCodec.canonical(reordered.trappedPockets)
      == materia.tooling.ToolingCodec.canonical(report.trappedPockets),
      "hardware boundary order cannot change pocket IDs or attribution");
    final flip = AssemblyFrame(0, 0, 14, 1, 0, 0, 0);
    final flippedBolt = scope.own(cache.posed(screw, F.compose(flip, boltPose)));
    flippedBolt.shape.setThreadedFaces([]);
    final flippedWasher = scope.own(cache.posed(washer, F.compose(flip, washerPose)));
    final flipped = scope.own(body.subtractAll([flippedBolt, flippedWasher]));
    final inverted = CastingFillAnalysis.analyze("washer-fixture", flipped, 14, s);
    check(inverted.trappedPockets.length == 1,
      "inverting the real screw vents the washer but exposes its downward-open hex socket");
    near(inverted.trappedPockets[0].volumeMm3,
      Math.sqrt(3) / 2 * screw.spec.socketSize * screw.spec.socketSize * screw.spec.socketDepth,
      "only the actual hex socket traps air after inversion; the annulus is genuinely vented");
  }
  public static function run():Void {
    anchorWasherPocket();
    final distantA = ToolingBlock.placedBox({x: 10000, y: 10000, z: 10000, width: 10, depth: 10, height: 10});
    final distantB = ToolingBlock.placedBox({x: 20000, y: 20000, z: 20000, width: 10, depth: 10, height: 10});
    check(CastingFillGeometry.componentKey(distantA) != CastingFillGeometry.componentKey(distantB),
      "large source coordinates cannot alias through integer-rounded geometry keys");
    distantA.close();
    distantB.close();
    final cells = [box(0, 0, 2, 10), box(2, 0, 2, 2), box(4, 0, 4, 6)];
    final part = source(cells);
    var s = settings();
    final native = CastingFillAnalysis.analyze("side-neck", part, 10, s);
    final exact = FillAnalysis.analyze("side-neck",
      cells,
      [],
      10,
      {
        sourceFingerprint: "source",
        processFingerprint: "process",
        cores: [],
        densityKgM3: 2400,
        gravityMps2: 9.80665,
        pourRateMm3PerSecond: 100,
        maximumAirEscapeWidthMm: null,
        extraLevels: s.extraLevels,
        fillObstructions: [],
        panels: s.panels
      });
    near(native.geometricResinVolumeMm3, 96, "native region has the independent CAD volume");
    near(native.totalMixVolumeMm3, 64, "side-sealed air is excluded from liquid quantity");
    check(native.trappedPockets.length == 1, "native event solids detect the side-sealed pocket");
    near(native.trappedPockets[0].sealedAtMm, 2, "side-neck closes at its exact event plane");
    near(native.trappedPockets[0].volumeMm3, 32, "native limiting trapped volume agrees with the independent box path");
    for (level in exact.levels) {
      final matches = native.levels.filter(row -> Math.abs(row.heightMm - level.heightMm) < 1e-6);
      check(matches.length == 1, "native output retains the requested level");
      near(matches[0].mixVolumeMm3, level.mixVolumeMm3, "native and box liquid curves agree");
      near(matches[0].panelHeads[0].headPa, level.panelHeads[0].headPa, "native and box per-panel heads agree");
    }
    final pocket = native.trappedPockets[0];
    final geometry = CastingFillGeometry("side-neck", part);
    switch pocket.geometry {
      case CadAirAbove(height, key):
        final regions = geometry.airComponents(height);
        final matches = regions.filter(region -> CastingFillGeometry.componentKey(region) == key);
        check(matches.length == 1, "native pocket expression resolves uniquely in the bound source");
        near(matches[0].volume(), pocket.volumeMm3, "resolved expression carries the true pocket geometry");
        for (region in regions) region.close();
      case Rectilinear(_, _):
        throw "Native pocket must not pretend to be an array of boxes";
    }
    final reordered = cells.copy();
    reordered.reverse();
    final permutedSource = source(reordered);
    final permuted = CastingFillAnalysis.analyze("side-neck",
      permutedSource,
      10,
      settings());
    check(materia.tooling.ToolingCodec.canonical(permuted.trappedPockets)
      == materia.tooling.ToolingCodec.canonical(native.trappedPockets),
      "source Boolean member order cannot change pocket identity or geometry references");
    permutedSource.close();
    final baseNarrow = settings();
    final narrow:FillSourceSettings = {
      sourceFingerprint: baseNarrow.sourceFingerprint,
      processFingerprint: baseNarrow.processFingerprint,
      cores: baseNarrow.cores,
      densityKgM3: baseNarrow.densityKgM3,
      gravityMps2: baseNarrow.gravityMps2,
      pourRateMm3PerSecond: baseNarrow.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: 1,
      extraLevels: baseNarrow.extraLevels,
      fillObstructions: baseNarrow.fillObstructions,
      panels: baseNarrow.panels
    };
    final baseWide = settings();
    final wide:FillSourceSettings = {
      sourceFingerprint: baseWide.sourceFingerprint,
      processFingerprint: baseWide.processFingerprint,
      cores: baseWide.cores,
      densityKgM3: baseWide.densityKgM3,
      gravityMps2: baseWide.gravityMps2,
      pourRateMm3PerSecond: baseWide.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: 3,
      extraLevels: baseWide.extraLevels,
      fillObstructions: baseWide.fillObstructions,
      panels: baseWide.panels
    };
    check(CastingFillAnalysis.analyze("side-neck",
      part, 10, narrow).validation.count(row -> row.rule == "process.fill.air-escape-width"
      && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) == 1,
      "native ceiling width screen rejects a wider roof");
    check(CastingFillAnalysis.analyze("side-neck",
      part, 10, wide).validation.count(row -> row.rule == "process.fill.air-escape-width"
      && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
      "native ceiling width screen accepts the declared conservative bound");
    final baseDense = settings();
    final dense:FillSourceSettings = {
      sourceFingerprint: baseDense.sourceFingerprint,
      processFingerprint: baseDense.processFingerprint,
      cores: baseDense.cores,
      densityKgM3: baseDense.densityKgM3,
      gravityMps2: baseDense.gravityMps2,
      pourRateMm3PerSecond: baseDense.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: baseDense.maximumAirEscapeWidthMm,
      extraLevels: [for (index in 0...21) index / 2.0],
      fillObstructions: baseDense.fillObstructions,
      panels: baseDense.panels
    };
    final denseReport = CastingFillAnalysis.analyze("side-neck", part, 10, dense);
    check(materia.tooling.ToolingCodec.canonical(denseReport.trappedPockets)
      == materia.tooling.ToolingCodec.canonical(native.trappedPockets),
      "additional output levels cannot change exact pocket detection or geometry identity");
    for (level in denseReport.levels) {
      final h = level.heightMm;
      final expected = 4 * Math.min(h, 10) + 4 * Math.min(h, 2) + 8 * Math.min(h, 6) - 8 * Math.max(0,
        Math.min(h, 6) - 2);
      near(level.mixVolumeMm3, expected, "dense native liquid curve excludes only the sealed air region");
    }
    geometry.close();
    part.close();
    final pose = materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, -1, 0, 1, 0]);
    final slope = PartRecordings.evaluate(b -> b.placeFrame(b.extrude(b.polygon([
      Vector(0, 0),
      Vector(40, 0),
      Vector(40, 20),
      Vector(10, 40),
      Vector(0, 40)
    ]), 30), pose));
    final baseSlopeSettings = settings();
    s = {
      sourceFingerprint: baseSlopeSettings.sourceFingerprint,
      processFingerprint: baseSlopeSettings.processFingerprint,
      cores: baseSlopeSettings.cores,
      densityKgM3: baseSlopeSettings.densityKgM3,
      gravityMps2: baseSlopeSettings.gravityMps2,
      pourRateMm3PerSecond: baseSlopeSettings.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: baseSlopeSettings.maximumAirEscapeWidthMm,
      extraLevels: [0, 10, 20, 30, 40],
      fillObstructions: baseSlopeSettings.fillObstructions,
      panels: baseSlopeSettings.panels
    };
    final sloped = CastingFillAnalysis.analyze("sloped-ceiling", slope, 40, s);
    near(sloped.geometricResinVolumeMm3, 39000, "sloped fill agrees with actual CAD volume");
    near(sloped.openFillAreaMm2, 300, "sloped fill has the true top footprint");
    check(sloped.trappedPockets.length == 0, "sloped ceiling stays connected to its upper opening");
    for (level in sloped.levels) {
      final h = level.heightMm;
      final expected = h <= 20 ? h * 1200 : 24000 + 30 * (40 * (h - 20) - 0.75 * (h - 20) * (h - 20));
      near(level.mixVolumeMm3, expected, "full sloped fill report agrees with analytic level integral");
    }
    final cover = ToolingBlock.placedBox({x: 0, y: -30, z: 45, width: 5, depth: 30, height: 2});
    final partial = CastingFillAnalysis.analyze("sloped-ceiling", slope, 40, s, [], [{id: "cover", part: cover}]);
    near(partial.openFillAreaMm2, 150, "tooling above the fill plane blocks its exact projection");
    final fullCover = ToolingBlock.placedBox({x: 0, y: -30, z: 45, width: 10, depth: 30, height: 2});
    var message = "";
    try CastingFillAnalysis.analyze("sloped-ceiling",
      slope, 40, s, [], [{id: "cover", part: fullCover}]) catch (error:Exception) message = '$error';
    check(message.contains("Fill face has zero open area"),
      "overhead tooling that closes the last opening is rejected");
    fullCover.close();
    cover.close();
    slope.close();
    println('FillGeometryNativeTests: $assertions assertions passed');
  }
}
