import materia.casting.CastingFeature.CastingGeometrySolid;
import materia.casting.CastingProfiles as Profiles;
import materia.fabrication.testing.SpecFixtures;
import materia.fabrication.testing.ToolingTestRules;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.CastabilityAnalysis;
import materia.tooling.process.CastingProcessSpec;
import materia.tooling.process.CastingProcessSpec.ProcessSpecs;
import materia.tooling.process.FillAnalysis;
import materia.tooling.process.OrthogonalSections;

private typedef SpecPatch = {
  var ?recipeFingerprint:String;
  var ?maximumAirEscapeWidthMm:Float;
  var ?clearAirEscape:Bool;
  var ?mixComposition:materia.tooling.process.PourPlanning.MixComposition;
  var ?castability:CastabilityLimits;
  var ?compound:CompoundDatasheet;
}

class CastabilityTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }

  static function box(x:Float, z:Float, width:Float, depth:Float, height:Float):MoldBox return {
    x: x,
    y: 0,
    z: z,
    width: width,
    depth: depth,
    height: height
  };

  static function status(r:CastabilityReport, rule:String):String {
    final rows = r.validation.filter(v -> v.rule == rule);
    check(rows.length == 1, "one finding per rule: " + rule);
    return rows[0].status;
  }

  static function withDoc(d:materia.tooling.ToolingDocument,
      ?input:materia.tooling.casting.CastingToolingInput,
      ?setup:materia.tooling.casting.CastingSetup,
      ?recipe:materia.tooling.ToolingRecipe):materia.tooling.ToolingDocument return {
        input: input ?? d.input,
        setup: setup ?? d.setup,
        recipe: recipe ?? d.recipe
      };
  static function withSetup(s:materia.tooling.casting.CastingSetup,
      sourceFingerprint:String):materia.tooling.casting.CastingSetup return {
        id: s.id,
        revision: s.revision,
        sourceFingerprint: sourceFingerprint,
        sourceToMold: s.sourceToMold,
        fillHeightMm: s.fillHeightMm,
        freeboardMm: s.freeboardMm
      };
  static function withInput(i:materia.tooling.casting.CastingToolingInput,
      ?envelope:Array<materia.casting.CastingPrism>):materia.tooling.casting.CastingToolingInput return {
        id: i.id,
        revision: i.revision,
        lengthUnit: i.lengthUnit,
        datumScheme: i.datumScheme,
        interfaceContext: i.interfaceContext,
        interfaces: i.interfaces,
        envelope: envelope ?? i.envelope,
        features: i.features,
        postCureInserts: i.postCureInserts,
        liftingPoints: i.liftingPoints,
        inserts: i.inserts
      };
  static function withRecipe(r:materia.tooling.ToolingRecipe,
      ?designReview:materia.tooling.ToolingRecipe.CastingReviewLimits,
      ?steelDensityKgM3:Float):materia.tooling.ToolingRecipe return {
        former: r.former,
        featureRules: r.featureRules,
        designReview: designReview ?? r.designReview,
        id: r.id,
        revision: r.revision,
        panel: r.panel,
        core: r.core,
        jointClearance: r.jointClearance,
        jointLiningAllowance: r.jointLiningAllowance,
        jointMachiningAllowance: r.jointMachiningAllowance,
        hardware: r.hardware,
        coreWireAxis: r.coreWireAxis,
        adhesiveLineThickness: r.adhesiveLineThickness,
        mixDensityKgM3: r.mixDensityKgM3,
        steelDensityKgM3: steelDensityKgM3 ?? r.steelDensityKgM3,
        handlingLoadFactor: r.handlingLoadFactor,
        linerThickness: r.linerThickness,
        routerDiameter: r.routerDiameter,
        minimumLigament: r.minimumLigament,
        resinSpec: r.resinSpec,
        releaseSystem: r.releaseSystem,
        adhesiveSpec: r.adhesiveSpec,
        processEvidence: r.processEvidence
      };
  static function withReview(r:materia.tooling.ToolingRecipe.CastingReviewLimits,
      ?minimumCornerRadiusMm:Float, ?minimumInsertCoverMm:Float, ?minimumInsertEdgeMm:Float,
      ?minimumFixingAccessMm:Float,
      ?minimumLiftingPoints:Int):materia.tooling.ToolingRecipe.CastingReviewLimits return {
        minimumCornerRadiusMm: minimumCornerRadiusMm ?? r.minimumCornerRadiusMm,
        minimumInsertCoverMm: minimumInsertCoverMm ?? r.minimumInsertCoverMm,
        minimumInsertEdgeMm: minimumInsertEdgeMm ?? r.minimumInsertEdgeMm,
        minimumFixingAccessMm: minimumFixingAccessMm ?? r.minimumFixingAccessMm,
        minimumLiftingPoints: minimumLiftingPoints ?? r.minimumLiftingPoints,
        removalClearanceMm: r.removalClearanceMm
      };
  static function withFeature(f:materia.casting.CastingFeature,
      ?solid:CastingGeometrySolid, ?cornerRadius:Float):materia.casting.CastingFeature return {
        id: f.id,
        kind: f.kind,
        geometry: solid != null ? {solid: solid, pose: f.geometry.pose} : f.geometry,
        openings: f.openings,
        draft: f.draft,
        cornerRadius: cornerRadius ?? f.cornerRadius,
        owner: f.owner,
        adjustable: f.adjustable
      };
  static function withSpec(s:CastingProcessSpec, patch:SpecPatch):CastingProcessSpec return {
    id: s.id,
    revision: s.revision,
    recipeFingerprint: patch.recipeFingerprint ?? s.recipeFingerprint,
    pourRateMm3PerSecond: s.pourRateMm3PerSecond,
    maximumAirEscapeWidthMm: patch.clearAirEscape == true
      ? null : (patch.maximumAirEscapeWidthMm ?? s.maximumAirEscapeWidthMm),
    mixComposition: patch.mixComposition ?? s.mixComposition,
    mixer: s.mixer,
    castability: patch.castability ?? s.castability,
    compound: patch.compound ?? s.compound
  };
  static function withCastability(c:CastabilityLimits, ?maximumAggregateSizeMm:Float,
      ?setAggregate:Bool, ?minimumPassageAggregateRatio:Float,
      ?setRatio:Bool):CastabilityLimits return {
        maximumAggregateSizeMm: setAggregate == true ? maximumAggregateSizeMm : c.maximumAggregateSizeMm,
        minimumPassageAggregateRatio: setRatio == true ? minimumPassageAggregateRatio : c.minimumPassageAggregateRatio,
        minimumWallAggregateRatio: c.minimumWallAggregateRatio,
        steelAggregateMarginMm: c.steelAggregateMarginMm,
        steelSpacingAggregateRatio: c.steelSpacingAggregateRatio,
        evidence: c.evidence
      };
  static function withCompound(c:CompoundDatasheet,
      ?reference:materia.casting.CastingInput.CastingTextInput,
      ?thickness:CompoundThicknessLimit,
      ?maximumMassPerLiftKg:materia.casting.CastingInput):CompoundDatasheet return {
        reference: reference ?? c.reference,
        thickness: thickness ?? c.thickness,
        maximumMassPerLiftKg: maximumMassPerLiftKg ?? c.maximumMassPerLiftKg
      };
  static function withSections(r:OrthogonalSections.OrthogonalSectionReport, ?sourceFingerprint:String,
      ?junction:materia.tooling
    .process.JunctionThickness.JunctionThicknessReport):OrthogonalSections.OrthogonalSectionReport return {
      sourceFingerprint: sourceFingerprint ?? r.sourceFingerprint,
      geometryFingerprint: r.geometryFingerprint,
      spans: r.spans,
      mixVolumeMm3: r.mixVolumeMm3,
      coveredVolumeByAxisMm3: r.coveredVolumeByAxisMm3,
      maximumInscribedThicknessMm: r.maximumInscribedThicknessMm,
      junction: junction ?? r.junction,
      validation: r.validation
    };
  static function withFillSource(f:FillAnalysis.FillReport,
      sourceFingerprint:String):FillAnalysis.FillReport return {
        sourceFingerprint: sourceFingerprint,
        processFingerprint: f.processFingerprint,
        model: f.model,
        criticalHeightsMm: f.criticalHeightsMm,
        totalMixVolumeMm3: f.totalMixVolumeMm3,
        geometricResinVolumeMm3: f.geometricResinVolumeMm3,
        openFillAreaMm2: f.openFillAreaMm2,
        openFillGeometry: f.openFillGeometry,
        levels: f.levels,
        trappedPockets: f.trappedPockets,
        validation: f.validation
      };

  static function liftingLocations():Void {
    var d = ToolingTests.fixture();
    d = withDoc(d, null, null, withRecipe(d.recipe, withReview(d.recipe.designReview, null, null, null, null, 4)));
    d = withDoc(d, null, withSetup(d.setup, ToolingCodec.inputFingerprint(d.input)));
    final report = CastabilityAnalysis.sourceReview(d);
    final locations = report.proposals.filter(proposal -> proposal.action == DeclareLiftingPoint);
    check(locations.length == 4, "missing lifting connections get a complete CoM-based review pattern");
    materia.tooling.casting.CastingMoldPlanner.envelope(d);
    final moments = materia.tooling.casting.CastHandling.moments(d);
    var x = 0.0;
    var y = 0.0;
    for (location in locations) {
      if (location.point == null) throw "Missing lifting candidate point";
      final point:{x:Float, y:Float, z:Float} = location.point ?? throw Exception("Missing location point");
      check(Math.isFinite(point.x + point.y + point.z) && location.instruction.contains("nominal casting mass"),
        "each candidate names its source position and nominal mass basis");
      x += point.x;
      y += point.y;
    }
    check(Math.abs(x / locations.length - moments.centerOfMassMoldMm.x) < 1e-8
      && Math.abs(y / locations.length - moments.centerOfMassMoldMm.y) < 1e-8,
      "candidate pattern surrounds the density-weighted casting CoM");
    final original = x / locations.length;
    d = withDoc(d, null, null, withRecipe(d.recipe, null, d.recipe.steelDensityKgM3 * 2));
    final shifted =
      CastabilityAnalysis.sourceReview(d).proposals.filter(proposal -> proposal.action == DeclareLiftingPoint);
    var moved = 0.0;
    for (location in shifted) {
      if (location.point == null) throw "Missing shifted lifting candidate";
      final point:{x:Float, y:Float, z:Float} = location.point ?? throw Exception("Missing location point");
      moved += point.x;
    }
    check(Math.abs(moved / shifted.length - original) > 1e-3,
      "a changed steel mass shifts the lifting pattern, not just its label");
    rejects(() -> CastabilityAnalysis.apply(d,
      shifted[0]), "Unmapped or stale source proposal");
  }

  static function authoredProfileCorners():Void {
    final semicircle = [Profiles.arc(0, 0, 40, -Math.PI / 2, Math.PI), Profiles.line({x: 0, y: 40}, {x: 0, y: -40})];
    final cases = [
      {solid: Cut(materia.casting.CastingSolid.Box(100, 80, 61)), rounding: 6.0, measured: 6.0},
      {solid: Prism(Profiles.roundedRectangle(-50, -40, 100, 80, 6), 61), rounding: 0.0, measured: 6.0},
      {solid: Prism(Profiles.roundedRectangle(-50, -40, 100, 80, 2), 61), rounding: 0.0, measured: 2.0},
      {solid: Prism(Profiles.rectangle(-50, -40, 100, 80), 61), rounding: 0.0, measured: 0.0},
      {solid: Cut(materia.casting.CastingSolid.Cylinder(20, 61)), rounding: 0.0, measured: 10.0},
      {solid: Prism(semicircle, 61), rounding: 0.0, measured: 0.0}
    ];
    for (sample in cases) {
      var document = ToolingTests.fixture();
      document = withDoc(document, null, null,
        withRecipe(document.recipe, withReview(document.recipe.designReview, 4)));
      var pocketIdx = -1;
      for (i in 0...document.input.features.length) {
        if (document.input.features[i].id == "pocket") pocketIdx = i;
      }
      document.input.features[pocketIdx] = withFeature(document.input.features[pocketIdx], sample.solid,
        sample.rounding);
      document = withDoc(document, null, withSetup(document.setup, ToolingCodec.inputFingerprint(document.input)));
      final report = CastabilityAnalysis.sourceReview(document);
      final radius = report.metrics.minimumCornerRadiusMm;
      check(radius != null && Math.abs(radius - sample.measured) < 1e-7,
        "source screening measures authored line/arc corners rather than the optional implicit-filleting parameter");
      final rows = report.validation.filter(row -> row.rule == "process.level1.corner-radius.pocket");
      check(rows.length == 1
        && rows[0].status == (sample.measured >= 4 ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
        : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
        "the existing corner-radius rule tests actual curvature and detects sharp arc-to-line joints");
    }
  }

  static function nonBoxReports():Void {
    var document = ToolingTests.fixture();
    document = withDoc(document, null, null,
      withRecipe(document.recipe, withReview(document.recipe.designReview, null, 1, 0, 1, 4)));
    final baseline = CastabilityAnalysis.sourceReview(document);
    var pocketIdx = -1;
    for (i in 0...document.input.features.length) {
      if (document.input.features[i].id == "pocket") pocketIdx = i;
    }
    document.input.features[pocketIdx] = withFeature(document.input.features[pocketIdx], null, 4);
    document = withDoc(document, null, withSetup(document.setup, ToolingCodec.inputFingerprint(document.input)));
    final before = ToolingCodec.canonical(document);
    var spec = SpecFixtures.process();
    spec = withSpec(spec, {
      recipeFingerprint: ToolingCodec.recipeFingerprint(document.recipe),
      castability: withCastability(spec.castability, 4, true, 3, true),
      compound: withCompound(spec.compound, null, CompoundThicknessLimit.Section(30))
    });
    final source = ToolingCodec.documentFingerprint(document);
    final process = "partial-process";
    var fill = FillAnalysis.analyze(document.input.id,
      [box(0, 0, 2, 2, 10), box(2, 0, 2, 2, 2), box(4, 0, 4, 2, 6)],
      [{id: "pocket", box: box(4, 6, 4, 2, 4)}],
      10,
      {
        sourceFingerprint: source,
        processFingerprint: process,
        densityKgM3: 2400,
        gravityMps2: 10,
        pourRateMm3PerSecond: null,
        maximumAirEscapeWidthMm: 100
      });
    final report = CastabilityAnalysis.analyze(document, spec, {
      fill: fill,
      sections: null,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: process
    });
    check(report.minimumOpposingFaceSpanMm == null && report.maximumInscribedThicknessMm == null
      && report.maximumDiameterLowerMm == null && report.maximumDiameterUpperMm == null,
      "missing section geometry supplies no invented scalar measurements");
    for (rule in ["process.castability.minimum-passage"]) {
      check(status(report, rule) == "unsupported", "a declared limit does not qualify missing geometry: " + rule);
      final row = report.validation.filter(row -> row.rule == rule)[0];
      check(row.affectedIds.length == 1 && row.affectedIds[0] == "pocket",
        "unsupported measurements name the source feature rather than a body bound");
    }
    check(status(report, "process.level1.lifting-points") == "fail",
      "a non-box cavity cannot hide missing typed lifting connections");
    for (name in ["insert-edge", "insert-cover", "fixing-access"]) {
      check(status(report,
        "process.level1." + name + ".seat") == "pass",
        "a curved pocket does not suppress independent exact insert checks: " + name);
    }
    check(report.designMetrics.minimumInsertEdgeMm == baseline.metrics.minimumInsertEdgeMm
      && report.designMetrics.minimumEmbeddedDepthMm == baseline.metrics.minimumEmbeddedDepthMm
      && report.designMetrics.minimumFixingAccessLandMm == baseline.metrics.minimumFixingAccessLandMm,
      "independent box-stock measurements are unchanged by an unrelated curved cavity");
    final vent = report.proposals.filter(proposal -> proposal.action == RouteVent);
    check(vent.length == 1 && vent[0].point != null, "partial fill keeps its vent position");
    final ventPoint:{x:Float, y:Float, z:Float} = vent[0].point ?? throw Exception("Missing vent point");
    check(vent[0].sourceIds[0] == "pocket" && ventPoint.z == 6,
      "exact fill evidence retains its owned vent proposal without orthogonal sections");
    check(report.validation.count(row -> row.rule == vent[0].rule && row.status == "fail") == 1,
      "retaining a vent suggestion never clears the actual trapped-air failure");
    final sourceOnly = CastabilityAnalysis.analyze(document, spec, {
      fill: null,
      sections: null,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: process
    });
    check(sourceOnly.sourceFingerprint == source && sourceOnly.processFingerprint == process
      && !sourceOnly.proposals.any(proposal -> proposal.action == RouteVent),
      "an unavailable fill report keeps source checks without inventing pockets or vent locations");
    check(ToolingCodec.canonical(document) == before,
      "partial geometry screening leaves authored source facts unchanged");
    document.input.features.reverse();
    document.recipe.featureRules.reverse();
    check(ToolingCodec.canonical(CastabilityAnalysis.analyze(document, spec, {
      fill: fill,
      sections: null,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: process
    })) == ToolingCodec.canonical(report),
      "partial reports and proposal IDs do not depend on feature order");
    rejects(() -> CastabilityAnalysis.analyze(document, spec, {
      fill: fill,
      sections: null,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: "stale"
    }),
      "Mismatched castability fill process");
    var curvedBody = ToolingCodec.copy(document);
    curvedBody = withDoc(curvedBody,
      withInput(curvedBody.input, materia.casting.CastingEnvelope.build(200, 180, 100, 10)));
    curvedBody = withDoc(curvedBody, null,
      withSetup(curvedBody.setup, ToolingCodec.inputFingerprint(curvedBody.input)));
    final sourceChecks = CastabilityAnalysis.sourceReview(curvedBody);
    for (name in ["insert-edge", "insert-cover"]) {
      check(sourceChecks.validation.count(row -> row.rule == "process.level1." + name + ".seat"
        && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
        "a chamfered body does not receive a bounding-box insert measurement: " + name);
    }
    check(sourceChecks.metrics.minimumInsertEdgeMm == null && sourceChecks.metrics.minimumEmbeddedDepthMm == null
      && sourceChecks.metrics.minimumFixingAccessLandMm == baseline.metrics.minimumFixingAccessLandMm,
      "unsupported body measurements stay null while the actual insert's fixing land stays measured");
    check(sourceChecks.validation.count(row -> row.rule == "process.level1.lifting-points"
      && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) == 1,
      "non-rectangular bodies retain their typed lifting-point rule");
    fill = withFillSource(fill, "stale");
    rejects(() -> CastabilityAnalysis.analyze(document, spec, {
      fill: fill,
      sections: null,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: process
    }),
      "Mismatched castability section/fill source");
  }

  public static function run(p:CastingMoldPlan, raw:CastingProcessSpec):Void {
    liftingLocations();
    authoredProfileCorners();
    nonBoxReports();
    var d = ToolingCodec.copy(p.document);
    var s = ProcessSpecs.copy(raw);
    s = withSpec(s, {
      recipeFingerprint: ToolingCodec.recipeFingerprint(d.recipe),
      maximumAirEscapeWidthMm: 100,
      castability: {
        maximumAggregateSizeMm: 4,
        minimumPassageAggregateRatio: 3,
        minimumWallAggregateRatio: 5,
        steelAggregateMarginMm: 5,
        steelSpacingAggregateRatio: 4.0 / 3.0,
        evidence: ["fixture-assumption-not-qualified"]
      },
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Section(30))
    });
    final source = ToolingCodec.documentFingerprint(d);
    final owner = d.input.features.filter(feature -> feature.kind
      != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess)[0].id;
    function analyze(region:Array<MoldBox>, ?boundaries:Array<FillBoundary>):CastabilityReport {
      s = withSpec(s, {recipeFingerprint: ToolingCodec.recipeFingerprint(d.recipe)});
      if (boundaries == null) boundaries = [];
      var fillHeight = 0.0;
      for (b in region) fillHeight = Math.max(fillHeight, b.z + b.height);
      final fill = FillAnalysis.analyze(d.input.id,
        region,
        boundaries,
        fillHeight,
        {
          sourceFingerprint: source,
          processFingerprint: "process",
          densityKgM3: 2400,
          gravityMps2: 10,
          pourRateMm3PerSecond: null,
          maximumAirEscapeWidthMm: s.maximumAirEscapeWidthMm
        });
      final sections = OrthogonalSections.analyze(d.input.id, source, region, boundaries);
      return CastabilityAnalysis.analyze(d, s, {
        fill: fill,
        sections: sections,
        expectedSourceFingerprint: source,
        expectedProcessFingerprint: "process",
        plannerChecks: p.validation
      });
    }
    final slender = analyze([box(0, 0, 100, 60, 20)], [{id: owner, box: box(0, 20, 100, 60, 10)}]);
    check(status(slender, "process.castability.minimum-passage") == "pass", "sufficient passage passes");
    check(slender.maximumInscribedThicknessMm == 20, "rectangular thickness uses shortest dimension");
    final thin = analyze([box(0, 0, 100, 60, 8)], [{id: owner, box: box(0, 8, 100, 60, 10)}]);
    check(status(thin, "process.castability.minimum-passage") == "fail", "aggregate-based narrow passage fails");
    final widen =
      thin.proposals.filter(v -> v.action == WidenPassage && v.rule == "process.castability.minimum-passage");
    check(widen.length == 1 && widen[0].sourceIds.contains(owner), "narrow passage reports source feature");
    check(widen[0].measuredMm == 8 && widen[0].targetMm == 12 && widen[0].axis == Z,
      "proposal carries exact dimension and target");
    final proposalRegion:MoldBox = widen[0].region ?? throw Exception("Missing proposal region");
    check(proposalRegion.height == 8 && widen[0].owner == DesignReview,
      "source proposal has mold-space location and owner");
    final atLimit = analyze([box(0, 0, 100, 60, 12)], [{id: owner, box: box(0, 12, 100, 60, 10)}]);
    check(status(atLimit, "process.castability.minimum-passage") == "pass", "equality at aggregate limit passes");
    final thick = analyze([box(0, 0, 100, 60, 40)]);
    check(thick.maximumDiameterLowerMm != null && thick.maximumDiameterLowerMm > 30,
      "thick block exposes the datasheet section exceedance");
    check(thick.proposals.count(v -> v.action == ReduceSection && v.measuredMm == 40 && v.targetMm == 30) == 1,
      "thick section has concrete target without modifying source");
    final region = [box(0, 0, 2, 2, 10), box(2, 0, 2, 2, 2), box(4, 0, 4, 2, 6)];
    final boundaries = [{id: owner, box: box(4, 6, 4, 2, 4)}];
    final trapped = analyze(region, boundaries);
    final vents = trapped.proposals.filter(v -> v.action == RouteVent);
    check(vents.length == 1 && vents[0].sourceIds.contains(owner), "trapped air preserves source owner");
    final point:{x:Float, y:Float, z:Float} = vents[0].point ?? throw Exception("Missing location point");
    check(point.z == 6 && vents[0].owner == ToolingReview, "vent is a tooling-routing candidate at exact ceiling");
    check(trapped.validation.count(v -> v.rule == vents[0].rule && v.status == "fail") == 1,
      "vent suggestion never clears trap");
    check(trapped.maximumDiameterUpperMm != null && trapped.maximumDiameterUpperMm <= 30,
      "certified junction upper bound stays below the datasheet limit");
    check(!trapped.proposals.any(v -> v.action == AnalyzeJunction),
      "resolved geometry does not request an unsupported thickness algorithm");
    final before = ToolingCodec.canonical(trapped);
    region.reverse();
    check(ToolingCodec.canonical(analyze(region, boundaries)) == before,
      "geometry order does not change findings or proposal IDs");
    final vented = analyze(region.concat([box(6, 6, 2, 2, 4)]), boundaries);
    check(!vented.proposals.any(v -> v.action == RouteVent), "actual vent clears topology suggestion");
    s = withSpec(s, {maximumAirEscapeWidthMm: 1});
    final broad = analyze(region, boundaries);
    check(status(broad, "process.fill.air-escape-width") == "fail", "broad ceiling uses real fill rule");
    check(broad.proposals.count(v -> v.action == ReviewCeiling && v.sourceIds.contains(owner)) == 1,
      "broad ceiling suggestion retains feature IDs");
    final cross:Array<MoldBox> = [
      {x: -5, y: -1, z: -4, width: 10, depth: 2, height: 8},
      {x: -1, y: -5, z: -4, width: 2, depth: 10, height: 8}
    ];
    var crossSections = OrthogonalSections.analyze(d.input.id, source, cross, []);
    crossSections = withSections(crossSections, null, materia.tooling.process.JunctionThickness.analyze(d.input.id,
      source,
      cross,
      [],
      {diameterToleranceMm: 1e-8, maximumCells: 20}));
    FillAnalysis.analyze(d.input.id, cross, [], 4, {
      sourceFingerprint: source,
      processFingerprint: "process",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: null
    });
    final interval = crossSections.junction;
    final fabrication = SpecFixtures.fabrication();
    s = withSpec(s, {
      mixComposition: {
        reference: "interval fixture",
        compoundReference: fabrication.resinReference,
        ingredients: [{
          id: "resin",
          kind: materia.tooling.process.PourPlanning.MixIngredientKind.Resin,
          materialReference: "fixture",
          massFraction: 1
        }]
      },
      compound: withCompound(s.compound,
        materia.casting.CastingInput.CastingTextInput.Known(fabrication.resinReference),
        null,
        materia.casting.CastingInput.Known(1))
    });
    final timed = FillAnalysis.analyze(d.input.id, cross, [], 4, {
      sourceFingerprint: source,
      processFingerprint: "process",
      densityKgM3: 2400,
      gravityMps2: 10,
      pourRateMm3PerSecond: 1e9,
      maximumAirEscapeWidthMm: null
    });
    final pour = materia.tooling.process.PourPlanning.analyze(d.input.id,
      timed,
      s.mixComposition,
      {
        reference: "fixture",
        capacityKg: 1,
        mixingSeconds: 1,
        transferSeconds: 1,
        workingTimeSeconds: 10000,
        workingTimeReference: "fixture"
      });
    function compoundStatus():String return materia.tooling.process.CastingProcessAnalysis.compoundCheck(d.input.id,
      s,
      crossSections,
      pour,
      fabrication).status;
    s = withSpec(s, {
      compound: withCompound(s.compound, null,
        CompoundThicknessLimit.Section((interval.lowerDiameterMm + interval.upperDiameterMm) / 2))
    });
    check(compoundStatus() == "pending", "straddling section interval never accepts its midpoint");
    s = withSpec(s, {
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Section(interval.upperDiameterMm + 1))
    });
    check(compoundStatus() == "pass", "safe upper bound resolves the datasheet limit without convergence");
    s = withSpec(s, {
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Section(interval.lowerDiameterMm - 1))
    });
    check(compoundStatus() == "fail", "unsafe lower bound rejects without convergence");
    s = withSpec(s, {
      clearAirEscape: true,
      castability: withCastability(s.castability, null, true),
      compound: withCompound(s.compound, null, CompoundThicknessLimit.Unresolved("Compound section limit"))
    });
    final unknown = analyze([box(0, 0, 100, 60, 20)]);
    check(status(unknown, "process.castability.minimum-passage") == "pending", "unknown aggregate never passes");
    check(compoundStatus() == "pending", "unknown datasheet section limit never passes");
    check(status(unknown, "process.fill.air-escape-width") == "pending", "unknown ceiling rule remains pending");
    for (strategy in materia.tooling.casting.CastingStrategies.resolve(d)) {
      if (strategy.strategy == materia.tooling.casting.CastingSetup.CoreStrategy.SacrificialEPS) {
        check(unknown.proposals.count(v -> v.action == QualifyBreakout
          && v.sourceIds.contains(strategy.featureId)) == 1,
          "each EPS source has a physical breakout action");
      }
      else if (strategy.strategy == materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer) {
        final actual = p.validation.filter(v -> v.rule == "tooling.former.draft." + strategy.featureId);
        for (v in actual) {
          check(unknown.validation.count(row -> ToolingCodec.canonical(v) == ToolingCodec.canonical(row)) == 1,
            "rigid release reuses exact planner validation");
        }
      }
    }
    final unchanged = ToolingCodec.documentFingerprint(p.document);
    d.recipe.featureRules.reverse();
    d.input.features.reverse();
    check(ToolingCodec.canonical(analyze([box(0, 0, 100, 60, 20)])) == ToolingCodec.canonical(unknown),
      "source/setup member order does not change screening or proposal IDs");
    final unsupportedFeature = materia.tooling.casting.CastingStrategies.resolve(d)[0].featureId;
    d = ToolingTestRules.first(d, materia.tooling.casting.CastingSetup.CoreStrategy.Unsupported, null);
    final unsupported = analyze([box(0, 0, 100, 60, 20)]);
    check(status(unsupported, "process.castability.release." + unsupportedFeature) == "unsupported",
      "unsupported strategy remains an explicit blocker");
    check(unsupported.proposals.count(v -> v.action == SplitOrSacrificial
      && v.sourceIds.contains(unsupportedFeature)) == 1,
      "unsupported strategy gets a tooling action with its source ID");
    d = ToolingCodec.copy(p.document);
    s = withSpec(s, {recipeFingerprint: ToolingCodec.recipeFingerprint(d.recipe)});
    check(ToolingCodec.documentFingerprint(p.document) == unchanged,
      "screening and suggestions preserve the original source/setup");
    for (proposal in unknown.proposals) {
      check(unknown.validation.count(v -> v.rule == proposal.rule) == 1,
        "proposal references real finding");
    }
    final fill = FillAnalysis.analyze(d.input.id,
      [box(0, 0, 100, 60, 20)],
      [],
      20,
      {
        sourceFingerprint: source,
        processFingerprint: "process",
        densityKgM3: 2400,
        gravityMps2: 10,
        pourRateMm3PerSecond: null,
        maximumAirEscapeWidthMm: null
      });
    var sections = OrthogonalSections.analyze(d.input.id, "stale", [box(0, 0, 100, 60, 20)], []);
    rejects(() -> CastabilityAnalysis.analyze(d, s, {
      fill: fill,
      sections: sections,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: "process"
    }), "Mismatched castability");
    sections = withSections(sections, source);
    rejects(() -> CastabilityAnalysis.analyze(d, s, {
      fill: fill,
      sections: sections,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: "stale-process"
    }),
      "Mismatched castability fill process");
    var rawSpec = materia.casting.CastingRecordCodec.parseJsonValue(ToolingCodec.canonical(s));
    final badCast = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.field(rawSpec,
      "castability"), "maximumAggregateSizeMm", -1);
    rejects(() -> ProcessSpecs.fromRecord(materia.casting.CastingRecordCodec.withField(rawSpec, "castability",
      badCast)), "Invalid casting process number");
    final stripped = materia.casting.CastingRecordCodec.withoutField(materia.casting.CastingRecordCodec.field(rawSpec,
      "castability"), "minimumPassageAggregateRatio");
    rawSpec = materia.casting.CastingRecordCodec.withField(rawSpec, "castability", stripped);
    rejects(() -> ProcessSpecs.fromRecord(rawSpec), "Unexpected casting record fields");
    s = withSpec(s, {recipeFingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("stale")).toHex()});
    rejects(() -> CastabilityAnalysis.analyze(d, s, {
      fill: fill,
      sections: sections,
      expectedSourceFingerprint: source,
      expectedProcessFingerprint: "process",
      plannerChecks: p.validation
    }),
      "Stale castability recipe");
    println('CastabilityTests: $assertions assertions passed');
  }
}
