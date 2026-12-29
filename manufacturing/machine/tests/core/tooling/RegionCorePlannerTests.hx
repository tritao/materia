import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature.CastingGeometrySolid;
import materia.casting.CastingProfiles as Profiles;
import materia.fabrication.testing.SpecFixtures;
import materia.fabrication.testing.ToolingTestRules;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus as Status;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.MoldCores;
import materia.tooling.casting.MoldRegions as R;

class RegionCorePlannerTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function variants(document:materia.tooling.ToolingDocument,
      options:CastingMoldOptions,
      original:CastingMoldPlan):Void {
    function withDocHeight(doc:materia.tooling.ToolingDocument, height:Float):materia.tooling.ToolingDocument {
      final r = doc.recipe;
      final rc = r.core;
      return {
        input: doc.input,
        setup: doc.setup,
        recipe: {
          former: r.former,
          featureRules: r.featureRules,
          designReview: r.designReview,
          id: r.id,
          revision: r.revision,
          panel: r.panel,
          core: {
            materialSpec: rc.materialSpec,
            width: rc.width,
            depth: rc.depth,
            height: height,
            densityKgM3: rc.densityKgM3,
            compressionStrengthPa: rc.compressionStrengthPa,
            compressionStrainFraction: rc.compressionStrainFraction,
            maximumTemperatureC: rc.maximumTemperatureC,
            evidence: rc.evidence
          },
          jointClearance: r.jointClearance,
          jointLiningAllowance: r.jointLiningAllowance,
          jointMachiningAllowance: r.jointMachiningAllowance,
          hardware: r.hardware,
          coreWireAxis: r.coreWireAxis,
          adhesiveLineThickness: r.adhesiveLineThickness,
          mixDensityKgM3: r.mixDensityKgM3,
          steelDensityKgM3: r.steelDensityKgM3,
          handlingLoadFactor: r.handlingLoadFactor,
          linerThickness: r.linerThickness,
          routerDiameter: r.routerDiameter,
          minimumLigament: r.minimumLigament,
          resinSpec: r.resinSpec,
          releaseSystem: r.releaseSystem,
          adhesiveSpec: r.adhesiveSpec,
          processEvidence: r.processEvidence
        }
      };
    }
    final changed = withDocHeight(ToolingCodec.copy(document), 20);
    final alternate = materia.machine.tooling.CastingMoldCad.plan(changed, options);
    check(alternate.cores[0].layers.length != original.cores[0].layers.length,
      "a stock-thickness change rebuilds the actual foam pieces");
    check(ToolingCodec.canonical(alternate.cores[0].cavity) == ToolingCodec.canonical(original.cores[0].cavity),
      "stock changes never modify the design cavity");
    var mixed = ToolingCodec.copy(document);
    final service = materia.casting.CastingPatterns.box("side-service",
      materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
      [materia.casting.CastingPatterns.face("body.x-min"), materia.casting.CastingPatterns.feature("pocket")],
      100,
      20,
      30, {
        x: -71,
        z: 20
      });
    mixed.input.features.push(service);
    ToolingTestRules.set(mixed, service.id, ReusableFormer, 10, {x: -1, y: 0, z: 0});
    final ms = mixed.setup;
    mixed = {
      input: mixed.input,
      setup: {
        id: ms.id,
        revision: ms.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(mixed.input),
        sourceToMold: ms.sourceToMold,
        fillHeightMm: ms.fillHeightMm,
        freeboardMm: ms.freeboardMm
      },
      recipe: mixed.recipe
    };
    final mixedPlan = materia.machine.tooling.CastingMoldCad.plan(mixed, options);
    check(mixedPlan.cores.length == 1 && mixedPlan.formers.length == 1,
      "an intersecting side former reserves the exact triangular EPS region");
    final mixedReview = materia.machine.tooling.CastingMoldCad.review(mixedPlan);
    check(mixedReview.symmetricDifferenceMm3 < 1e-5, "mixed core/former ownership reconstructs the source union");
    var pair = ToolingCodec.copy(document);
    final r0 = materia.casting.CastingFeatureCodec.copy(pair.input.features)[0];
    final round:materia.casting.CastingFeature = {
      id: "round-pocket",
      kind: r0.kind,
      geometry: {
        solid: Cut(materia.casting.CastingSolid.Cylinder(80, 61)),
        pose: F.translation(75, 10, -1)
      },
      openings: r0.openings,
      draft: r0.draft,
      cornerRadius: r0.cornerRadius,
      owner: r0.owner,
      adjustable: r0.adjustable
    };
    pair.input.features.push(round);
    final ps = pair.setup;
    pair = {
      input: pair.input,
      setup: {
        id: ps.id,
        revision: ps.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(pair.input),
        sourceToMold: ps.sourceToMold,
        fillHeightMm: ps.fillHeightMm,
        freeboardMm: ps.freeboardMm
      },
      recipe: pair.recipe
    };
    final plan = materia.machine.tooling.CastingMoldCad.plan(pair, options);
    check(plan.cores.length == 2, "two different non-box cores share the generic support planner");
    final forward:Array<materia.tooling.panel.PanelAssemblyPlan.PanelPlacement> = [];
    final backward:Array<materia.tooling.panel.PanelAssemblyPlan.PanelPlacement> = [];
    final reversed = plan.cores.copy();
    reversed.reverse();
    materia.tooling.casting.CoreSupports.sharedBridges(plan.cavity, pair.recipe, plan.cores.copy(), forward, []);
    materia.tooling.casting.CoreSupports.sharedBridges(plan.cavity, pair.recipe, reversed, backward, []);
    forward.sort((a, b) -> std.Comparison.compare(a.panel.id, b.panel.id));
    backward.sort((a, b) -> std.Comparison.compare(a.panel.id, b.panel.id));
    check(ToolingCodec.canonical(forward) == ToolingCodec.canonical(backward),
      "real core-order reversal after decoding preserves support geometry and IDs");
    final review = materia.machine.tooling.CastingMoldCad.review(plan);
    check(review.symmetricDifferenceMm3 < 1e-5, "curved and polygon cores reconstruct the shared casting");
    for (rule in ["assembly-graph", "demolding-graph"]) {
      check(review.validation.count(row -> row.rule == "tooling.cad." + rule && row.status == Status.Pass) == 1,
        "curved carriers clear their bounding-box neighbours in complete " + rule);
    }
  }

  static function packageEvidence(plan:CastingMoldPlan,
      process:materia.tooling.process.CastingProcessAnalysis.CastingProcessReport):Void {
    final fabrication = materia.tooling.export.ToolingFabrication.plan(plan, SpecFixtures.fabrication(), process);
    final fpCursor = std.text.TextCursor(fabrication.fingerprint);
    for (_ in 0...12) {
      if (fpCursor.advance() == null) break;
    }
    final directory = std.fs.Files.workingDirectory().toString() + "/build/tooling/nonbox-core-"
      + fabrication.fingerprint.slice(fabrication.fingerprint.startIndex(), fpCursor.index());
    materia.machine.tooling.ToolingFiles.directory(directory);
    var checks = materia.machine.tooling.ToolingFabricationExport.write(plan, fabrication, directory);
    checks = checks.concat(materia.machine.tooling.ToolingProcessExport.write(plan,
      process.spec,
      9.80665,
      directory,
      {fabrication: SpecFixtures.fabrication(), existing: process}));
    final castability = materia.casting.CastingRecordCodec
      .parseJsonValue(std.fs.Files.readText(directory + "/castability-analysis.json").unwrap());
    check(materia.casting.CastingRecordCodec.array(castability, "proposals").length > 0,
      "native process export retains the real castability report without orthogonal section support");
    check(materia.casting.CastingRecordCodec.string(castability, "sourceFingerprint") == process.sourceFingerprint
      && materia.casting.CastingRecordCodec.string(castability, "processFingerprint") == process.processFingerprint,
      "exported castability remains bound to its actual source and process");
    check(materia.casting.CastingRecordCodec.optionalNumber(castability, "minimumOpposingFaceSpanMm") == null
      && materia.casting.CastingRecordCodec.optionalNumber(castability, "maximumDiameterUpperMm") == null,
      "exported unsupported section measurements remain null");
    final originalFingerprint = process.processFingerprint;
    final staleProcess:materia.tooling.process.CastingProcessAnalysis.CastingProcessReport = {
      sourceFingerprint: process.sourceFingerprint,
      processFingerprint: "stale",
      spec: process.spec,
      fill: process.fill,
      pour: process.pour,
      compound: process.compound,
      sections: process.sections,
      castability: process.castability,
      aggregate: process.aggregate,
      validation: process.validation,
      fabrication: process.fabrication
    };
    rejects(() -> materia.machine.tooling.ToolingProcessExport.write(plan,
      staleProcess.spec,
      9.80665,
      directory,
      {fabrication: SpecFixtures.fabrication(), existing: staleProcess}),
      "Stale process export report");
    process = {
      sourceFingerprint: process.sourceFingerprint,
      processFingerprint: originalFingerprint,
      spec: process.spec,
      fill: process.fill,
      pour: process.pour,
      compound: process.compound,
      sections: process.sections,
      castability: process.castability,
      aggregate: process.aggregate,
      validation: process.validation,
      fabrication: process.fabrication
    };
    final markdown = std.fs.Files.readText(directory + "/castability-review.md").unwrap();
    check(markdown.contains("process.castability.release.")
      && markdown.contains("process.level1.lifting-points"),
      "human review includes available release and source findings rather than only an Unsupported note");
    materia.machine.tooling.ToolingPackageManifest.write(directory, fabrication, checks, plan, process.spec);
    materia.machine.tooling.ToolingPackageManifest.verify(directory);
    check(!fabrication.fabrication.ready, "geometric cutting evidence never grants physical fabrication readiness");
  }

  public static function options(document:materia.tooling.ToolingDocument):CastingMoldOptions return {
    foundationJointProcesses: [],
    replicationJigs: [],
    precision: [],
    compaction: {
      method: Undeclared,
      bedInterfaceReference: null,
      frequencyHz: null,
      amplitudeMm: null,
      durationSeconds: null,
      evidence: []
    },
    serviceOrientation: document.setup.sourceToMold,
    overlapRule: ReservedThenPriority,
    liftingEvidence: []
  };

  public static function main():Void run();
  public static function run():Void {
    final baseDoc = SinglePocketSetup.document();
    final f0 = baseDoc.input.features.filter(row -> row.id == "pocket")[0];
    final feature:materia.casting.CastingFeature = {
      id: f0.id,
      kind: f0.kind,
      geometry: {
        solid: Prism(Profiles.polygon([{x: -40, y: -30}, {x: 40, y: -30}, {x: 0, y: 50}]), 61),
        pose: F.translation(0, 0, -1)
      },
      openings: f0.openings,
      draft: f0.draft,
      cornerRadius: f0.cornerRadius,
      owner: f0.owner,
      adjustable: f0.adjustable
    };
    final bi = baseDoc.input;
    final br = baseDoc.recipe;
    final rc = br.core;
    final rh = br.hardware;
    final bs = baseDoc.setup;
    final docInput:materia.tooling.casting.CastingToolingInput = {
      id: bi.id,
      revision: bi.revision,
      lengthUnit: bi.lengthUnit,
      datumScheme: bi.datumScheme,
      interfaceContext: bi.interfaceContext,
      interfaces: bi.interfaces,
      envelope: bi.envelope,
      features: [feature],
      postCureInserts: bi.postCureInserts,
      inserts: [],
      liftingPoints: bi.liftingPoints
    };
    final document:materia.tooling.ToolingDocument = {
      input: docInput,
      setup: {
        id: bs.id,
        revision: bs.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(docInput),
        sourceToMold: bs.sourceToMold,
        fillHeightMm: bs.fillHeightMm,
        freeboardMm: bs.freeboardMm
      },
      recipe: {
        former: br.former,
        featureRules: br.featureRules,
        designReview: br.designReview,
        id: br.id,
        revision: br.revision,
        panel: br.panel,
        core: {
          materialSpec: rc.materialSpec,
          width: rc.width,
          depth: rc.depth,
          height: 16,
          densityKgM3: rc.densityKgM3,
          compressionStrengthPa: rc.compressionStrengthPa,
          compressionStrainFraction: rc.compressionStrainFraction,
          maximumTemperatureC: rc.maximumTemperatureC,
          evidence: rc.evidence
        },
        jointClearance: br.jointClearance,
        jointLiningAllowance: br.jointLiningAllowance,
        jointMachiningAllowance: br.jointMachiningAllowance,
        hardware: {
          fixtureReceiver: rh.fixtureReceiver,
          plugDepth: rh.plugDepth,
          plugMaterial: rh.plugMaterial,
          sealMargin: rh.sealMargin,
          sealMaterial: rh.sealMaterial,
          minimumBridgeWidth: 40,
          locatingPinDiameter: rh.locatingPinDiameter,
          supportScrewDiameter: rh.supportScrewDiameter,
          supportClearanceDiameter: rh.supportClearanceDiameter,
          secondaryPinTravel: rh.secondaryPinTravel,
          padDepth: rh.padDepth,
          labelOffset: rh.labelOffset,
          datumThickness: rh.datumThickness,
          datumPostWidth: rh.datumPostWidth,
          formerFlangeThickness: rh.formerFlangeThickness,
          formerFlangeMargin: rh.formerFlangeMargin,
          fixturePinDiameter: rh.fixturePinDiameter,
          fixturePinEmbed: rh.fixturePinEmbed,
          fixturePinSpacing: rh.fixturePinSpacing,
          fixtureSlotToolDiameter: rh.fixtureSlotToolDiameter
        },
        coreWireAxis: br.coreWireAxis,
        adhesiveLineThickness: br.adhesiveLineThickness,
        mixDensityKgM3: br.mixDensityKgM3,
        steelDensityKgM3: br.steelDensityKgM3,
        handlingLoadFactor: br.handlingLoadFactor,
        linerThickness: br.linerThickness,
        routerDiameter: br.routerDiameter,
        minimumLigament: br.minimumLigament,
        resinSpec: br.resinSpec,
        releaseSystem: br.releaseSystem,
        adhesiveSpec: br.adhesiveSpec,
        processEvidence: br.processEvidence
      }
    };
    final options = RegionCorePlannerTests.options(document);
    final plan = materia.machine.tooling.CastingMoldCad.plan(document, options);
    check(plan.cores.length == 1 && plan.formers.length == 0, "a triangular source cavity uses one exact EPS core");
    final core = plan.cores[0];
    check(core.layers.length > 1, "thin EPS stock creates real manufacturing pieces");
    check(R.boxes(core.cavity) == null && R.boxes(MoldCores.foam(core)) == null,
      "neither gross displacement nor finished foam becomes a stock box");
    var stock = 0.0;
    for (layer in core.layers) {
      check(layer.block.width <= document.recipe.core.width + 1e-7
        && layer.block.depth <= document.recipe.core.depth + 1e-7 && layer.block.height <= 16 + 1e-7,
        "each explicit stock piece fits the declared EPS block");
      stock += layer.block.width * layer.block.depth * layer.block.height;
    }
    check(stock > R.volume(MoldCores.foam(core), core.id),
      "cutting stock includes genuine offcuts outside the triangular foam");
    check(R.volume(core.foamEnvelope, core.id) > R.volume(MoldCores.foam(core), core.id),
      "inter-piece glue gaps remain distinct from EPS material");
    check(R.volume(core.cavity, core.id) > R.volume(core.foamEnvelope, core.id),
      "lining and the carrier glue line stay inside the finished cavity");
    final carrier = plan.supportPanels.filter(row -> row.panel.id
      == MoldCores.carrierId(core))[0];
    final carrierArea =
      Math.abs(materia.casting.CastingProfileGeometry.area(materia.tooling.panel.PanelContours.outside(carrier.panel)));
    final topArea = MoldCores.area(MoldCores.section(core.foamEnvelope, 100 - core.support.adhesiveThickness, core.id));
    check(Math.abs(carrierArea - topArea) < 1e-6, "carrier follows the actual triangular contact footprint");
    check(core.support.bridgeBondAreaMm2 > 0 && core.support.bridgeBondAreaMm2 <= core.support.bondAreaMm2 + 1e-7,
      "beam bonding credits only exact foam contact");
    final review = materia.machine.tooling.CastingMoldCad.review(plan);
    check(review.symmetricDifferenceMm3 < 1e-5, "non-box EPS reconstructs the source casting exactly");
    for (rule in ["coverage", "assembly-graph", "demolding-graph"]) {
      check(review.validation.count(row -> row.rule == "tooling.cad." + rule && row.status == Status.Pass) == 1,
        "non-box EPS passes complete " + rule);
    }
    final sections = materia.machine.tooling.ToolingSectionReview.build(plan);
    check(sections.records.length == core.layers.length
      && !sections.validation.any(row -> row.status != Status.Pass),
      "every real EPS stock piece has exact finished section drawings");
    check(Math.abs(R.volume(core.cavity, core.id) - 192000) < 1e-5,
      "gross triangular cavity agrees with its independent analytic volume");
    final baseSpec = SpecFixtures.process();
    final spec:materia.tooling.process.CastingProcessSpec = {
      id: baseSpec.id,
      revision: baseSpec.revision,
      recipeFingerprint: ToolingCodec.recipeFingerprint(document.recipe),
      pourRateMm3PerSecond: baseSpec.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: baseSpec.maximumAirEscapeWidthMm,
      mixComposition: baseSpec.mixComposition,
      mixer: baseSpec.mixer,
      castability: baseSpec.castability,
      compound: baseSpec.compound
    };
    final process = materia.tooling.process.CastingProcessAnalysis.analyze(plan,
      spec,
      9.80665,
      SpecFixtures.fabrication(),
      materia.machine.tooling.CastingFillAnalysis.fromPlan);
    final fill = process.fill;
    check(fill != null, "non-box EPS keeps the native fill analysis in the shared process pipeline");
    if (fill == null) throw "Missing exact triangular-core fill report";
    final level = fill.levels[fill.levels.length - 1];
    final uplift = level.cores.filter(row -> row.id == core.id)[0];
    check(Math.abs(uplift.submergedVolumeMm3 - 192000) < 1e-5,
      "native uplift displaces the gross cavity, rather than foam tiles or stock blanks");
    check(process.castability.sourceFingerprint == process.sourceFingerprint
      && process.castability.processFingerprint == process.processFingerprint,
      "native non-box processing preserves source-bound castability");
    check(process.castability.validation.count(row -> row.rule == "process.castability.release.pocket"
      && row.status == Status.Pending) == 1,
      "non-box EPS keeps its physical breakout qualification alongside exact fill evidence");
    check(process.castability.validation.count(row -> row.rule == "process.castability.minimum-passage"
      && row.status == Status.Unsupported) == 1,
      "native fill does not turn unsupported section measurements into a pass");
    check(process.sections == null
      && process.validation.any(row -> row.status == Status.Unsupported
      && row.rule.startsWith("process.sections.geometry")),
      "non-box orthogonal sections stay explicitly Unsupported");
    final ring = materia.casting.CastingRegion.Difference(materia.casting.CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Cylinder(40, 40)),
      pose: F.identity()
    }),
      [materia.casting.CastingRegion.Placed({
        solid: Cut(materia.casting.CastingSolid.Cylinder(20, 40)),
        pose: F.identity()
      })]);
    final ringCore = materia.tooling.casting.MoldCoreLayers.build(ring, "annular-core", document.recipe)[0];
    final expectedRing = Math.PI * (19.9 * 19.9 - 10.1 * 10.1) * (40 - 0.1 - 0.2);
    check(Math.abs(R.volume(ringCore.foamEnvelope, ringCore.id) - expectedRing) < 1e-5,
      "lining shrinks the outside and grows retained-material openings by their true normal thickness");
    variants(document, options, plan);
    packageEvidence(plan, process);
    println("RegionCorePlannerTests: " + assertions + " assertions passed");
  }
}
