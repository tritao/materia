import materia.fabrication.testing.SpecFixtures;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.CastingProcessAnalysis;
import materia.tooling.process.CastingProcessSpec;
import materia.tooling.process.CastingProcessSpec.ProcessSpecs;
import materia.tooling.process.FillAnalysis;

private typedef SpecPatch = {
  var ?recipeFingerprint:String;
  var ?pourRateMm3PerSecond:Float;
  var ?mixComposition:materia.tooling.process.PourPlanning.MixComposition;
  var ?mixer:materia.tooling.process.PourPlanning.PourMixerSpec;
  var ?clearMixer:Bool;
  var ?castability:CastabilityLimits;
  var ?compound:CompoundDatasheet;
}

class ProcessTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function near(actual:Null<Float>, expected:Float, tolerance:Float,
      label:String):Void check(actual != null && Math.abs(actual - expected) <= tolerance,
    label + ": " + actual + " vs " + expected);

  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }

  static function box(x:Float, z:Float, width:Float, height:Float):MoldBox return {
    x: x,
    y: 0,
    z: z,
    width: width,
    depth: 2,
    height: height
  };

  static function withSpec(s:CastingProcessSpec, patch:SpecPatch):CastingProcessSpec return {
    id: s.id,
    revision: s.revision,
    recipeFingerprint: patch.recipeFingerprint ?? s.recipeFingerprint,
    pourRateMm3PerSecond: patch.pourRateMm3PerSecond ?? s.pourRateMm3PerSecond,
    maximumAirEscapeWidthMm: s.maximumAirEscapeWidthMm,
    mixComposition: patch.mixComposition ?? s.mixComposition,
    mixer: patch.clearMixer == true ? null : (patch.mixer ?? s.mixer),
    castability: patch.castability ?? s.castability,
    compound: patch.compound ?? s.compound
  };
  static function withCastability(c:CastabilityLimits,
      evidence:Array<String>):CastabilityLimits return {
        maximumAggregateSizeMm: c.maximumAggregateSizeMm,
        minimumPassageAggregateRatio: c.minimumPassageAggregateRatio,
        minimumWallAggregateRatio: c.minimumWallAggregateRatio,
        steelAggregateMarginMm: c.steelAggregateMarginMm,
        steelSpacingAggregateRatio: c.steelSpacingAggregateRatio,
        evidence: evidence
      };
  static function withCompound(c:CompoundDatasheet, ?reference:materia.casting.CastingInput.CastingTextInput,
      ?thickness:CompoundThicknessLimit,
      ?maximumMassPerLiftKg:materia.casting.CastingInput):CompoundDatasheet return {
        reference: reference ?? c.reference,
        thickness: thickness ?? c.thickness,
        maximumMassPerLiftKg: maximumMassPerLiftKg ?? c.maximumMassPerLiftKg
      };
  static function withMixRef(m:materia.tooling.process.PourPlanning.MixComposition,
      compoundReference:String):materia.tooling.process.PourPlanning.MixComposition return {
        reference: m.reference,
        compoundReference: compoundReference,
        ingredients: m.ingredients
      };

  /** Independent dense-height reference: explicit face graph, no event-plane
   * solver or BoxAlgebra.groups. Its first sampled trapped volume approaches
   * the analytic right-hand limit as the height step shrinks.
   */
  static function sampledTraps(region:Array<MoldBox>, step:Float):Float {
    final prior:Array<Array<Int>> = [];
    var total = 0.0;
    var index = 0;
    while ((index + 0.37) * step < 10) {
      final height = (index + 0.37) * step;
      final cells:Array<{id:Int, box:MoldBox}> = [];
      for (i in 0...region.length) {
        final b = region[i];
        final z = Math.max(height, b.z);
        final top = b.z + b.height;
        if (top > z) cells.push({id: i, box: {x: b.x, y: b.y, z: z, width: b.width, depth: b.depth, height: top - z}});
      }
      while (cells.length > 0) {
        final first = cells.shift();
        if (first == null) throw "Cannot group a missing sampled cell";
        final group = [first];
        var cursor = 0;
        while (cursor < group.length) {
          final a = group[cursor++].box;
          var j = cells.length - 1;
          while (j >= 0) {
            final b = cells[j].box;
            final overlap = [
              Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x),
              Math.min(a.y + a.depth, b.y + b.depth) - Math.max(a.y, b.y),
              Math.min(a.z + a.height, b.z + b.height) - Math.max(a.z, b.z)
            ];
            if (!overlap.any(v -> v < -1e-8)
              && overlap.count(v -> v > 1e-8) >= 2) {
              group.push(cells.splice(j,
                1)[0]);
            }
            j--;
          }
        }
        if (group.any(v -> v.box.z + v.box.height >= 10 - 1e-8)) continue;
        var known = false;
        for (old in prior) {
          for (cell in group) {
            if (old.contains(cell.id)) known = true;
          }
        }
        if (!known) {
          prior.push([for (cell in group) cell.id]);
          for (cell in group) total += cell.box.width * cell.box.depth * cell.box.height;
        }
      }
      index++;
    }
    return total;
  }

  public static function run(p:CastingMoldPlan):Void {
    final airRecord =
      ToolingCodec.canonical(materia.tooling.process.FillAnalysis.FillPocketGeometry.CadAirAbove(2,
      "region-example"));
    check(airRecord.contains("cad-air-above") && !airRecord.contains("boxes"),
      "native air references never masquerade as box regions");
    rejects(() -> ToolingCodec.canonical(materia.tooling.process.FillAnalysis.FillPocketGeometry.CadAirAbove(Math.NaN,
      "region-example")),
      "Invalid CAD air-region height");
    rejects(() -> ToolingCodec.canonical(materia.tooling.process.FillAnalysis.FillPocketGeometry.CadAirAbove(2,
      "region invalid")),
      "Invalid tooling identifier");
    rejects(() -> ToolingCodec.canonical(materia.tooling
      .process.FillAnalysis.FillOpeningGeometry.CadOpening(Math.POSITIVE_INFINITY,
      [])),
      "Invalid CAD opening height");
    rejects(() -> ToolingCodec.canonical(materia.tooling.process.FillAnalysis.FillOpeningGeometry.CadOpening(2,
      ["cover", "cover"])),
      "Duplicate CAD opening blocker ID");

    final region = [box(0, 0, 2, 10), box(2, 0, 2, 2), box(4, 0, 4, 6)];
    final boundaries = [{id: "ceiling-feature", box: box(4, 6, 4, 4)}];
    final cores = [{id: "foam", geometry: materia.tooling.casting.MoldRegions.box(box(10, 1, 2, 3))}];
    function fill(cells:Array<MoldBox>, ?extra:Array<Float>):FillReport return FillAnalysis.analyze("body",
      cells,
      boundaries,
      10,
      {
        sourceFingerprint: "source",
        processFingerprint: "process",
        cores: cores,
        densityKgM3: 2400,
        gravityMps2: 10,
        pourRateMm3PerSecond: 2,
        maximumAirEscapeWidthMm: null,
        extraLevels: extra
      });
    final trapped = fill(region);
    check(trapped.trappedPockets.length == 1, "downward-ceiling pocket caught");
    final pocket = trapped.trappedPockets[0];
    near(pocket.sealedAtMm, 2, 1e-10, "exact neck closure event");
    near(pocket.volumeMm3, 32, 1e-10, "analytic trapped pocket volume");
    near(pocket.proposedVentPoint.z, 6, 1e-10, "vent proposal at ceiling");
    check(pocket.sourceIds.contains("ceiling-feature"), "pocket has source feature ownership");
    check(trapped.validation.count(r -> r.status == "fail") == 1, "trapped pocket blocks readiness");
    final dense = fill(region, [for (i in 0...1001) i / 100.0]);
    for (level in dense.levels) {
      final h = level.heightMm;
      final analytic = 4 * Math.min(h,
        10) + 4 * Math.min(h, 2) + 8 * Math.min(h, 6) - 8 * Math.max(0, Math.min(h, 6) - 2);
      near(level.mixVolumeMm3, analytic, 1e-9, "dense level curve excludes air above its side-neck seal");
    }
    near(trapped.totalMixVolumeMm3, 64, 1e-9, "trapped air is excluded from final mix quantity");
    near(trapped.geometricResinVolumeMm3, 96, 1e-9, "geometric cavity volume remains separately available");
    final multiple = fill(region.concat([box(-6, 0, 4, 8), box(-2, 0, 2, 3)]));
    check(multiple.trappedPockets.length == 2, "two independently side-sealed pockets");
    near(multiple.trappedPockets[0].volumeMm3 + multiple.trappedPockets[1].volumeMm3,
      72,
      1e-9,
      "multiple pocket volumes counted once");
    final nested = fill(region.concat([box(8, 0, 2, 8)]));
    check(nested.trappedPockets.length == 1 && switch nested.trappedPockets[0].geometry {
      case Rectilinear(_, faces):
        faces.length >= 2;
      default:
        false;
    }, "one trapped component retains nested ceiling levels");
    near(nested.trappedPockets[0].volumeMm3, 56, 1e-9, "nested ceiling limiting volume");
    near(sampledTraps(region, 0.01), 32, 0.1, "dense independent face graph approaches side-neck limiting volume");
    near(sampledTraps(region.concat([box(-6, 0, 4, 8), box(-2, 0, 2, 3)]), 0.01),
      72,
      0.1,
      "dense independent graph agrees on multiple pockets");
    near(sampledTraps(region.concat([box(8, 0, 2, 8)]), 0.01),
      56,
      0.1,
      "dense independent graph agrees on nested ceilings");
    final twoTops = [box(0, 0, 2, 10), box(2, 0, 2, 2), box(4, 0, 2, 10)];
    final covered = FillAnalysis.analyze("body",
      twoTops,
      [],
      10,
      {
        sourceFingerprint: "s",
        processFingerprint: "p",
        densityKgM3: 2400,
        gravityMps2: 10,
        pourRateMm3PerSecond: null,
        maximumAirEscapeWidthMm: null,
        extraLevels: [5],
        fillObstructions: [box(4, 0, 2, 1)],
        panels: [{id: "low-wall", bottomMm: 0}, {id: "high-wall", bottomMm: 4}]
      });
    near(covered.openFillAreaMm2, 4, 1e-9, "bridge footprint is subtracted from open fill area");
    check(covered.trappedPockets.length == 1, "tool-covered top cannot vent an isolated pocket");
    near(covered.trappedPockets[0].sealedAtMm, 2, 1e-9, "covered top seals at side neck");
    final halfway = covered.levels.filter(v -> v.heightMm == 5)[0];
    near(halfway.panelHeads.filter(v -> v.id == "low-wall")[0].headPa, 120, 1e-9, "per-level low panel head");
    near(halfway.panelHeads.filter(v -> v.id == "high-wall")[0].headPa, 24, 1e-9, "per-level elevated panel head");
    rejects(() -> FillAnalysis.analyze("body", twoTops, [], 10, {
      sourceFingerprint: "s",
      processFingerprint: "p",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: null,
      fillObstructions: [box(0, 0, 6, 1)]
    }),
      "Fill face has zero open area");
    region.reverse();
    check(ToolingCodec.canonical(fill(region)) == ToolingCodec.canonical(trapped), "fill independent of member order");
    final vented = region.concat([box(6, 6, 2, 4)]);
    final ventedReport = fill(vented);
    check(ventedReport.trappedPockets.length == 0, "real open vent path clears trapped pocket");
    check(ventedReport.validation.count(r -> r.rule == "process.fill.connected-air" && r.status == "pass") == 1,
      "vented geometry passes topology");
    check(trapped.validation.count(r -> r.rule == "process.fill.air-escape-width" && r.status == "pending")
      == 1,
      "unknown ceiling width stays pending");
    final widthFail = FillAnalysis.analyze("body", region, boundaries, 10, {
      sourceFingerprint: "s",
      processFingerprint: "p",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: 1
    });
    check(widthFail.validation.count(r -> r.rule == "process.fill.air-escape-width" && r.status == "fail") == 1,
      "wide ceiling fails declared limit");
    final widthPass = FillAnalysis.analyze("body", region, boundaries, 10, {
      sourceFingerprint: "s",
      processFingerprint: "p",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: 100
    });
    check(widthPass.validation.count(r -> r.rule == "process.fill.air-escape-width" && r.status == "pass") == 1,
      "ceiling passes declared large limit");
    for (level in trapped.levels) {
      near(level.mixMassKg, level.mixVolumeMm3 * 2400e-9, 1e-12, "level mass units");
      near(level.timeSeconds, level.mixVolumeMm3 / 2, 1e-10, "declared pour-rate time");
    }
    final atSubmersion = trapped.levels.filter(r -> r.heightMm == 4)[0];
    final finalLevel = trapped.levels[trapped.levels.length - 1];
    near(atSubmersion.cores[0].grossUpliftN, 12 * 2400 * 10e-9, 1e-12, "gross uplift units");
    near(atSubmersion.cores[0].grossUpliftN, finalLevel.cores[0].grossUpliftN, 1e-12, "uplift peaks at submersion");
    near(finalLevel.maximumHeadPa, 240, 1e-10, "final liquid head pressure");
    rejects(() -> fill(region, [11]), "Invalid extra fill height");
    rejects(() -> FillAnalysis.analyze("body", region, boundaries, 5, {
      sourceFingerprint: "s",
      processFingerprint: "p",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: null
    }),
      "insufficient fill height");
    final edgeOnly:Array<MoldBox> = [box(0, 0, 2, 10), {x: 2, y: 2, z: 0, width: 2, depth: 2, height: 6}];
    check(fill(edgeOnly).trappedPockets.length == 1, "edge-only contact cannot vent an air region");
    final ceilingFragments:Array<MoldBox> = [
      {x: 0, y: 0, z: 0, width: 1, depth: 4, height: 10},
      {x: 1, y: 0, z: 0, width: 1, depth: 4, height: 6},
      {x: 2, y: 0, z: 0, width: 1, depth: 4, height: 6},
      {x: 3, y: 0, z: 0, width: 1, depth: 4, height: 6}
    ];
    final combinedCeiling = FillAnalysis.analyze("body", ceilingFragments, [], 10, {
      sourceFingerprint: "s",
      processFingerprint: "p",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: 2.5
    });
    check(combinedCeiling.validation.count(v -> v.rule == "process.fill.air-escape-width"
      && v.status == "fail") == 1,
      "artificial cell fragments cannot make a wide connected ceiling pass");
    final overlapCore = FillAnalysis.analyze("body",
      region,
      boundaries,
      10,
      {
        sourceFingerprint: "s",
        processFingerprint: "p",
        cores: [{
          id: "overlap",
          geometry: materia.casting.CastingRegion.Union([
            materia.tooling.casting.MoldRegions.box(box(10, 1, 2, 3)),
            materia.tooling.casting.MoldRegions.box(box(10, 2, 2, 2))
          ])
        }],
        densityKgM3: 2400,
        gravityMps2: 10,
        pourRateMm3PerSecond: null,
        maximumAirEscapeWidthMm: null
      });
    near(overlapCore.levels[overlapCore.levels.length - 1].cores[0].submergedVolumeMm3,
      12,
      1e-10,
      "overlapping core displacement counted once");
    var s = withSpec(SpecFixtures.process(), {recipeFingerprint: ToolingCodec.recipeFingerprint(p.document.recipe)});
    check(ToolingCodec.canonical(ProcessSpecs.fromRecord(materia.casting.CastingRecordCodec
      .parseJsonValue(ToolingCodec.canonical(s))))
      == ToolingCodec.canonical(s),
      "delivered process shop records parse without an intermediate format");
    var tooMany = ProcessSpecs.copy(s);
    tooMany = withSpec(tooMany, {
      castability: withCastability(tooMany.castability, [for (_ in 0...513) "fixture"])
    });
    rejects(() -> ProcessSpecs.copy(tooMany), "Casting process array exceeds limit");
    final highRate = materia.casting.CastingRecordCodec
      .withField(materia.casting.CastingRecordCodec.parseJsonValue(ToolingCodec.canonical(s)),
      "pourRateMm3PerSecond",
      1e14);
    near(ProcessSpecs.fromRecord(highRate).pourRateMm3PerSecond,
      1e14,
      0,
      "raw shop input retains the previous declared pour-rate range");
    final integrated = CastingProcessAnalysis.analyze(p, s, 9.80665);
    check(integrated.pour != null, "box process includes pour planning");
    if (integrated.pour == null) throw "Missing pour plan";
    final integratedPour:materia.tooling.process.PourPlanning.PourAssessment = integrated.pour
      ?? throw Exception("Missing integrated pour");
    check(integratedPour.sourceFingerprint == integrated.sourceFingerprint
      && integratedPour.fillProcessFingerprint == integrated.processFingerprint,
      "pour consumes the same fingerprinted fill report");
    check(integrated.validation.count(v -> v.rule == "process.pour.batch-schedule" && v.status == "pending")
      == 1,
      "missing mixer data remains pending");
    final fabrication = SpecFixtures.fabrication();
    final mass = integratedPour.totalMixMassKg;
    final mixComposition:materia.tooling.process.PourPlanning.MixComposition = {
      reference: "synthetic mix",
      compoundReference: fabrication.resinReference,
      ingredients: [
        {
          id: "resin",
          kind: materia.tooling.process.PourPlanning.MixIngredientKind.Resin,
          materialReference: "synthetic resin",
          massFraction: 0.1
        },
        {
          id: "aggregate",
          kind: materia.tooling.process.PourPlanning.MixIngredientKind.Aggregate,
          materialReference: "synthetic aggregate",
          massFraction: 0.9
        }
      ]
    };
    final mixer:materia.tooling.process.PourPlanning.PourMixerSpec = {
      reference: "synthetic mixer",
      capacityKg: mass / 2.5,
      mixingSeconds: 1,
      transferSeconds: 1,
      workingTimeSeconds: 100000,
      workingTimeReference: "fixture"
    };
    s = withSpec(s, {
      pourRateMm3PerSecond: 1e9,
      mixComposition: mixComposition,
      mixer: mixer,
      compound: withCompound(s.compound,
        materia.casting.CastingInput.CastingTextInput.Known(fabrication.resinReference))
    });
    final batched = CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication);
    if (batched.pour == null || batched.sections == null) throw "Missing box schedule/sections";
    final batchedPour:materia.tooling.process.PourPlanning.PourAssessment = batched.pour
      ?? throw Exception("Missing batched pour");
    final batchedSections:materia.tooling.process.OrthogonalSections.OrthogonalSectionReport = batched.sections
      ?? throw Exception("Missing batched sections");
    if (batchedPour.schedule == null) throw "Missing box schedule";
    final batchPlan:materia.tooling.process.PourPlanning.PourSchedule = batchedPour.schedule
      ?? throw Exception("Missing batch plan");
    check(batchPlan.batches.length == 3, "real process includes declared batches");
    for (row in batchedPour.validation) {
      check(batched.validation.count(v -> v.rule == row.rule
        && ToolingCodec.canonical(v) == ToolingCodec.canonical(row)) == 1,
        "aggregate retains pour rule " + row.rule);
    }
    s = withSpec(s, {
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Section(batchedSections.junction.upperDiameterMm),
        materia.casting.CastingInput.Known(mass))
    });
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "pass",
      "declared datasheet section and lift mass pass");
    s = withSpec(s, {compound: withCompound(s.compound, null, CompoundThicknessLimit.Section(0.1))});
    final thick = CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication);
    check(thick.compound.status == "fail", "section over datasheet limit fails");
    check(thick.castability.proposals.any(v -> v.rule == "process.compound.datasheet"
      && v.action == materia.tooling.process.CastabilityAnalysis.CastabilityAction.ReduceSection),
      "section finding keeps the existing design proposal");
    final maximumLayer = batchPlan.batches[batchPlan.batches.length
      - 1].upperHeightMm - batchPlan.batches[0].lowerHeightMm;
    s = withSpec(s, {compound: withCompound(s.compound, null, CompoundThicknessLimit.Layer(maximumLayer))});
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "pass",
      "continuous batch level range satisfies layer limit");
    s = withSpec(s, {compound: withCompound(s.compound, null, CompoundThicknessLimit.Layer(maximumLayer / 2))});
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "fail",
      "layer over supplier maximum fails");
    s = withSpec(s, {
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Layer(maximumLayer),
        materia.casting.CastingInput.Known(mass / 2))
    });
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "fail",
      "splitting mixer batches does not relax the full lift mass limit");
    s = withSpec(s, {
      compound: withCompound(s.compound, materia.casting.CastingInput.CastingTextInput.Known("different compound"),
        null, materia.casting.CastingInput.Known(mass))
    });
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "fail",
      "datasheet, weighed mix and fabrication identities agree");
    s = withSpec(s, {
      mixComposition: withMixRef(mixComposition, "different weighed system"),
      compound: withCompound(s.compound,
        materia.casting.CastingInput.CastingTextInput.Known(fabrication.resinReference))
    });
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "fail",
      "weighed mix identity cannot differ from the declared compound");
    s = withSpec(s, {mixComposition: withMixRef(mixComposition, fabrication.resinReference), clearMixer: true});
    check(CastingProcessAnalysis.analyze(p, s, 9.80665, fabrication).compound.status == "pending",
      "missing mixer leaves lift checks pending");
    final raw = materia.casting.CastingRecordCodec
      .withField(materia.casting.CastingRecordCodec.parseJsonValue(ToolingCodec.canonical(s)), "solver", {});
    rejects(() -> ProcessSpecs.fromRecord(raw), "Unexpected casting record fields");
    s = withSpec(s, {recipeFingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("stale")).toHex()});
    rejects(() -> CastingProcessAnalysis.analyze(p, s, 9.80665), "Stale process recipe");
    JunctionTests.run();
    CastabilityTests.run(p, SpecFixtures.process());
    SectionTests.run(p, SpecFixtures.process());
    println('ProcessTests: $assertions assertions passed');
  }
}
