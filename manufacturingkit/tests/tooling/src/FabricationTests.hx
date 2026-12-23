import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldFormer;
import materia.tooling.casting.CastingMoldPlan.MoldInsertFixture;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.export.FabricationSpec;
import materia.tooling.export.FabricationSpec.CoreRestraint;
import materia.tooling.export.FabricationSpec.FabricationSpecs;
import materia.tooling.export.FabricationSpec.FastenerCapacity;
import materia.tooling.export.FabricationSpec.ResinSolvent;
import materia.tooling.export.FabricationSpec.RigidToolingRestraint;
import materia.tooling.export.ToolingFabrication;
import materia.tooling.export.ToolingLoads;

class FabricationTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(fn:Void->Void, message:String):Void {
    var actual = "";
    try fn() catch (e:Exception) actual = '$e';
    check(actual.indexOf(message) >= 0, 'Expected "$message", got "$actual"');
  }

  static function withSpec(s:FabricationSpec,
      ?solvent:ResinSolvent,
      ?mixBearingStressMPa:Float,
      ?mixTensileStrengthMPa:Float,
      ?coreRestraints:Array<CoreRestraint>,
      ?fasteners:Array<FastenerCapacity>,
      ?rigidRestraints:Array<RigidToolingRestraint>):FabricationSpec return {
        revision: s.revision,
        sheetMaterialId: s.sheetMaterialId,
        solvent: solvent == null ? s.solvent : solvent,
        adhesiveContainsEPS: s.adhesiveContainsEPS,
        resinReference: s.resinReference,
        compatibilityEvidence: s.compatibilityEvidence,
        gravityMps2: s.gravityMps2,
        loadFactor: s.loadFactor,
        mixBearingStressMPa: mixBearingStressMPa == null ? s.mixBearingStressMPa : mixBearingStressMPa,
        mixTensileStrengthMPa: mixTensileStrengthMPa == null ? s.mixTensileStrengthMPa : mixTensileStrengthMPa,
        compactionPressurePa: s.compactionPressurePa,
        compactionEvidence: s.compactionEvidence,
        plates: s.plates,
        braces: s.braces,
        fasteners: fasteners == null ? s.fasteners : fasteners,
        coreRestraints: coreRestraints == null ? s.coreRestraints : coreRestraints,
        rigidRestraints: rigidRestraints == null ? s.rigidRestraints : rigidRestraints,
        blankMarginMm: s.blankMarginMm,
        blankKerfMm: s.blankKerfMm,
        couponClearancesMm: s.couponClearancesMm
      };

  static function replaceFirstRigidVolume(plan:CastingMoldPlan, pieces:Array<MoldBox>):Void {
    if (plan.formers.length > 0) {
      var former:MoldFormer = plan.formers[0];
      var volume:MoldVolume = {
        id: former.volume.id,
        material: former.volume.material,
        pieces: pieces,
        regions: former.volume.regions,
        profiles: [],
        cuts: []
      };
      plan.formers[0] = {
        volume: volume,
        featureIds: former.featureIds,
        withdrawal: former.withdrawal,
        draftDegrees: former.draftDegrees
      };
      return;
    }
    for (i in 0...plan.fixtures.length) {
      var fixture:MoldInsertFixture = plan.fixtures[i];
      switch fixture.support {
        case OnDatum(volume, withdrawal, lateralLocation):
          var updated:MoldVolume = {
            id: volume.id,
            material: volume.material,
            pieces: pieces,
            regions: volume.regions,
            profiles: [],
            cuts: []
          };
          plan.fixtures[i] = {
            insertId: fixture.insertId,
            location: fixture.location,
            support: OnDatum(updated, withdrawal, lateralLocation),
            mountingFace: fixture.mountingFace,
            attachmentEvidence: fixture.attachmentEvidence,
            fixings: fixture.fixings,
            boreMasks: fixture.boreMasks,
            assemblyClearance: fixture.assemblyClearance
          };
          return;
        case OnPanel(_):
      }
    }
    throw "Expected rigid tooling volume";
  }

  public static function spec():FabricationSpec return {
    revision: 1,
    sheetMaterialId: "tooling-coated-board",
    solvent: Unknown,
    adhesiveContainsEPS: null,
    resinReference: "test-only resin",
    compatibilityEvidence: [],
    gravityMps2: 9.80665,
    loadFactor: 1.5,
    mixBearingStressMPa: null,
    mixTensileStrengthMPa: null,
    compactionPressurePa: null,
    compactionEvidence: [],
    plates: [],
    braces: [],
    fasteners: [],
    coreRestraints: [],
    rigidRestraints: [],
    blankMarginMm: 10,
    blankKerfMm: 3.2,
    couponClearancesMm: [0.2, 0.3, 0.4]
  };

  public static function run(p:CastingMoldPlan):Void {
    var s = spec(), f = ToolingFabrication.plan(p, s);
    check(!f.fabrication.ready, "missing process/fixture evidence blocks readiness");
    var requirement = f.panelRequirements[0], stock = f.sheetStock;
    var blankPlan:materia.sheet.SheetCutPlan = {
      schemaVersion: 1,
      id: "blank-bridge-test",
      revision: 1,
      stockSpecId: stock.id,
      stockSpecRevision: stock.revision,
      stockSpecFingerprint: materia.sheet.SheetPlanValidator.stockFingerprint(stock),
      lengthUnit: "mm",
      kerf: s.blankKerfMm,
      edgeMargin: 0,
      requirements: materia.sheet.SheetPlanValidator.captureRequirements([requirement]),
      placements: [{
        id: "blank",
        requirementId: requirement.id,
        x: 0,
        y: 0,
        width: requirement.blankWidth,
        height: requirement.blankHeight,
        rotation: 0,
        regionId: "part"
      }],
      cuts: [
        {
          id: "column-cut",
          regionId: "stock",
          axis: "vertical",
          position: requirement.blankWidth,
          firstRegionId: "column",
          secondRegionId: "right"
        },
        {
          id: "part-cut",
          regionId: "column",
          axis: "horizontal",
          position: requirement.blankHeight,
          firstRegionId: "part",
          secondRegionId: "top"
        }
      ],
      retainedRegionIds: ["right", "top"]
    };
    var blankReview = materia.sheet.SheetPlanValidator.validate(blankPlan, stock, [requirement]);
    check(blankReview.valid,
      "blank requirements are accepted by the existing sheet planner: " + blankReview.messages.join("; "));
    check(f.panelRequirements.length == p.panels.members.length + p.supportPanels.length + 4,
      "panel and fit/locator coupon blanks");
    check(f.validation.filter(c -> c.rule == "fabrication.loads.compaction" && c.status == "pending").length == 1,
      "undeclared compaction cannot pass");
    check(f.validation.filter(c -> c.rule.startsWith("fabrication.core-restraint.") && c.status == "pending").length
      == p.cores.length,
      "missing restraint is per-core pending");
    check(ToolingCodec.canonical(f) == ToolingCodec.canonical(ToolingFabrication.plan(p, s)),
      "fabrication generation is deterministic");
    var strengths = withSpec(FabricationSpecs.copy(s), null, 80, 6);
    var strengthCopy = FabricationSpecs.copy(strengths);
    check(strengthCopy.mixBearingStressMPa == 80
      && strengthCopy.mixTensileStrengthMPa == 6 && s.mixBearingStressMPa == null && s.mixTensileStrengthMPa == null,
      "resolved mix strengths do not mutate unresolved source inputs");
    strengths = withSpec(strengths, null, 0);
    rejects(() -> FabricationSpecs.copy(strengths), "Mix anchor strength must be positive");
    strengths = withSpec(strengths, null, 80, -1);
    rejects(() -> FabricationSpecs.copy(strengths), "Mix anchor strength must be positive");
    s = withSpec(s, StyreneBearing);
    check(ToolingFabrication.plan(p,
      s).validation.filter(c -> c.rule == "fabrication.materials.compatibility" && c.status == "fail").length == 1,
      "styrene plus EPS fails outright");
    check(f.validation.filter(c -> c.rule == "process.compound.datasheet" && c.status == "pending").length == 1,
      "fabrication cannot qualify undeclared compound and lift limits");
    var core = p.cores[0], load = f.loads.estimates.filter(v -> v.id == core.id)[0];
    var expected = materia.tooling.casting.MoldRegions.volume(core.cavity,
      core.id) * 1e-9 * p.document.recipe.mixDensityKgM3 * s.gravityMps2 * s.loadFactor;
    check(Math.abs(load.forceN - expected) < 1e-7,
      "core gross buoyancy uses actual displaced volume and recipe density");
    s = withSpec(spec(), null, null, null, [{
      coreId: core.id,
      allowableN: 1,
      bearingAreaMm2: 1,
      allowableBearingPa: 1,
      evidence: ["test-only inadequate restraint"]
    }]);
    check(ToolingFabrication.plan(p,
      s).validation.filter(c -> c.rule == "fabrication.core-restraint." + core.id && c.status == "fail").length == 1,
      "inadequate attachment/bearing fails");
    s = withSpec(spec(), null, null, null, null, [{
      id: "test-fasteners",
      loadIds: [core.id],
      hardwareIds: [p.hardware[0].id],
      allowableN: 0.01,
      evidence: ["test-only capacity"]
    }]);
    check(ToolingFabrication.plan(p,
      s).validation.filter(c -> c.rule == "fabrication.fastener.test-fasteners" && c.status == "fail").length == 1,
      "fastener reaction exceeds capacity");
    var rigid = [for (v in p.formers) v.volume].concat(MoldFixtures.allVolumes(p));
    check(rigid.length > 0, "fixture includes rigid tooling");
    for (member in rigid) {
      check(f.loads.estimates.filter(v -> v.id == member.id).length == 1,
        "every rigid former and datum has an uplift estimate");
      check(f.loads.estimates.filter(v -> v.id == member.id + "-lateral-x").length == 1,
        "every rigid former and datum has a lateral estimate");
    }
    var wetPlan = materia.tooling.casting.CastingMoldPlanner.plan(p.document, p.options);
    var envelope = wetPlan.envelope;
    replaceFirstRigidVolume(wetPlan, [{x: envelope.x, y: envelope.y, z: envelope.z, width: 10, depth: 20, height: 10}]);
    s = withSpec(spec(), null, null, null, null, null, [{
      memberId: rigid[0].id,
      upliftCapacityN: 1e12,
      lateralXCapacityN: 1e-12,
      lateralYCapacityN: 1e12,
      evidence: ["test restraint"]
    }]);
    var rigidLoads = ToolingLoads.report(wetPlan, s);
    var lateral = rigidLoads.estimates.filter(v -> v.id == rigid[0].id + "-lateral-x")[0];
    check(lateral.forceN > 1e-12, "rigid fixture is immersed and exercises lateral loading");
    check(rigidLoads.validation.filter(v -> v.rule == "fabrication.rigid-restraint." + rigid[0].id
      && v.status == "fail").length == 1,
      "lateral weakness fails despite adequate uplift capacity");
    s.rigidRestraints.push(s.rigidRestraints[0]);
    rejects(() -> ToolingLoads.report(wetPlan, s), "Duplicate rigid tooling restraint");
    s = withSpec(s, null, null, null, null, null, [{
      memberId: "unknown-member",
      upliftCapacityN: 1,
      lateralXCapacityN: 1,
      lateralYCapacityN: 1,
      evidence: []
    }]);
    rejects(() -> ToolingLoads.report(wetPlan, s), "Unknown rigid tooling restraint member");
    for (member in p.panels.members) if (member.panel.operations.length > 1)
      check(f.validation.filter(v -> v.rule == "fabrication.plate." + member.panel.id
      && v.status == "unsupported").length == 1,
      "each machined panel declares its structural model gap");
    var plate = ToolingLoads.plate(1000, 1, 1, 0.02, 3e9, 0.3), d = 3e9 * Math.pow(0.02, 3) / (12 * (1 - 0.3 * 0.3));
    check(Math.abs(plate.deflectionMm * 0.001 * d / 1000 - 0.00406235) < 1e-7,
      "Navier simply-supported square uniform-load coefficient");
    var half = ToolingLoads.plate(1000, 1, 1, 0.02, 6e9, 0.3);
    check(Math.abs(plate.deflectionMm / 2 - half.deflectionMm) < 1e-10, "plate stiffness scaling");
    var beam = ToolingLoads.beam(1000, 1, 0.2, 0.05, 0.1, 10e9);
    check(Math.abs(beam.stressPa - 3e5) < 1e-6, "uniform simply-supported brace bending stress");
    var reversed = f.panelRequirements.copy();
    reversed.reverse();
    check(ToolingCodec.canonical(ToolingFabrication.layout(reversed,
      p.document.recipe.panel.width,
      p.document.recipe.panel.height,
      s.blankKerfMm)) == ToolingCodec.canonical(f.blankPlacements),
      "blank layout independent of requirement order");
    for (v in f.blankPlacements) check(v.xMm >= 0 && v.yMm >= 0
      && v.xMm + v.widthMm <= p.document.recipe.panel.width && v.yMm + v.heightMm <= p.document.recipe.panel.height,
      "blank lies in stock");
    check(ToolingFabrication.csv([["a,b", "quoted\"field", "line\nbreak"]]) == '"a,b","quoted""field","line\nbreak"\n',
      "CSV escapes commas quotes and newlines");
    println('FabricationTests: $assertions assertions passed');
  }
}
