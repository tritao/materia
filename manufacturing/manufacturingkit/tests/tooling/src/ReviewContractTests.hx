import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.Box3;
import materia.casting.CastingFeature.CastingFeature;
import materia.casting.CastingFeature.CastingGeometry;
import materia.casting.CastingFeature.CastingOpening;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.casting.InsertSpec.InsertFinish;
import materia.casting.InterfaceRequirement;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingRecipe;
import materia.tooling.ToolingRecipe.CastingReviewLimits;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingValidation.FabricationReadiness;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldOptions;
import materia.tooling.casting.CastingMoldPlan.PrecisionInterface;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CastingSetup;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.tooling.export.FabricationSpec;
import materia.tooling.export.FabricationSpec.PlateSupport;
import materia.tooling.export.FabricationSpec.ResinSolvent;
import materia.tooling.export.ToolingFabrication;
import materia.tooling.export.ToolingLoads;
import materia.tooling.process.CastabilityAnalysis;
import materia.tooling.process.CastingProcessSpec;
import materia.tooling.process.FillAnalysis;
import materia.tooling.process.OrthogonalSections;

class ReviewContractTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }

  static function withFrameX(frame:AssemblyFrame, x:Float):AssemblyFrame return {
    x: x,
    y: frame.y,
    z: frame.z,
    qx: frame.qx,
    qy: frame.qy,
    qz: frame.qz,
    qw: frame.qw
  };

  static function withDocument(d:ToolingDocument,
      ?setup:CastingSetup,
      ?recipe:ToolingRecipe):ToolingDocument return {
        input: d.input,
        setup: setup == null ? d.setup : setup,
        recipe: recipe == null ? d.recipe : recipe
      };

  static function withSetup(d:ToolingDocument,
      ?sourceFingerprint:String,
      ?fillHeightMm:Float):ToolingDocument return withDocument(d, {
        id: d.setup.id,
        revision: d.setup.revision,
        sourceFingerprint: sourceFingerprint == null ? d.setup.sourceFingerprint : sourceFingerprint,
        sourceToMold: d.setup.sourceToMold,
        fillHeightMm: fillHeightMm == null ? d.setup.fillHeightMm : fillHeightMm,
        freeboardMm: d.setup.freeboardMm
      });

  static function withRefreshedFingerprint(d:ToolingDocument):ToolingDocument
    return withSetup(d, ToolingCodec.inputFingerprint(d.input));

  static function withRecipeLimits(d:ToolingDocument, limits:CastingReviewLimits):ToolingDocument {
    var r = d.recipe;
    return withDocument(d, null, {
      former: r.former,
      featureRules: r.featureRules,
      designReview: limits,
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
      steelDensityKgM3: r.steelDensityKgM3,
      handlingLoadFactor: r.handlingLoadFactor,
      linerThickness: r.linerThickness,
      routerDiameter: r.routerDiameter,
      minimumLigament: r.minimumLigament,
      resinSpec: r.resinSpec,
      releaseSystem: r.releaseSystem,
      adhesiveSpec: r.adhesiveSpec,
      processEvidence: r.processEvidence
    });
  }

  static function withLimits(l:CastingReviewLimits,
      ?minimumCornerRadiusMm:Float,
      ?minimumInsertCoverMm:Float,
      ?minimumInsertEdgeMm:Float,
      ?minimumFixingAccessMm:Float,
      ?minimumLiftingPoints:Int,
      ?removalClearanceMm:Float):CastingReviewLimits return {
        minimumCornerRadiusMm: minimumCornerRadiusMm == null ? l.minimumCornerRadiusMm : minimumCornerRadiusMm,
        minimumInsertCoverMm: minimumInsertCoverMm == null ? l.minimumInsertCoverMm : minimumInsertCoverMm,
        minimumInsertEdgeMm: minimumInsertEdgeMm == null ? l.minimumInsertEdgeMm : minimumInsertEdgeMm,
        minimumFixingAccessMm: minimumFixingAccessMm == null ? l.minimumFixingAccessMm : minimumFixingAccessMm,
        minimumLiftingPoints: minimumLiftingPoints == null ? l.minimumLiftingPoints : minimumLiftingPoints,
        removalClearanceMm: removalClearanceMm == null ? l.removalClearanceMm : removalClearanceMm
      };

  static function withInsert(ins:CastingToolingInsert,
      ?pose:AssemblyFrame,
      ?finish:InsertFinish,
      ?interfaces:Array<InterfaceRequirement>):CastingToolingInsert return {
        id: ins.id,
        body: ins.body,
        holes: ins.holes,
        origin: ins.origin,
        anchorage: ins.anchorage,
        interfaces: interfaces == null ? ins.interfaces : interfaces,
        material: ins.material,
        pose: pose == null ? ins.pose : pose,
        role: ins.role,
        label: ins.label,
        positionTolerance: ins.positionTolerance,
        finish: finish == null ? ins.finish : finish
      };

  static function withFeature(f:CastingFeature,
      ?geometry:CastingGeometry,
      ?openings:Array<CastingOpening>,
      ?cornerRadius:Float):CastingFeature return {
        id: f.id,
        kind: f.kind,
        geometry: geometry == null ? f.geometry : geometry,
        openings: openings == null ? f.openings : openings,
        draft: f.draft,
        cornerRadius: cornerRadius == null ? f.cornerRadius : cornerRadius,
        owner: f.owner,
        adjustable: f.adjustable
      };

  static function withPrecision(p:PrecisionInterface,
      ?jigReference:String,
      ?masterReference:String,
      ?releaseSpec:String,
      clearMaster:Bool = false,
      clearRelease:Bool = false):PrecisionInterface return {
        insertId: p.insertId,
        jigReference: jigReference == null ? p.jigReference : jigReference,
        masterReference: clearMaster ? null : (masterReference == null ? p.masterReference : masterReference),
        masterFlatnessMm: p.masterFlatnessMm,
        releaseSpec: clearRelease ? null : (releaseSpec == null ? p.releaseSpec : releaseSpec),
        holeProtectionReference: p.holeProtectionReference,
        evidence: p.evidence
      };

  static function withPlan(p:CastingMoldPlan,
      validation:Array<ToolingValidation>,
      fabrication:FabricationReadiness):CastingMoldPlan return {
        construction: p.construction,
        id: p.id,
        document: p.document,
        sourceFingerprint: p.sourceFingerprint,
        options: p.options,
        handling: p.handling,
        envelope: p.envelope,
        cavity: p.cavity,
        panels: p.panels,
        supportPanels: p.supportPanels,
        cores: p.cores,
        coreUnits: p.coreUnits,
        formers: p.formers,
        seals: p.seals,
        fixtures: p.fixtures,
        features: p.features,
        openings: p.openings,
        hardware: p.hardware,
        changeRequests: p.changeRequests,
        validation: validation,
        fabrication: fabrication
      };

  static function withSpec(s:FabricationSpec,
      ?solvent:ResinSolvent,
      ?compatibilityEvidence:Array<String>,
      ?plates:Array<PlateSupport>):FabricationSpec return {
        revision: s.revision,
        sheetMaterialId: s.sheetMaterialId,
        solvent: solvent == null ? s.solvent : solvent,
        adhesiveContainsEPS: s.adhesiveContainsEPS,
        resinReference: s.resinReference,
        compatibilityEvidence: compatibilityEvidence == null ? s.compatibilityEvidence : compatibilityEvidence,
        gravityMps2: s.gravityMps2,
        loadFactor: s.loadFactor,
        mixBearingStressMPa: s.mixBearingStressMPa,
        mixTensileStrengthMPa: s.mixTensileStrengthMPa,
        compactionPressurePa: s.compactionPressurePa,
        compactionEvidence: s.compactionEvidence,
        plates: plates == null ? s.plates : plates,
        braces: s.braces,
        fasteners: s.fasteners,
        coreRestraints: s.coreRestraints,
        rigidRestraints: s.rigidRestraints,
        blankMarginMm: s.blankMarginMm,
        blankKerfMm: s.blankKerfMm,
        couponClearancesMm: s.couponClearancesMm
      };

  static function withValidationSeverity(v:ToolingValidation, severity:ToolingSeverity):ToolingValidation return {
    rule: v.rule,
    affectedIds: v.affectedIds,
    status: v.status,
    severity: severity,
    message: v.message,
    evidence: v.evidence
  };

  static function withBox(b:Box3, y:Float, depth:Float):Box3 return {
    x: b.x,
    y: y,
    z: b.z,
    width: b.width,
    depth: depth,
    height: b.height
  };

  public static function run(p:CastingMoldPlan):Void {
    var o = MoldOptions.copy(p.options);
    var source = ToolingCodec.copy(p.document);
    source.input.inserts[0] = withInsert(source.input.inserts[0],
      null,
      materia.casting.InsertSpec.InsertFinish.ReplicatedAfterCasting);
    source = withRefreshedFingerprint(source);
    o.precision[0] = withPrecision(o.precision[0], null, null, null, true);
    check(CastingMoldPlanner.plan(source, o).validation.filter(v -> v.rule
      == "tooling.precision.replication." + o.precision[0].insertId && v.status == "pending").length == 1,
      "missing replication master has its explicit validation rule");
    var missing = CastingMoldPlanner.plan(source, o);
    var missingValidation = missing.validation.filter(v -> v.rule
      != "tooling.precision.replication." + o.precision[0].insertId);
    missing = withPlan(missing, missingValidation, ToolingReadiness.evaluate(missingValidation));
    rejects(() -> CastingMoldPlanner.validate(missing),
      "Replication requirement differs from source interfaces and process choices");
    var oldBase = materia.casting.CastingRecordCodec.parseJsonValue(ToolingCodec.canonical(o));
    var oldPrecision = materia.casting.CastingRecordCodec.array(oldBase, "precision");
    function withFirstPrecision(entry:Dynamic):std.json.JsonValue
      return materia.casting.CastingRecordCodec.withField(oldBase, "precision", [
        for (i in 0...oldPrecision.length) i == 0 ? entry : oldPrecision[i]
      ]);
    rejects(() -> MoldOptions.read(withFirstPrecision(materia.casting.CastingRecordCodec.withField(oldPrecision[0],
      "allowance", null))), "Invalid mold process record");
    rejects(() -> MoldOptions.read(withFirstPrecision(materia.casting.CastingRecordCodec.withField(oldPrecision[0],
      "route", "replicated"))), "Invalid mold process record");
    rejects(() -> MoldOptions.read(withFirstPrecision(materia.casting.CastingRecordCodec.withoutField(oldPrecision[0],
      "jigReference"))), "Invalid mold process record");
    o.precision[0] = withPrecision(o.precision[0], "synthetic-jig");
    check(MoldOptions.copy(o).precision[0].jigReference == "synthetic-jig",
      "jig reference is an explicit process choice");
    o.precision[0] = withPrecision(o.precision[0], null, "synthetic-master", "synthetic-release");
    check(CastingMoldPlanner.plan(source,
      o).validation.filter(v -> v.rule == "tooling.precision.replication." + o.precision[0].insertId).length == 0,
      "identified master and release clear only the replication prerequisites");
    source.input.inserts[0] = withInsert(source.input.inserts[0],
      null,
      materia.casting.InsertSpec.InsertFinish.AsSupplied);
    source = withRefreshedFingerprint(source);
    o.precision[0] = withPrecision(o.precision[0], null, null, null, true, true);
    check(CastingMoldPlanner.plan(source,
      o).validation.filter(v -> v.rule == "tooling.precision.replication." + o.precision[0].insertId).length == 0,
      "process options cannot introduce replication into an as-supplied source");
    var sourceInsert = withInsert(source.input.inserts[0], null, null, [{
      id: "replicated-plane",
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry
        .Plane(materia.assembly.AssemblyFrames.translation(0,
        0,
        21)),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.Replicated,
      allowanceMm: 1,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.JigMaster],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: []
    }]);
    source.input.inserts[0] = sourceInsert;
    check(materia.tooling.casting.InterfaceQualification.replicationRequirement(sourceInsert, o.precision[0]) != null,
      "explicit source interfaces require replication independently of the aggregate finish label");
    var raw = ToolingCodec.encode(p.document);
    check(raw.indexOf('"label"') >= 0 && raw.indexOf('"sourceRole"') < 0,
      "source labels are separate from required typed roles");
    var changed = ToolingCodec.copy(p.document);
    changed = withRecipeLimits(changed, withLimits(changed.recipe.designReview, null, null, 5));
    var constrained = CastabilityAnalysis.sourceReview(changed).proposals.filter(v -> v.rule
      == "process.level1.insert-edge.seat");
    check(constrained.length == 1 && constrained[0].proposedValue == null,
      "width proposals preserve explicitly declared body openings");
    // An independently authored inset seat permits width changes without changing openings.
    changed.input.inserts[0] = withInsert(changed.input.inserts[0],
      withFrameX(changed.input.inserts[0].pose, 78));
    for (i in 0...changed.input.features.length) if (changed.input.features[i].owner == "seat") {
      var recess = changed.input.features[i];
      changed.input.features[i] = withFeature(recess,
        {solid: recess.geometry.solid, pose: withFrameX(recess.geometry.pose, 78)},
        recess.openings.filter(opening -> opening.target != "body.x-max"));
      break;
    }
    changed = withRefreshedFingerprint(changed);
    var review = CastabilityAnalysis.sourceReview(changed);
    var proposals = review.proposals.filter(v -> v.rule == "process.level1.insert-edge.seat");
    check(proposals.length == 1
      && proposals[0].sourceParameterId == "input.inserts.seat.body.solid.width" && proposals[0].proposedValue == 34,
      "source-only edge review supplies a mapped width/value proposal");
    check(review.metrics.minimumInsertEdgeMm == 2 && review.metrics.minimumCornerRadiusMm == 0,
      "level-1 metrics retain actual source geometry");
    var accepted = CastabilityAnalysis.apply(changed, proposals[0]);
    var replanned = CastingMoldPlanner.plan(accepted, p.options);
    check(InsertBodies.box(replanned.document.input.inserts[0].body,
      "seat").width == 34 && replanned.sourceFingerprint != p.sourceFingerprint,
      "accepted source proposal updates linked recess and successfully replans");
    check(CastabilityAnalysis.sourceReview(accepted).validation.filter(v -> v.rule == "process.level1.insert-edge.seat"
      && v.status == "pass").length == 1,
      "accepted width change clears the actual source edge rule");
    rejects(() -> CastabilityAnalysis.apply(accepted, proposals[0]), "stale source proposal");
    var limits = ToolingCodec.copy(changed);
    limits = withRecipeLimits(limits, withLimits(limits.recipe.designReview, 2, 20, null, 20, 1, 0));
    limits = ToolingTestRules.first(limits,
      materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer,
      {x: 0, y: 0, z: -1});
    var levelOne = CastabilityAnalysis.sourceReview(limits);
    function sourceFinding(report:materia.tooling.process.CastabilityAnalysis.CastingDesignReport,
        rule:String,
        id:String,
        status:String):Void {
      var rows = report.validation.filter(row -> row.rule == "process.level1." + rule);
      check(rows.length == 1 && rows[0].status == status && rows[0].affectedIds.length == 1
        && rows[0].affectedIds[0] == id,
        "source-only " + rule + " reports " + status + " with its actual source ID");
    }
    for (row in [
      {rule: "corner-radius.pocket", id: "pocket"},
      {rule: "insert-cover.seat", id: "seat"},
      {rule: "insert-edge.seat", id: "seat"},
      {rule: "fixing-access.seat", id: "seat"},
      {rule: "lifting-points", id: limits.input.id}
    ]) sourceFinding(levelOne,
      row.rule,
      row.id,
      "fail");
    sourceFinding(levelOne, "removal-direction.pocket", "pocket", "pass");
    var passing = ToolingCodec.copy(accepted);
    passing = withRecipeLimits(passing, withLimits(passing.recipe.designReview, null, 9, null, 10, null, 0));
    passing = ToolingTestRules.first(passing,
      materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer,
      {x: 0, y: 0, z: 1});
    var positive = CastabilityAnalysis.sourceReview(passing);
    for (row in [
      {rule: "insert-cover.seat", id: "seat"},
      {rule: "insert-edge.seat", id: "seat"},
      {rule: "fixing-access.seat", id: "seat"},
      {rule: "removal-direction.pocket", id: "pocket"}
    ]) sourceFinding(positive,
      row.rule,
      row.id,
      "pass");
    var rounded = ToolingCodec.copy(passing);
    for (i in 0...rounded.input.features.length) if (rounded.input.features[i].id == "pocket") {
      rounded.input.features[i] = withFeature(rounded.input.features[i], null, null, 3);
      break;
    }
    rounded = withRefreshedFingerprint(withRecipeLimits(rounded, withLimits(rounded.recipe.designReview, 2)));
    sourceFinding(CastabilityAnalysis.sourceReview(rounded), "corner-radius.pocket", "pocket", "pass");
    var s = withSpec(FabricationTests.spec(), null, null, [{
      panelId: p.panels.members[0].panel.id,
      spanXmm: 100,
      spanYmm: 100,
      youngPa: 3e9,
      poisson: 0.3,
      allowableStressPa: 1e7,
      maximumDeflectionMm: 1,
      evidence: ["test"]
    }]);
    rejects(() -> ToolingLoads.report(p, s), "without structural model");
    var invalid = FillAnalysis.check("test.rule",
      [p.document.input.id],
      materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail,
      "test",
      []);
    invalid = withValidationSeverity(invalid, cast "unknown");
    rejects(() -> ToolingReadiness.evaluate([invalid]), "severity/status consistency");
    invalid = withValidationSeverity(invalid, materia.tooling.ToolingDiagnostic.ToolingSeverity.Info);
    rejects(() -> ToolingReadiness.evaluate([invalid]), "severity/status consistency");
    var lower = withSetup(ToolingCodec.copy(p.document), null, p.envelope.z + p.envelope.height / 2);
    check(CastingMoldPlanner.resinAtFill(lower).filter(b -> b.z + b.height > lower.setup.fillHeightMm + 1e-7).length
      == 0,
      "neutral datum/resin mask excludes material above fill height");
    var bridges = CastingMoldPlanner.plan(p.document, p.options);
    var firstCore = CastingMoldPlanner.plan(p.document, p.options).cores[0];
    var cavity = materia.tooling.casting.MoldCores.singleBox(firstCore.cavity, firstCore.id);
    var cy = cavity.y + cavity.depth / 2;
    cavity = withBox(cavity, cy - 100, 200);
    // Rebuild physical foam too: a larger cavity alone supplies no wider bond pad.
    var wider = materia.tooling.casting.MoldCoreLayers.box(cavity,
      "wide-core",
      p.document.recipe,
      materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge);
    bridges.cores.push(wider);
    materia.tooling.casting.CoreSupports.sharedBridges(bridges.cavity, bridges.document.recipe, bridges.cores, [], []);
    var foam = materia.tooling.casting.MoldCores
      .singleBox(materia.tooling.casting.MoldCores.layerRegion(bridges.cores[0].layers[0]),
      bridges.cores[0].id);
    check(Math.abs(bridges.cores[0].support.bridgeBondAreaMm2 - foam.width * foam.depth) < 1e-7,
      "a wider row beam never credits bond area beyond the smaller foam pad");
    var rigid = ToolingCodec.copy(p.document);
    for (strategy in materia.tooling.casting.CastingStrategies.resolve(rigid)) if (strategy.strategy
      == materia.tooling.casting.CastingSetup.CoreStrategy.SacrificialEPS) {
      rigid = ToolingTestRules.set(rigid,
        strategy.featureId,
        materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer,
        0,
        {x: 0, y: 0, z: 1});
    }
    var noCore = CastingMoldPlanner.plan(rigid, p.options);
    s = withSpec(FabricationTests.spec(), StyreneBearing, ["test resin"]);
    check(noCore.cores.length == 0 && ToolingFabrication.plan(noCore,
      s).validation.filter(v -> v.rule == "fabrication.materials.compatibility" && v.status == "fail").length == 1,
      "unknown adhesive plus styrene fails without cores");
    println('ReviewContractTests: $assertions assertions passed');
  }
}
