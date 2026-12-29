import materia.casting.CastingRegion;
import materia.fabrication.testing.SpecFixtures;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus as Status;
import materia.tooling.casting.MoldCores;
import materia.tooling.casting.MoldRegions as R;

class DraftedCorePlannerTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-5,
    message + ": " + actual + " vs " + expected);
  static function volume(width:Float, depth:Float, radius:Float, height:Float, degrees:Float):Float {
    final inset = height * Math.tan(degrees * Math.PI / 180);
    final opening = width * depth - (4 - Math.PI) * radius * radius;
    final linear = 2 * (width + depth) - 2 * (4 - Math.PI) * radius;
    return height * (opening - linear * inset / 2 + Math.PI * inset * inset / 3);
  }
  public static function main():Void run();
  public static function run():Void {
    final baseDoc = SinglePocketSetup.document();
    final baseFeature = baseDoc.input.features.filter(row -> row.id == "pocket")[0];
    final feature:materia.casting.CastingFeature = {
      id: baseFeature.id,
      kind: baseFeature.kind,
      geometry: baseFeature.geometry,
      openings: baseFeature.openings,
      draft: {degrees: 2, axis: {x: 0, y: 0, z: -1}},
      cornerRadius: 6,
      owner: baseFeature.owner,
      adjustable: baseFeature.adjustable
    };
    final baseInput = baseDoc.input;
    final input:materia.tooling.casting.CastingToolingInput = {
      id: baseInput.id,
      revision: baseInput.revision,
      lengthUnit: baseInput.lengthUnit,
      datumScheme: baseInput.datumScheme,
      interfaceContext: baseInput.interfaceContext,
      interfaces: baseInput.interfaces,
      envelope: baseInput.envelope,
      features: [feature],
      postCureInserts: baseInput.postCureInserts,
      inserts: [],
      liftingPoints: baseInput.liftingPoints
    };
    final r = baseDoc.recipe;
    final rc = r.core;
    final rh = r.hardware;
    final s = baseDoc.setup;
    final document:materia.tooling.ToolingDocument = {
      input: input,
      setup: {
        id: s.id,
        revision: s.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        sourceToMold: s.sourceToMold,
        fillHeightMm: s.fillHeightMm,
        freeboardMm: s.freeboardMm
      },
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
          height: 16,
          densityKgM3: rc.densityKgM3,
          compressionStrengthPa: rc.compressionStrengthPa,
          compressionStrainFraction: rc.compressionStrainFraction,
          maximumTemperatureC: rc.maximumTemperatureC,
          evidence: rc.evidence
        },
        jointClearance: r.jointClearance,
        jointLiningAllowance: r.jointLiningAllowance,
        jointMachiningAllowance: r.jointMachiningAllowance,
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
        coreWireAxis: materia.tooling.ToolingRecipe.CoreWireAxis.Z,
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
    final options = RegionCorePlannerTests.options(document);
    final plan = materia.machine.tooling.CastingMoldCad.plan(document, options);
    final core = plan.cores[0];
    check(plan.cores.length == 1 && core.layers.length == 4, "drafted EPS uses four full-cross-section stock layers");
    check(switch core.foamEnvelope {
      case Drafted(_, _, _, _, degrees):
        degrees == 2;
      default:
        false;
    }, "lining preserves exact draft rather than flattening it to a prism");
    final expected = volume(100, 80, 6, 60, 2);
    near(R.volume(core.cavity, core.id), expected, "gross rounded draft agrees with analytic frustum volume");
    final cover = document.recipe.linerThickness;
    final glue = document.recipe.adhesiveLineThickness;
    final radians = 2 * Math.PI / 180;
    final inset = cover / Math.cos(radians) + glue * Math.tan(radians);
    near(R.volume(core.foamEnvelope, core.id),
      volume(100 - 2 * inset, 80 - 2 * inset, 6 - inset, 60 - cover - glue, 2),
      "foam includes normal lining thickness on drafted walls and the top adhesive line");
    final top = MoldCores.section(core.foamEnvelope, 100 - glue, core.id);
    near(materia.casting.CastingProfileGeometry.bounds(top[0].contour).width,
      100 - 2 * inset,
      "authored opening dimensions stay at withdrawal, with explicit foam allowances");
    near(R.volume(CastingRegion.Difference(MoldCores.foam(core), [core.foamEnvelope]), core.id),
      0,
      "every posed wire layer stays inside the finished lined foam envelope");
    check(R.volume(MoldCores.foam(core), core.id) < R.volume(core.foamEnvelope, core.id),
      "adhesive gaps between drafted layers remain separate from EPS material");
    for (layer in core.layers) {
      check(layer.block.height <= 16 + 1e-7,
        "drafted stock fits the declared block thickness");
    }
    final drawings = materia.machine.tooling.ToolingSectionReview.build(plan);
    check(drawings.records.length == 4 && !drawings.validation.any(row -> row.status != Status.Pass),
      "all drafted foam layers retain exact line/arc section drawings");
    final review = materia.machine.tooling.CastingMoldCad.review(plan);
    near(review.symmetricDifferenceMm3, 0, "drafted EPS reconstructs the actual source casting");
    for (rule in ["coverage", "assembly-graph", "demolding-graph"]) {
      check(review.validation.count(row -> row.rule == "tooling.cad." + rule && row.status == Status.Pass) == 1,
        "drafted EPS passes complete " + rule);
    }
    final baseSpec = SpecFixtures.process();
    final processSpec:materia.tooling.process.CastingProcessSpec = {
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
      processSpec,
      9.80665,
      null,
      materia.machine.tooling.CastingFillAnalysis.fromPlan);
    final fill = process.fill;
    check(fill != null, "drafted EPS shares the native fill pipeline");
    if (fill == null) throw "Missing drafted EPS fill report";
    final uplift = fill.levels[fill.levels.length - 1].cores.filter(row -> row.id == core.id)[0];
    near(uplift.submergedVolumeMm3, expected, "drafted gross uplift uses the exact cavity volume");
    final effort = materia.tooling.export.ToolingFabrication.effort(plan, SpecFixtures.fabrication());
    near(effort.mixMassKg,
      (240 * 180 * 100 - expected) * document.recipe.mixDensityKgM3 * 1e-9,
      "drafted orientation effort uses exact resin geometry");
    final copied = ToolingCodec.copy(document);
    final sr = copied.recipe;
    final shortStock:materia.tooling.ToolingDocument = {
      input: copied.input,
      setup: copied.setup,
      recipe: {
        former: sr.former,
        featureRules: sr.featureRules,
        designReview: sr.designReview,
        id: sr.id,
        revision: sr.revision,
        panel: sr.panel,
        core: sr.core,
        jointClearance: sr.jointClearance,
        jointLiningAllowance: sr.jointLiningAllowance,
        jointMachiningAllowance: sr.jointMachiningAllowance,
        hardware: sr.hardware,
        coreWireAxis: materia.tooling.ToolingRecipe.CoreWireAxis.Y,
        adhesiveLineThickness: sr.adhesiveLineThickness,
        mixDensityKgM3: sr.mixDensityKgM3,
        steelDensityKgM3: sr.steelDensityKgM3,
        handlingLoadFactor: sr.handlingLoadFactor,
        linerThickness: sr.linerThickness,
        routerDiameter: sr.routerDiameter,
        minimumLigament: sr.minimumLigament,
        resinSpec: sr.resinSpec,
        releaseSystem: sr.releaseSystem,
        adhesiveSpec: sr.adhesiveSpec,
        processEvidence: sr.processEvidence
      }
    };
    var message = "";
    try materia.machine.tooling.CastingMoldCad.plan(shortStock, options) catch (error:Exception) message = '$error';
    check(message.contains("EPS core pocket: Unsupported drafted EPS cross-profile tiling"),
      "impossible cross-profile stock splitting fails with the source feature ID");
    println("DraftedCorePlannerTests: " + assertions + " assertions passed");
  }
}
