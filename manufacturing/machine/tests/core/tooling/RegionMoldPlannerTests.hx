import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.fabrication.testing.SpecFixtures;
import materia.fabrication.testing.ToolingTestRules;
import materia.tooling.casting.CastingMoldPlanner as P;

import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlanner;

class RegionMoldPlannerTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function withDoc(base:materia.tooling.ToolingDocument,
      ?input:materia.tooling.casting.CastingToolingInput,
      ?setup:materia.tooling.casting.CastingSetup,
      ?recipe:materia.tooling.ToolingRecipe):materia.tooling.ToolingDocument return {
        input: input ?? base.input,
        setup: setup ?? base.setup,
        recipe: recipe ?? base.recipe
      };
  static function withInput(base:materia.tooling.casting.CastingToolingInput,
      ?envelope:Array<materia.casting.CastingPrism>,
      ?features:Array<materia.casting.CastingFeature>,
      ?inserts:Array<materia.tooling.casting.CastingToolingInput.CastingToolingInsert>):materia.tooling
    .casting.CastingToolingInput return {
      id: base.id,
      revision: base.revision,
      lengthUnit: base.lengthUnit,
      datumScheme: base.datumScheme,
      interfaceContext: base.interfaceContext,
      interfaces: base.interfaces,
      envelope: envelope ?? base.envelope,
      features: features ?? base.features,
      postCureInserts: base.postCureInserts,
      inserts: inserts ?? base.inserts,
      liftingPoints: base.liftingPoints
    };
  static function withSetup(base:materia.tooling.casting.CastingSetup,
      fingerprint:String):materia.tooling.casting.CastingSetup return {
        id: base.id,
        revision: base.revision,
        sourceFingerprint: fingerprint,
        sourceToMold: base.sourceToMold,
        fillHeightMm: base.fillHeightMm,
        freeboardMm: base.freeboardMm
      };
  static function withFeature(base:materia.casting.CastingFeature,
      ?kind:materia.casting.CastingFeature.CastingFeatureKind,
      ?solid:materia.casting.CastingFeature.CastingGeometrySolid,
      ?pose:AssemblyFrame,
      ?draft:materia.casting.CastingFeature.CastingDraft,
      ?cornerRadius:Float):materia.casting.CastingFeature return {
        id: base.id,
        kind: kind ?? base.kind,
        geometry: {
          solid: solid ?? base.geometry.solid,
          pose: pose ?? base.geometry.pose
        },
        openings: base.openings,
        draft: draft ?? base.draft,
        cornerRadius: cornerRadius ?? base.cornerRadius,
        owner: base.owner,
        adjustable: base.adjustable
      };
  static function sideFormers(options:CastingMoldOptions):Void {
    for (quarterTurn in [false, true]) {
      var document = SinglePocketSetup.document(18, quarterTurn, true);
      final baseFeature = materia.casting.CastingPatterns.box("side-window",
        materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
        [materia.casting.CastingPatterns.face("body.x-max")],
        81,
        40,
        40, {
          x: 80.5,
          z: 30
        });
      var feature = withFeature(baseFeature, null, null, null, {degrees: 2, axis: {x: 1, y: 0, z: 0}}, 8);
      var nextInput = withInput(document.input, null, [feature], []);
      document = withDoc(document, nextInput);
      final direction = F.transformVector(document.setup.sourceToMold, 1, 0, 0);
      ToolingTestRules.set(document,
        feature.id,
        materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer,
        0,
        direction);
      document = withDoc(document, null, withSetup(document.setup, ToolingCodec.inputFingerprint(document.input)));
      final baseAuthored = materia.tooling.casting.CastingMoldPlan.MoldOptions.copy(options);
      final authored:CastingMoldOptions = {
        foundationJointProcesses: baseAuthored.foundationJointProcesses,
        replicationJigs: baseAuthored.replicationJigs,
        precision: baseAuthored.precision,
        compaction: baseAuthored.compaction,
        serviceOrientation: document.setup.sourceToMold,
        overlapRule: baseAuthored.overlapRule,
        liftingEvidence: baseAuthored.liftingEvidence
      };
      final plan = materia.machine.tooling.CastingMoldCad.plan(document, authored);
      final former = plan.formers[0];
      check(former.volume.profiles.length == 1, "side former carries one panel-operation sealing profile");
      final profile = former.volume.profiles[0];
      final wall = plan.panels.members.filter(member -> member.panel.id == profile.panelId)[0];
      final operation = wall.panel.operations.filter(op -> op.id == profile.operationId)[0];
      check(ToolingCodec.canonical(profile.contour) == ToolingCodec.canonical(operation.contour),
        "side access CAD and panel drawings/CAM use the same exact operation contour");
      check(Math.abs(materia.casting.CastingProfileGeometry.area(operation.contour) - (1600 - (4 - Math.PI) * 64))
        < 1e-7,
        "side access preserves the authored rounded opening area under setup rotation");
      final review = materia.machine.tooling.CastingMoldCad.review(plan);
      check(review.symmetricDifferenceMm3 < 1e-5, "side former reconstructs the exact tapered source cavity");
      for (rule in ["assembly-graph", "demolding-graph"]) {
        check(review.validation.count(record -> record.rule == "tooling.cad." + rule
          && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
          "side former passes complete " + rule + " sweeps under either setup orientation");
      }
      feature = withFeature(feature, null, null, null, {degrees: 0, axis: feature.draft.axis});
      nextInput = withInput(document.input, null, [feature]);
      document = withDoc(document, nextInput, withSetup(document.setup, ToolingCodec.inputFingerprint(nextInput)));
      check(P.assess(document, authored).plan == null,
        "a transverse zero-draft rounded box is not replaced by a reoriented corner profile");
      var failure = "";
      final fp = feature.geometry.pose;
      feature = withFeature(feature, null,
        materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(41, 40, 40)),
        AssemblyFrame(100.5, fp.y, fp.z, fp.qx, fp.qy, fp.qz, fp.qw),
        {degrees: 2, axis: feature.draft.axis},
        2);
      nextInput = withInput(document.input, null, [feature]);
      document = withDoc(document, nextInput, withSetup(document.setup, ToolingCodec.inputFingerprint(nextInput)));
      try materia.machine.tooling.CastingMoldCad.plan(document, authored) catch (error:Exception) failure = '$error';
      check(failure.contains("side-window") && failure.contains("Cutter exceeds internal radius"),
        "uncuttable side opening fails with its source feature ID");
    }
  }

  static function roundInsert():Void {
    var document = SinglePocketSetup.document();
    final i0 = document.input.inserts[0];
    final br = document.recipe;
    final bh = br.hardware;
    final cylBody = materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Cylinder(30, 18));
    final insert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: i0.id,
      body: cylBody,
      holes: i0.holes,
      origin: i0.origin,
      anchorage: i0.anchorage,
      interfaces: i0.interfaces,
      material: i0.material,
      pose: i0.pose,
      role: i0.role,
      label: i0.label,
      positionTolerance: i0.positionTolerance,
      finish: i0.finish
    };
    final nextFeatures = [for (feature in document.input.features)
      feature.owner == insert.id
      ? withFeature(feature, null, materia.casting.CastingFeature.CastingGeometrySolid.Insert(cylBody))
      : feature];
    final nextInput = withInput(document.input, null, nextFeatures, [insert].concat(document.input.inserts.slice(1)));
    document = withDoc(document, nextInput, withSetup(document.setup, ToolingCodec.inputFingerprint(nextInput)), {
      former: br.former,
      featureRules: br.featureRules,
      designReview: br.designReview,
      id: br.id,
      revision: br.revision,
      panel: br.panel,
      core: br.core,
      jointClearance: br.jointClearance,
      jointLiningAllowance: br.jointLiningAllowance,
      jointMachiningAllowance: br.jointMachiningAllowance,
      hardware: {
        fixtureReceiver: materia.tooling.ToolingRecipe.FixtureReceiver.PanelWhenCoplanar,
        plugDepth: bh.plugDepth,
        plugMaterial: bh.plugMaterial,
        sealMargin: bh.sealMargin,
        sealMaterial: bh.sealMaterial,
        minimumBridgeWidth: 30,
        locatingPinDiameter: bh.locatingPinDiameter,
        supportScrewDiameter: bh.supportScrewDiameter,
        supportClearanceDiameter: bh.supportClearanceDiameter,
        secondaryPinTravel: bh.secondaryPinTravel,
        padDepth: bh.padDepth,
        labelOffset: bh.labelOffset,
        datumThickness: bh.datumThickness,
        datumPostWidth: bh.datumPostWidth,
        formerFlangeThickness: bh.formerFlangeThickness,
        formerFlangeMargin: bh.formerFlangeMargin,
        fixturePinDiameter: bh.fixturePinDiameter,
        fixturePinEmbed: bh.fixturePinEmbed,
        fixturePinSpacing: bh.fixturePinSpacing,
        fixtureSlotToolDiameter: bh.fixtureSlotToolDiameter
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
    });
    final options:CastingMoldOptions = {
      replicationJigs: [],
      foundationJointProcesses: [],
      precision: [{
        insertId: insert.id,
        jigReference: null,
        masterReference: null,
        masterFlatnessMm: null,
        releaseSpec: null,
        holeProtectionReference: null,
        evidence: []
      }],
      compaction: {
        method: CompactionMethod.Undeclared,
        bedInterfaceReference: null,
        frequencyHz: null,
        amplitudeMm: null,
        durationSeconds: null,
        evidence: []
      },
      serviceOrientation: document.setup.sourceToMold,
      overlapRule: OverlapRule.ReservedThenPriority,
      liftingEvidence: []
    };
    final previous = P.geometry;
    try {
      final plan = materia.machine.tooling.CastingMoldCad.plan(document, options);
      check(plan.fixtures.length == 1, "Round source steel uses the shared source-thread fixture planner");
      final review = materia.machine.tooling.CastingMoldCad.review(plan);
      check(review.symmetricDifferenceMm3 < 1e-5, "Round insert tooling reconstructs the actual source casting");
      final expected = 240.0 * 180 * 100 - 100 * 80 * 60 - Math.PI * 15 * 15 * 18;
      check(Math.abs(review.sourceVolumeMm3 - expected) < 1e-5,
        "Resin retains the corners outside cylindrical steel; no rectangular stock envelope removes them");
    } catch (error:Exception) {
      P.setGeometry(previous);
      throw error;
    }
    P.setGeometry(previous);
  }

  public static function main():Void {
    roundInsert();
    RegionCorePlannerTests.run();
    DraftedCorePlannerTests.run();
    var d = SinglePocketSetup.document(18, false, true);
    final f0 = d.input.features.filter(feature -> feature.id == "pocket")[0];
    final feature = withFeature(f0,
      materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
      null, null,
      {degrees: 2, axis: {x: 0, y: 0, z: 1}});
    d = withDoc(d, withInput(d.input, null, [feature], []));
    ToolingTestRules.set(d,
      feature.id,
      materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer,
      0,
      {x: 0, y: 0, z: -1});
    d = withDoc(d, null, withSetup(d.setup, ToolingCodec.inputFingerprint(d.input)));
    final options:CastingMoldOptions = {
      replicationJigs: [],
      foundationJointProcesses: [],
      precision: [],
      compaction: {
        method: CompactionMethod.Undeclared,
        bedInterfaceReference: null,
        frequencyHz: null,
        amplitudeMm: null,
        durationSeconds: null,
        evidence: []
      },
      serviceOrientation: d.setup.sourceToMold,
      overlapRule: OverlapRule.ReservedThenPriority,
      liftingEvidence: []
    };
    final previous = P.geometry;
    try {
      final plan = materia.machine.tooling.CastingMoldCad.plan(d, options);
      check(plan.formers.length == 1
        && plan.formers[0].volume.regions.length == 1 && plan.formers[0].volume.pieces.length == 0,
        "drafted former uses exact allocated source geometry rather than a stock box");
      check(!plan.changeRequests.any(request -> request.blockingChecks.contains("tooling.former.draft.pocket")),
        "positive aligned draft clears its release change request");
      check(plan.validation.count(record -> record.rule == "tooling.former.draft.pocket"
        && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
        "source draft has an explicit passing rule");
      final sections = materia.machine.tooling.ToolingSectionReview.build(plan);
      check(sections.records.length == plan.formers.length + plan.fixtures.length
        && !sections.validation.any(record -> record.status
        != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass),
        "every finished tooling member has exact source-bound section drawing evidence: "
        + ToolingCodec.canonical(sections.validation));
      check(ToolingCodec.canonical(materia.machine.tooling.ToolingSectionReview.record(sections,
        plan.sourceFingerprint)) == ToolingCodec.canonical(materia.machine.tooling.ToolingSectionReview
        .record(materia.machine.tooling.ToolingSectionReview.build(plan),
        plan.sourceFingerprint)),
        "rebuilding a drawing report preserves its exact records and fingerprint");
      P.setGeometry(null);
      final review = materia.machine.tooling.CastingMoldCad.review(plan);
      for (name in ["reconstruction", "coverage", "assembly-graph", "demolding-graph"]) {
        check(review.validation.count(record -> record.rule == "tooling.cad." + name
          && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
          "drafted mold passes exact " + name);
      }
      final baseProcessSpec = SpecFixtures.process();
      final processSpec:materia.tooling.process.CastingProcessSpec = {
        id: baseProcessSpec.id,
        revision: baseProcessSpec.revision,
        recipeFingerprint: ToolingCodec.recipeFingerprint(d.recipe),
        pourRateMm3PerSecond: baseProcessSpec.pourRateMm3PerSecond,
        maximumAirEscapeWidthMm: baseProcessSpec.maximumAirEscapeWidthMm,
        mixComposition: baseProcessSpec.mixComposition,
        mixer: baseProcessSpec.mixer,
        castability: baseProcessSpec.castability,
        compound: baseProcessSpec.compound
      };
      final castability = materia.tooling.process.CastabilityAnalysis.analyze(d,
        processSpec,
        {
          fill: null,
          sections: null,
          expectedSourceFingerprint: CastingMoldPlanner.fingerprint(plan),
          expectedProcessFingerprint: "draft-release-fixture",
          plannerChecks: plan.validation
        });
      check(castability.validation.count(row -> row.rule == "tooling.former.draft.pocket"
        && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
        "a real drafted former retains its passing source-release finding without orthogonal sections");
      check(!castability.proposals.any(proposal -> proposal.action
        == materia.tooling.process.CastabilityAnalysis.CastabilityAction.SplitOrSacrificial
        && proposal.sourceIds.contains("pocket")),
        "a natively verified drafted former does not receive an obsolete unsupported-draft suggestion");
      var rounded = ToolingCodec.copy(d);
      final ri0 = rounded.input.features[0];
      final roundedInput = withInput(rounded.input, null,
        [withFeature(ri0, null, null, null, null, 8)].concat(rounded.input.features.slice(1)));
      rounded = withDoc(rounded, roundedInput, withSetup(rounded.setup, ToolingCodec.inputFingerprint(roundedInput)));
      final roundedReview = materia.machine.tooling.CastingMoldCad.review(P.plan(rounded, options));
      check(roundedReview.symmetricDifferenceMm3 < 1e-5
        && roundedReview.validation.count(record -> record.rule == "tooling.cad.demolding-graph"
        && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
        "rounded drafted walls retain exact conical surfaces through reconstruction and withdrawal");
      var mixed = SinglePocketSetup.document(18, false, true);
      final me0 = mixed.input.envelope[0];
      final mixedEnv:Array<materia.casting.CastingPrism> = [{
        id: me0.id,
        profile: [
          {x: -200.0, y: -90.0},
          {x: 200.0, y: -90.0},
          {x: 200.0, y: 90.0},
          {x: -200.0, y: 90.0}
        ],
        height: me0.height,
        pose: me0.pose
      }].concat(mixed.input.envelope.slice(1));
      final mixedFeatures = [for (value in mixed.input.features)
        value.id == "pocket" ? withFeature(value,
        materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
        null, null,
        {degrees: 2, axis: value.draft.axis}) : value];
      mixedFeatures.push(materia.casting.CastingPatterns.box("fill-core",
        materia.casting.CastingFeature.CastingFeatureKind.Lightening,
        [materia.casting.CastingPatterns.face("body.z-min")],
        100,
        160,
        31, {
          x: -140,
          z: -1
        }));
      final mr = mixed.recipe;
      final mixedInput = withInput(mixed.input, mixedEnv, mixedFeatures);
      mixed = withDoc(mixed, mixedInput, withSetup(mixed.setup, ToolingCodec.inputFingerprint(mixedInput)), {
        former: mr.former,
        featureRules: materia.tooling.casting.CastingStrategies
          .snapshotRules(materia.cad.parametric.DocumentCodec
          .parseJsonValue(ToolingCodec.canonical(d.recipe.featureRules))),
        designReview: mr.designReview,
        id: mr.id,
        revision: mr.revision,
        panel: mr.panel,
        core: mr.core,
        jointClearance: mr.jointClearance,
        jointLiningAllowance: mr.jointLiningAllowance,
        jointMachiningAllowance: mr.jointMachiningAllowance,
        hardware: mr.hardware,
        coreWireAxis: mr.coreWireAxis,
        adhesiveLineThickness: mr.adhesiveLineThickness,
        mixDensityKgM3: mr.mixDensityKgM3,
        steelDensityKgM3: mr.steelDensityKgM3,
        handlingLoadFactor: mr.handlingLoadFactor,
        linerThickness: mr.linerThickness,
        routerDiameter: mr.routerDiameter,
        minimumLigament: mr.minimumLigament,
        resinSpec: mr.resinSpec,
        releaseSystem: mr.releaseSystem,
        adhesiveSpec: mr.adhesiveSpec,
        processEvidence: mr.processEvidence
      });
      final baseMixedOptions = materia.tooling.casting.CastingMoldPlan.MoldOptions.copy(options);
      final mixedOptions:CastingMoldOptions = {
        foundationJointProcesses: baseMixedOptions.foundationJointProcesses,
        replicationJigs: baseMixedOptions.replicationJigs,
        precision: [for (insert in mixed.input.inserts) {
          insertId: insert.id, jigReference: null,
          masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null, evidence: []
        }],
        compaction: baseMixedOptions.compaction,
        serviceOrientation: baseMixedOptions.serviceOrientation,
        overlapRule: baseMixedOptions.overlapRule,
        liftingEvidence: baseMixedOptions.liftingEvidence
      };
      final mixedPlan = P.plan(mixed, mixedOptions);
      check(mixedPlan.fixtures.length == 1 && mixedPlan.cores.length == 1
        && mixedPlan.formers.count(former -> former.volume.regions.length > 0) == 1,
        "the shared planner combines exact drafted formers with source-thread fixtures and box EPS");
      final mixedReview = materia.machine.tooling.CastingMoldCad.review(mixedPlan);
      check(mixedReview.symmetricDifferenceMm3 < 1e-5, "mixed tooling reconstructs the actual source casting");
      check(mixedReview.validation.count(record -> record.rule == "tooling.cad.demolding-graph"
        && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
        "mixed drafted formers and fixtures pass complete demolding sweeps");
      sideFormers(options);
      var oblique = ToolingCodec.copy(d);
      final oi0 = oblique.input.features[0];
      final obliqueInput = withInput(oblique.input, null,
        [withFeature(oi0, null, null, null, {degrees: oi0.draft.degrees, axis: {x: 0.6, y: 0, z: 0.8}})]
        .concat(oblique.input.features.slice(1)));
      oblique = withDoc(oblique, obliqueInput, withSetup(oblique.setup, ToolingCodec.inputFingerprint(obliqueInput)));
      final declined = P.assess(oblique, options);
      check(declined.plan == null && declined.validation.count(record -> record.status
        == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
        && record.affectedIds.contains("pocket")) == 1,
        "an unrealized oblique draft remains Unsupported by feature ID with the native bridge enabled");
      var flat = ToolingCodec.copy(d);
      final fi0 = flat.input.features[0];
      final flatInput = withInput(flat.input, null,
        [withFeature(fi0, null, null, null, {degrees: 0, axis: fi0.draft.axis})]
        .concat(flat.input.features.slice(1)));
      flat = withDoc(flat, flatInput, withSetup(flat.setup, ToolingCodec.inputFingerprint(flatInput)));
      check(P.plan(flat,
        options).changeRequests.count(request -> request.blockingChecks.contains("tooling.former.draft.pocket")) == 1,
        "removing source draft restores its release request");
    } catch (error:Exception) {
      P.setGeometry(previous);
      throw error;
    }
    P.setGeometry(previous);
    println("RegionMoldPlannerTests: " + assertions + " assertions passed");
  }
}
