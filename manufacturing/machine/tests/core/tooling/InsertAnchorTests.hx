import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;
import materia.fabrication.testing.SpecFixtures;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertAnchorGeometry;
import materia.machine.structural.InsertHoles;
import materia.tooling.process.CastabilityAnalysis.CastabilityAction;

private typedef InsertHolePatch = {
  ?id:String,
  ?frame:AssemblyFrame,
  ?depth:Float,
  ?extent:materia.casting.InsertHole.HoleExtent,
  ?threadDepth:Float,
  ?counterbore:materia.casting.InsertHole.InsertCounterbore,
  ?setThreadDepth:Bool,
  ?setCounterbore:Bool
}

/** Synthetic anchor choices exercise rules, not a production fastening pattern. */
class InsertAnchorTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }
  static function bolts(spec:InsertSpec):Array<InsertBoltAnchor> return switch spec.anchorage {
    case Bolted(_, anchors):
      anchors;
    default:
      throw "Expected bolted source";
  };
  static function withHole(base:materia.casting.InsertHole,
      patch:InsertHolePatch):materia.casting.InsertHole return {
        id: patch.id ?? base.id,
        frame: patch.frame ?? base.frame,
        diameter: base.diameter,
        depth: patch.depth ?? base.depth,
        extent: patch.extent ?? base.extent,
        thread: base.thread,
        tapDrill: base.tapDrill,
        threadDepth: (patch.setThreadDepth ?? false) ? patch.threadDepth : base.threadDepth,
        clearanceDiameter: base.clearanceDiameter,
        counterbore: (patch.setCounterbore ?? false) ? patch.counterbore : base.counterbore,
        relief: base.relief,
        limits: base.limits
      };
  static function withAnchorScrew(base:InsertBoltAnchor,
      ?holeId:String,
      ?insertionMm:Float,
      ?screw:InsertAnchorScrew,
      ?locking:InsertAnchorLock):InsertBoltAnchor return {
        id: base.id,
        holeId: holeId ?? base.holeId,
        insertionMm: insertionMm ?? base.insertionMm,
        screw: screw ?? base.screw,
        locking: locking ?? base.locking
      };
  static function withScrewDim(base:InsertAnchorScrew,
      ?headHeightMm:Float,
      ?flangeThicknessMm:Float):InsertAnchorScrew return {
        partNumber: base.partNumber,
        thread: base.thread,
        lengthMm: base.lengthMm,
        threadedLengthMm: base.threadedLengthMm,
        headHeightMm: headHeightMm ?? base.headHeightMm,
        headAcrossFlatsMm: base.headAcrossFlatsMm,
        flangeDiameterMm: base.flangeDiameterMm,
        flangeThicknessMm: flangeThicknessMm ?? base.flangeThicknessMm,
        bearingInnerDiameterMm: base.bearingInnerDiameterMm,
        bearingOuterDiameterMm: base.bearingOuterDiameterMm,
        assemblyPreloadN: base.assemblyPreloadN,
        preloadReference: base.preloadReference
      };
  static function withAnchorRules(base:InsertAnchorRules,
      ?minimumCoverMm:Float,
      ?minimumBearingAreaMm2:Float):InsertAnchorRules return {
        demand: base.demand,
        minimumEmbedmentMm: base.minimumEmbedmentMm,
        minimumBearingAreaMm2: minimumBearingAreaMm2 ?? base.minimumBearingAreaMm2,
        minimumSpacingMm: base.minimumSpacingMm,
        minimumCoverMm: minimumCoverMm ?? base.minimumCoverMm
      };
  static function withSpec(base:InsertSpec,
      ?holes:Array<materia.casting.InsertHole>,
      ?anchorage:InsertAnchorage,
      ?interfaces:Array<materia.casting.InterfaceRequirement>):InsertSpec return {
        body: base.body,
        holes: holes ?? base.holes,
        origin: base.origin,
        anchorage: anchorage ?? base.anchorage,
        interfaces: interfaces ?? base.interfaces
      };
  static function withInputInsert0(input:materia.tooling.casting.CastingToolingInput,
      ?holes:Array<materia.casting.InsertHole>,
      ?anchorage:InsertAnchorage):materia.tooling.casting.CastingToolingInput {
    final i0 = input.inserts[0];
    return {
      id: input.id,
      revision: input.revision,
      lengthUnit: input.lengthUnit,
      datumScheme: input.datumScheme,
      interfaceContext: input.interfaceContext,
      interfaces: input.interfaces,
      envelope: input.envelope,
      features: input.features,
      postCureInserts: input.postCureInserts,
      inserts: [{
        id: i0.id,
        body: i0.body,
        holes: holes ?? i0.holes,
        origin: i0.origin,
        anchorage: anchorage ?? i0.anchorage,
        interfaces: i0.interfaces,
        material: i0.material,
        pose: i0.pose,
        role: i0.role,
        label: i0.label,
        positionTolerance: i0.positionTolerance,
        finish: i0.finish
      }].concat(input.inserts.slice(1)),
      liftingPoints: input.liftingPoints
    };
  }
  static function withDoc(base:materia.tooling.ToolingDocument,
      ?input:materia.tooling.casting.CastingToolingInput,
      ?setup:materia.tooling.casting.CastingSetup,
      ?recipe:materia.tooling.ToolingRecipe):materia.tooling.ToolingDocument return {
        input: input ?? base.input,
        setup: setup ?? base.setup,
        recipe: recipe ?? base.recipe
      };
  static function withRecipe(base:materia.tooling.ToolingRecipe,
      ?core:materia.tooling.casting.CoreStockSpec,
      ?hardware:materia.tooling.ToolingRecipe.ToolingHardware,
      ?designReview:materia.tooling.ToolingRecipe.CastingReviewLimits):materia.tooling.ToolingRecipe return {
        former: base.former,
        featureRules: base.featureRules,
        designReview: designReview ?? base.designReview,
        id: base.id,
        revision: base.revision,
        panel: base.panel,
        core: core ?? base.core,
        jointClearance: base.jointClearance,
        jointLiningAllowance: base.jointLiningAllowance,
        jointMachiningAllowance: base.jointMachiningAllowance,
        hardware: hardware ?? base.hardware,
        coreWireAxis: base.coreWireAxis,
        adhesiveLineThickness: base.adhesiveLineThickness,
        mixDensityKgM3: base.mixDensityKgM3,
        steelDensityKgM3: base.steelDensityKgM3,
        handlingLoadFactor: base.handlingLoadFactor,
        linerThickness: base.linerThickness,
        routerDiameter: base.routerDiameter,
        minimumLigament: base.minimumLigament,
        resinSpec: base.resinSpec,
        releaseSystem: base.releaseSystem,
        adhesiveSpec: base.adhesiveSpec,
        processEvidence: base.processEvidence
      };
  public static function fixture():CastInsert {
    final thread = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating());
    final holes = Array<materia.casting.InsertHole>();
    for (x in [-15.0, 15.0]) {
      final hole = withHole(InsertHoles.records(InsertHoles.tappedBlind(thread, 20))[0], {
        id: x < 0 ? "back-left" : "back-right",
        frame: F.translation(x, 0, 0)
      });
      holes.push(hole);
    }
    final front =
      withHole(InsertHoles.records(InsertHoles.tappedBlind(InsertHoles.metricThread(materia.machine
      .standard.FastenerThreads
      .coarse(6).mating()),
      20))[0], {id: "mounting"});
    holes.push(front);
    final values = CastInsert.precastHoles(CastInsert.boxValues(60, 50, 20),
      InsertHoles.fromNeutral(holes)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount);
    final base = CastInsert(values);
    final spec = base.insertSpec();
    final anchorage = InsertAnchorGeometry.choose(spec, {
      demand: InsertAnchorGeometry.demand(spec, "fixture-demand-v1", 1.5, 0, ["back-left", "back-right"]),
      minimumEmbedmentMm: 10,
      minimumBearingAreaMm2: 20,
      minimumSpacingMm: 5,
      minimumCoverMm: 8
    }, [for (hole in holes) if (hole.id != "mounting") {
      id: hole.id, holeId: hole.id,
      lengthMm: 25, insertionMm: materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement + 0.5,
      locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
    }]);
    values.setToken("anchorage", materia.project.CanonicalJson.write(C.record(anchorage)));
    return CastInsert(values);
  }
  static function foundationGeometry(source:CastInsert):Void {
    final foundation =
      materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues().setNumber("width",
      120).setNumber("depth", 100).setNumber("height", 80),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: source,
        pose: F.translation(0, 0, 60),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]);
    final spec = source.insertSpec();
    final anchors = bolts(spec);
    final bill = foundation.billOfMaterials();
    check(bill.quantity(anchors[0].screw.partNumber) == 2, "foundation BOM includes one real ISO 4162 bolt per anchor");
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(foundation,
      "casting",
      [{id: "seat", member: "seat"}]);
    var input = materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation, "anchored-foundation", 1,
      context);
    check(input.inserts.length == 1 && materia.tooling.ToolingCodec.canonical(input.inserts[0].anchorage)
      == materia.tooling.ToolingCodec.canonical(spec.anchorage),
      "adapter copies anchor source, not extra dummy inserts");
    final native = materia.machine.tooling.InsertAnchorReview.review(input);
    check(native.count(record -> record.rule.contains(".cad.")) == 6
      && !native.any(record -> record.rule.contains(".cad.")
      && record.status != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass)
      && native.count(record -> record.rule.contains(".capacity.")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) == 4,
      "both flange anchors have native bearing/cover while the two mix checks remain Pending");
    final sourceBolted = switch input.inserts[0].anchorage {
      case Bolted(rules, boltedAnchors):
        {rules: rules, anchors: boltedAnchors};
      default:
        throw "Expected bolted source";
    };
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 50), sourceBolted.anchors));
    check(materia.machine.tooling.InsertAnchorReview.review(input).count(record -> record.rule.endsWith(".cover")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail
      && record.affectedIds[0] == "seat") == 2,
      "casting cover is checked against native boundary faces and reports the insert owner");
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 8, 1000), sourceBolted.anchors));
    check(materia.machine.tooling.InsertAnchorReview.review(input).count(record -> record.rule.endsWith(".bearing-area")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) == 2,
      "bearing area cannot be supplied by nominal flange diameter alone");
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 8, 20), sourceBolted.anchors));
    var badInput = materia.tooling.ToolingCodec.copyInput(input);
    final bh0 = badInput.inserts[0].holes[0];
    badInput = withInputInsert0(badInput,
      [withHole(bh0, {depth: bh0.depth + 0.1})].concat(badInput.inserts[0].holes.slice(1)));
    rejects(() -> materia.tooling.ToolingCodec.copyInput(badInput), "Invalid insert seat: Anchor");
    check(foundation.body.collisionHullQualification.status
      == materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus.Unsupported,
      "anchor voids are not approximated by box collision hulls");
    rejects(() -> foundation.body.minimumSectionIy(-20, 20), "Unsupported non-box anchor material for inserts: seat");
    check(materia.tooling.process.FillAnalysis.sourceSupport(input).count(c -> c.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
      && c.affectedIds.contains("seat")) == 1,
      "fill box consumers report the anchor owner explicitly");
    final baseDoc = SinglePocketSetup.document();
    final bs = baseDoc.setup;
    final document = withDoc(baseDoc, input, {
      id: bs.id,
      revision: bs.revision,
      sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(input),
      sourceToMold: F.fromRotationMatrix(0, 0, 80, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      fillHeightMm: 80,
      freeboardMm: bs.freeboardMm
    });
    final options:materia.tooling.casting.CastingMoldPlan.CastingMoldOptions = {
      replicationJigs: [],
      foundationJointProcesses: [],
      precision: [{
        insertId: "seat",
        masterReference: null,
        jigReference: null,
        masterFlatnessMm: null,
        releaseSpec: null,
        holeProtectionReference: null,
        evidence: []
      }],
      compaction: {
        method: materia.tooling.casting.CastingMoldPlan.CompactionMethod.Undeclared,
        bedInterfaceReference: null,
        frequencyHz: null,
        amplitudeMm: null,
        durationSeconds: null,
        evidence: []
      },
      serviceOrientation: F.identity(),
      overlapRule: materia.tooling.casting.CastingMoldPlan.OverlapRule.ReservedThenPriority,
      liftingEvidence: []
    };
    final sourceReview = materia.machine.tooling.FoundationToolingAdapter.castingReview(foundation, document, context);
    check(sourceReview.validation.count(record -> record.rule.contains(".cad.")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 6,
      "native anchor source geometry reaches foundation design diagnostics");
    final capability = sourceReview.validation.filter(record -> record.rule == "process.level1.geometry.seat");
    check(capability.length == 1
      && capability[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
      "one source geometry capability finding covers anchor occupancy without duplicating bearing/capacity qualifications");
    final baseSourceOnly = materia.tooling.ToolingCodec.copy(document);
    final sdr = baseSourceOnly.recipe.designReview;
    final sourceOnly = withDoc(baseSourceOnly, null, null, withRecipe(baseSourceOnly.recipe, null, null, {
      minimumCornerRadiusMm: sdr.minimumCornerRadiusMm,
      minimumInsertCoverMm: sdr.minimumInsertCoverMm,
      minimumInsertEdgeMm: sdr.minimumInsertEdgeMm,
      minimumFixingAccessMm: sdr.minimumFixingAccessMm,
      minimumLiftingPoints: 4,
      removalClearanceMm: sdr.removalClearanceMm
    }));
    final previous = materia.tooling.casting.CastingMoldPlanner.geometry;
    materia.tooling.casting.CastingMoldPlanner.setGeometry(null);
    try {
      final screening = materia.tooling.process.CastabilityAnalysis.sourceReview(sourceOnly);
      check(screening.proposals.count(proposal -> proposal.action == CastabilityAction.DeclareLiftingPoint)
        == 4,
        "box-plus-anchor source moments still produce lifting review positions without a native fill kernel");
      check(screening.validation.count(record -> record.rule == "process.level1.geometry.seat"
        && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
        "exact source moments do not falsely qualify unsupported box-only anchor filling or sweeps");
    } catch (error:Exception) {
      materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
      throw error;
    }
    materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
    final assessment = materia.tooling.casting.CastingMoldPlanner.assess(document, options);
    check(assessment.plan != null && !assessment.fabrication.ready,
      "panel mold planning retains exact native anchors while non-box fill remains a step-3 requirement");
    final panelPlan = assessment.plan ?? throw Exception("Missing plan");
    final interference = materia.machine.tooling.InsertAnchorReview.reviewMold(panelPlan);
    check(interference.length == 2 && !interference.any(record -> record.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
      "source anchor pairs clear every actual mold member");
    final baseProcessSpec = SpecFixtures.process();
    final processSpec:materia.tooling.process.CastingProcessSpec = {
      id: baseProcessSpec.id,
      revision: baseProcessSpec.revision,
      recipeFingerprint: materia.tooling.ToolingCodec.recipeFingerprint(document.recipe),
      pourRateMm3PerSecond: baseProcessSpec.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: baseProcessSpec.maximumAirEscapeWidthMm,
      mixComposition: baseProcessSpec.mixComposition,
      mixer: baseProcessSpec.mixer,
      castability: baseProcessSpec.castability,
      compound: baseProcessSpec.compound
    };
    final process = materia.tooling.process.CastingProcessAnalysis.analyze(panelPlan, processSpec, 9.80665);
    check(process.fill == null && process.sections == null && process.pour == null && !process.fabrication.ready,
      "non-box source keeps unavailable process reports explicit without a box substitute or aborting the kit");
    check(process.validation.count(record -> record.rule.startsWith("process.sections.geometry")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
      "non-box sections remain explicitly unsupported");
    final nativeProcess = materia.tooling.process.CastingProcessAnalysis.analyze(panelPlan,
      processSpec,
      9.80665,
      null,
      materia.machine.tooling.CastingFillAnalysis.fromPlan);
    check(nativeProcess.fill != null && nativeProcess.pour != null && nativeProcess.sections == null,
      "native fill enters the shared process and pour pipeline while orthogonal sections remain unsupported");
    final anchorFill:materia.tooling.process.FillAnalysis.FillReport = nativeProcess.fill
      ?? throw Exception("Missing fill");
    check(anchorFill.trappedPockets.length == 0, "continuous flanges and external hexes create no washer/socket trap");
    check(!nativeProcess.castability.proposals.any(proposal -> proposal.rule.startsWith("process.fill.trap.")),
      "a genuinely trap-free anchor layout needs no vent or pre-pour seal workaround");
    check(materia.machine.tooling.CastingMoldCad.anchorComponents(panelPlan, "seat").length == anchors.length,
      "every source anchor maps to one real flange bolt in the mold");

    check(nativeProcess.validation.count(record -> record.rule == "process.fill.geometry"
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
      "native source geometry replaces the unavailable fill projection");
    check(nativeProcess.validation.count(record -> record.rule.startsWith("process.sections.geometry")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
      "exact fill does not qualify unsupported geometric section measurements");
    final processDirectory = std.fs.Files.workingDirectory().toString() + "/build/tooling/anchor-process-"
      + shortFingerprint(nativeProcess.sourceFingerprint);
    materia.machine.tooling.ToolingFiles.directory(processDirectory);
    final exportChecks = materia.machine.tooling.ToolingProcessExport.write(panelPlan,
      processSpec,
      9.80665,
      processDirectory,
      {foundation: foundation, existing: nativeProcess, interfaceContext: context});
    check(exportChecks.count(record -> record.rule == "process.fill.cad-volume-agreement"
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
      "exact fill export checks the actual foundation CAD independently of a swept-graph review");
    final exportedFill =
      materia.cad.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText(processDirectory + "/fill-analysis.json").unwrap());
    check(exportedFill.string("model") == "exact-brep-flat-free-surface",
      "export retains the available native fill report when section geometry is unsupported");
    check(materia.cad.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(processDirectory + "/pour-plan.json").unwrap()) != null,
      "export retains native fill quantities and pending mixer planning");
    check(materia.cad.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(processDirectory + "/section-geometry.json").unwrap()) == null,
      "unimplemented non-box orthogonal sections remain explicitly unavailable");
    final baseChangedSpec = materia.tooling.process.CastingProcessSpec.ProcessSpecs.copy(processSpec);
    final changedSpec:materia.tooling.process.CastingProcessSpec = {
      id: baseChangedSpec.id,
      revision: baseChangedSpec.revision,
      recipeFingerprint: baseChangedSpec.recipeFingerprint,
      pourRateMm3PerSecond: 12345,
      maximumAirEscapeWidthMm: baseChangedSpec.maximumAirEscapeWidthMm,
      mixComposition: baseChangedSpec.mixComposition,
      mixer: baseChangedSpec.mixer,
      castability: baseChangedSpec.castability,
      compound: baseChangedSpec.compound
    };
    rejects(() -> materia.machine.tooling.ToolingProcessExport.write(panelPlan,
      changedSpec,
      9.80665,
      processDirectory,
      {foundation: foundation, existing: nativeProcess, interfaceContext: context}),
      "Stale process export report");
    rejects(() -> materia.machine.tooling.ToolingProcessExport.write(panelPlan,
      processSpec,
      9.80665,
      processDirectory,
      {foundation: foundation, existing: nativeProcess}),
      "Process CAD foundation differs from source revision");
    final baseLayered = SinglePocketSetup.document();
    final lrc = baseLayered.recipe.core;
    final lrh = baseLayered.recipe.hardware;
    // This synthetic bridge fits the 80 mm pocket; the library minimum is not weakened.
    final layeredDocument = withDoc(baseLayered, null, null, withRecipe(baseLayered.recipe, {
      materialSpec: lrc.materialSpec,
      width: lrc.width,
      depth: lrc.depth,
      height: 15,
      densityKgM3: lrc.densityKgM3,
      compressionStrengthPa: lrc.compressionStrengthPa,
      compressionStrainFraction: lrc.compressionStrainFraction,
      maximumTemperatureC: lrc.maximumTemperatureC,
      evidence: lrc.evidence
    }, {
      fixtureReceiver: lrh.fixtureReceiver,
      plugDepth: lrh.plugDepth,
      plugMaterial: lrh.plugMaterial,
      sealMargin: lrh.sealMargin,
      sealMaterial: lrh.sealMaterial,
      minimumBridgeWidth: 40,
      locatingPinDiameter: lrh.locatingPinDiameter,
      supportScrewDiameter: lrh.supportScrewDiameter,
      supportClearanceDiameter: lrh.supportClearanceDiameter,
      secondaryPinTravel: lrh.secondaryPinTravel,
      padDepth: lrh.padDepth,
      labelOffset: lrh.labelOffset,
      datumThickness: lrh.datumThickness,
      datumPostWidth: lrh.datumPostWidth,
      formerFlangeThickness: lrh.formerFlangeThickness,
      formerFlangeMargin: lrh.formerFlangeMargin,
      fixturePinDiameter: lrh.fixturePinDiameter,
      fixturePinEmbed: lrh.fixturePinEmbed,
      fixturePinSpacing: lrh.fixturePinSpacing,
      fixtureSlotToolDiameter: lrh.fixtureSlotToolDiameter
    }));
    final layered = materia.tooling.casting.CastingMoldPlanner.plan(layeredDocument, options);
    final core = layered.cores[0];
    check(core.layers.length > 1
      && materia.tooling.casting.MoldRegions.volume(materia.tooling.casting.MoldCores.foam(core),
      core.id) < materia.tooling.casting.MoldRegions.volume(core.cavity,
      core.id),
      "uplift fixture really has lined and glued stock layers");
    final layeredSettings:materia.tooling.process.FillAnalysis.FillSourceSettings = {
      sourceFingerprint: materia.tooling.casting.CastingMoldPlanner.fingerprint(layered),
      processFingerprint: "layered-core",
      cores: [],
      densityKgM3: 2400,
      gravityMps2: 9.80665,
      pourRateMm3PerSecond: null,
      maximumAirEscapeWidthMm: null,
      extraLevels: [],
      fillObstructions: [],
      panels: []
    };
    final layeredFill = materia.machine.tooling.CastingFillAnalysis.fromPlan(layered, layeredSettings).report;
    check(layeredFill != null, "layered core fill has an exact native report");
    final layeredReport:materia.tooling.process.FillAnalysis.FillReport = layeredFill
      ?? throw Exception("Missing layered fill");
    final finalLevel = layeredReport.levels[layeredReport.levels.length - 1];
    final coreLift = finalLevel.cores.filter(row -> row.id == core.id)[0];
    check(Math.abs(coreLift.submergedVolumeMm3 - materia.tooling.casting.MoldRegions.volume(core.cavity, core.id))
      < 1e-5,
      "native gross uplift includes lining and adhesive instead of only the separated foam stock");
    final restored = materia.machine.assembly.MachineAssembly.decode(foundation.encode());
    check(restored.billOfMaterials().quantity(anchors[0].screw.partNumber) == 2,
      "source assembly round trip preserves actual anchor hardware");
    final owned:Array<materia.cad.modeling.Part> = [];
    defer {
      for (part in owned) part.close();
    }
    final resin = materia.machine.tooling.CastingMoldCad.source(panelPlan);
    owned.push(resin);
    check(Math.abs(materia.tooling.casting.CastHandling.resinVolume(panelPlan.document) - resin.volume()) < 1e-6,
      "effort resin volume subtracts real exposed anchors from the shared source cavities");
    final effort = materia.tooling.export.ToolingFabrication.effort(panelPlan, SpecFixtures.fabrication());
    check(Math.abs(effort.mixMassKg - resin.volume() * panelPlan.document.recipe.mixDensityKgM3 * 1e-9) < 1e-6,
      "anchored orientation mix mass agrees with actual foundation CAD");
    final reconstructed = materia.machine.tooling.CastingMoldCad.reconstructed(panelPlan);
    owned.push(reconstructed);
    final missing = resin.subtract(reconstructed);
    owned.push(missing);
    final added = reconstructed.subtract(resin);
    owned.push(added);
    check(missing.volume() + added.volume() < 1e-6, "panel reconstruction includes exact anchor occupancy");
    final metal = materia.machine.tooling.CastingMoldCad.steel(panelPlan, "seat");
    owned.push(metal);
    final nominalMass = (resin.volume()
      * panelPlan.document.recipe.mixDensityKgM3 + metal.volume() * panelPlan.document.recipe.steelDensityKgM3) * 1e-9;
    check(Math.abs(nominalMass - panelPlan.handling.castingMassKg) < 1e-6,
      "source anchor moments agree with exact nominal metal/resin mass");
    final composite = foundation.asCastCompositeGeometry();
    owned.push(composite);
    final backing = materia.machine.tooling.ToolingBlock.placedBox({
      x: -30.0,
      y: -25.0,
      z: 30.0,
      width: 60.0,
      depth: 50.0,
      height: 30.0
    });
    owned.push(backing);
    final nominalResin = foundation.body.asCastGeometry();
    owned.push(nominalResin);
    final resinGap = backing.subtract(nominalResin);
    final compositeGap = backing.subtract(composite);
    owned.push(resinGap);
    owned.push(compositeGap);
    check(resinGap.volume() > 100 && compositeGap.volume() < 1e-6,
      "Permanent steel anchors fill their real backing occupancy; they are not air voids or extra resin");
    final cut = materia.casting.CastingPatterns.box("test-void",
      materia.casting.CastingFeature.CastingFeatureKind.Lightening,
      [materia.casting.CastingPatterns.face("body.z-min")],
      20,
      20,
      20, {
        x: 45
      });
    final hollow = materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues()
      .setNumber("width", 120).setNumber("depth", 100).setNumber("height",
      80).setToken("features",
      materia.casting.CastingPatterns.encode([cut])),
      foundation.insertLocations());
    final hollowComposite = hollow.asCastCompositeGeometry();
    owned.push(hollowComposite);
    final probe = materia.machine.tooling.ToolingBlock.placedBox({
      x: 40.0,
      y: -5.0,
      z: 0.0,
      width: 10.0,
      depth: 10.0,
      height: 10.0
    });
    owned.push(probe);
    final realGap = probe.subtract(hollowComposite);
    owned.push(realGap);
    check(Math.abs(realGap.volume() - 1000) < 1e-6, "Composite backing checks still expose genuine source cavities");
    final actual = foundation.body.geometry();
    owned.push(actual);
    final baseline =
      materia.machine.structural.MineralCasting(foundation.body.values().copy().setToken("embeddedAnchors",
      "[]")).geometry();
    owned.push(baseline);
    check(baseline.volume() - actual.volume() > 100,
      "embedded hardware removes real resin volume beyond the insert recess");
    final detached = materia.machine.tooling.ToolingSourceCasting.fromInput(input).geometry();
    owned.push(detached);
    final a = actual.subtractAll([detached]);
    owned.push(a);
    final b = detached.subtractAll([actual]);
    owned.push(b);
    check(a.volume() + b.volume() < 1e-6,
      "detached source resin matches foundation CAD by symmetric difference with real anchor voids");
    final cache = materia.machine.assembly.PosedParts();
    defer cache.close();
    for (hardware in InsertAnchorGeometry.components(spec)) {
      final part = cache.posed(hardware.part, F.compose(F.translation(0, 0, 60), hardware.pose));
      owned.push(part);
      part.shape.setThreadedFaces([]);
      final common = materia.cad.modeling.Part(actual.shape.common(part.shape));
      owned.push(common);
      check(common.volume() < 1e-6, "casting resin excludes actual " + hardware.kind + " hardware");
    }
  }

  static function sourcePattern():Void {
    final values = CastInsert.boxValues(60,
      50, 20).setToken("role", materia.casting.InsertSpec.InsertRole.GenericMount).setToken("holes",
      InsertHoles.tappedBlind(InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating()),
      20));
    var source = CastInsert(values);
    final origin = switch source.insertSpec().origin {
      case Fabricated(plan):
        materia.casting.InsertOrigin.Fabricated({
          material: plan.material,
          blank: plan.blank,
          holeRoutes: [{
            holeId: "fixing",
            route: materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting
          }],
          mountingRequirements: plan.mountingRequirements,
          inspections: plan.inspections,
          processReference: plan.processReference
        });
      default:
        throw "Expected fabricated source";
    };
    values.setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(origin)));
    source = CastInsert(values);
    final rules:materia.casting.InsertAnchorage.InsertAnchorRules = {
      demand: InsertAnchorGeometry.demand(source.insertSpec(), "source-pattern-demand-v1", 1.5, 0, []),
      minimumEmbedmentMm: 10,
      minimumBearingAreaMm2: 20,
      minimumSpacingMm: 5,
      minimumCoverMm: 8
    };
    final points:Array<materia.casting.InsertAnchorage.InsertBackAnchorChoice> = [for (x in [-15.0, 15.0]) {
      id: x < 0 ? "back-left" : "back-right",
      xMm: x, yMm: 0, lengthMm: 25, insertionMm: 8.3,
      locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
    }];
    final anchored = InsertAnchorGeometry.backPattern(source,
      materia.machine.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points);
    check(source.insertSpec().holes.length == 1 && anchored.insertSpec().holes.length == 3,
      "source back pattern owns its new holes without mutating the input insert");
    final plan = switch anchored.insertSpec().origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Expected source plan";
    };
    check(plan.holeRoutes.count(route -> route.holeId == "fixing"
      && route.route == materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting) == 1,
      "adding anchors never changes a bought-part mounting-hole route");
    check(plan.holeRoutes.count(route -> route.route
      == materia.casting.InsertManufacturing.InsertHoleRoute.BeforeCasting) == 2,
      "only the new source anchor holes are declared pre-cast");
    check(InsertAnchorGeometry.components(anchored.insertSpec()).length == 2,
      "source pattern selects actual ISO 4162 flange bolts");
    rejects(() -> InsertAnchorGeometry.backPattern(anchored,
      materia.machine.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points),
      "already declared");
    final p0 = points[0];
    points[0] = {
      id: "fixing",
      xMm: p0.xMm,
      yMm: p0.yMm,
      lengthMm: p0.lengthMm,
      insertionMm: p0.insertionMm,
      locking: p0.locking
    };
    rejects(() -> InsertAnchorGeometry.backPattern(source,
      materia.machine.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points),
      "Duplicate source anchor hole");
  }

  static function analyticDistances():Void {
    final targets:Array<{
      points:Array<materia.casting.InsertAnchorage.AnchorPoint>,
      normal:materia.casting.InsertAnchorage.AnchorPoint
    }> = [
      {
        points: [
          {x: -5.0, y: -5.0, z: 3.0},
          {x: 5.0, y: -5.0, z: 3.0},
          {x: 5.0, y: 5.0, z: 3.0},
          {x: -5.0, y: 5.0, z: 3.0}
        ],
        normal: {x: 0.0, y: 0.0, z: 1.0}
      },
      {
        points: [{x: 2.0,
          y: 2.0, z: 0.5}, {x: 3.0, y: 2.0, z: 0.5}, {x: 3.0, y: 3.0, z: 0.5}, {x: 2.0, y: 3.0, z: 0.5}],
        normal: {x: 0.0, y: 0.0, z: 1.0}
      },
      {
        points: [
          {x: 3.0, y: -0.2, z: 0.3},
          {x: 3.0, y: 0.2, z: 0.3},
          {x: 3.0, y: 0.2, z: 0.7},
          {x: 3.0, y: -0.2, z: 0.7}
        ],
        normal: {x: 1.0, y: 0.0, z: 0.0}
      },
      {
        points: [
          {x: -5.0, y: -5.0, z: 10.0},
          {x: 10.0, y: -5.0, z: -5.0},
          {x: 10.0, y: 5.0, z: -5.0},
          {x: -5.0, y: 5.0, z: 10.0}
        ],
        normal: {x: Math.sqrt(0.5), y: 0.0, z: Math.sqrt(0.5)}
      }
    ];
    for (target in targets) {
      final vectors = [for (p in target.points) materia.cad.modeling.Vector(p.x,
        p.y, p.z)];
      final wire = materia.cad.modeling.Curve.polyline(vectors,
        true);
      var sketch:Null<materia.cad.modeling.Sketch> = null;
      var cylinder:Null<materia.cad.modeling.Part> = null;
      var hex:Null<materia.cad.modeling.Part> = null;
      defer {
        hex?.close();
        cylinder?.close();
        sketch?.close();
        wire.close();
      }
      final normal = materia.cad.modeling.Vector(target.normal.x, target.normal.y, target.normal.z);
      final plane = materia.cad.modeling.Plane(vectors[0], vectors[1].subtract(vectors[0]), normal);
      sketch = materia.cad.modeling.Sketch.face(wire, [], plane);
      cylinder = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(1, 0, 1));
      hex =
        materia.machine.component.PartRecordings
        .evaluate(b -> b.extrude(b.polygon(materia.cad.modeling.Polygon.regular(6,
        4)), 1));
      final face:materia.casting.InsertAnchorage.AnchorFace = {
        normal: target.normal,
        edges: [for (i in 0...target.points.length) {
          a: target.points[i], b: target.points[(i + 1) % target.points.length]
        }]
      };
      var actual = cylinder.shape.distance(sketch.shape);
      var screen = InsertAnchorScreen.cylinderFace({
        x: 0.0,
        y: 0.0,
        z: 0.0
      },
        {x: 0.0, y: 0.0, z: 1.0},
        1,
        1,
        face);
      check(Math.abs(actual - screen) < 1e-7,
        "finite cylinder/face analytic distance agrees with native: " + actual + " vs " + screen);
      actual = hex.shape.distance(sketch.shape);
      screen = InsertAnchorScreen.hexFace(F.identity(), 4, 0, 1, face);
      check(Math.abs(actual - screen) < 1e-7,
        "finite hex/face analytic distance agrees with native: " + actual + " vs " + screen);
    }
  }
  static function remoteCurvedBoundary():Void {
    final source = CastInsert(CastInsert.boxValues(60, 50, 20).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    final rule = InsertAnchorSelection.sourceDemandRule("remote-boundary-regression");
    final owned:Array<materia.cad.modeling.Part> = [];
    function keep(part:materia.cad.modeling.Part):materia.cad.modeling.Part {
      owned.push(part);
      return part;
    }
    defer {
      for (part in owned) part.close();
    }
    final body = keep(materia.machine.component.PartRecordings.evaluate(b -> b.block(400, 400, 400)));
    final drilled = keep(materia.machine.component.PartRecordings.evaluate(b -> b.subtract(b.block(400, 400, 400),
      b.cylinderZ(10, 0, 400, 150, 150))));
    check(drilled.volume() < body.volume() - 100000, "control casting contains a real remote cylindrical opening");
    final pose = F.translation(0, 0, 380);
    final plain = InsertAnchorGeometry.derive("plain-window", source, rule, Casting(body, pose, null), 0);
    final curved = InsertAnchorGeometry.derive("curved-window", source, rule, Casting(drilled, pose, null), 0);
    check(materia.tooling.ToolingCodec.canonical(C.record(plain.insertSpec().anchorage))
      == materia.tooling.ToolingCodec.canonical(C.record(curved.insertSpec().anchorage)),
      "a remote curved boundary leaves the exact selected anchor pattern unchanged");
  }

  static function commonCastingThread():Void {
    function withAllowed(base:InsertAnchorPatternRule,
        allowed:Array<Float>):InsertAnchorPatternRule return {
          id: base.id,
          demandFactor: base.demandFactor,
          maximumCount: base.maximumCount,
          liftingLoadPaths: base.liftingLoadPaths,
          gravityMps2: base.gravityMps2,
          minimumCount: base.minimumCount,
          maximumPitchInShortWidths: base.maximumPitchInShortWidths,
          embedmentDiameters: base.embedmentDiameters,
          coverDiameters: base.coverDiameters,
          spacingDiameters: base.spacingDiameters,
          screwLengthsMm: base.screwLengthsMm,
          allowedNominalDiametersMm: allowed
        };
    var rule = withAllowed(InsertAnchorSelection.sourceDemandRule("shared-thread-test"), [5, 6]);
    final rows:Array<materia.machine.structural.MineralFoundation.CastInsertPlacement> = [];
    for (diameter in [4, 12]) {
      final part = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(100, 80, 30),
        InsertHoles.tappedBlind(InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(diameter)
        .mating()),
        30)).setToken("role",
        materia.casting.InsertSpec.InsertRole.GenericMount));
      rows.push({
        id: "seat-" + diameter,
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: part,
        pose: materia.assembly.AssemblyFrames.translation(diameter == 4 ? -100 : 100, 0, 70),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      });
    }
    final values = materia.machine.component.ComponentValues().setNumber("width", 400).setNumber("depth",
      300).setNumber("height",
      100);
    final selected = materia.machine.structural.FoundationSizing.anchors(rows, rule, values, true);
    final sizes:Array<Float> = [];
    for (row in selected) {
      switch row.part.insertSpec().anchorage {
        case Bolted(_, anchors):
          for (anchor in anchors) sizes.push(anchor.screw.thread.majorDiameter);
        default:
          throw "Missing common anchor pattern";
      }
    }
    check(sizes.length > 2 && !sizes.any(size -> size != sizes[0]),
      "A whole casting uses one smallest passing declared anchor diameter across different demands");
    check(rule.allowedNominalDiametersMm.contains(sizes[0]), "Common anchors use the shop's declared sizes");
    rule = withAllowed(rule, []);
    var message = "";
    try materia.casting.InsertAnchorage.InsertAnchorSelection.validateRule(rule) catch (error:Exception) message =
      '$error';
    check(message.contains("Invalid anchor pattern rule"), "An empty allowed thread list is rejected");
  }

  public static function main():Void run();

  static function shortFingerprint(value:String):String {
    final cursor = std.text.TextCursor(value);
    for (_ in 0...12) {
      if (cursor.advance() == null) break;
    }
    return value.slice(value.startIndex(), cursor.index());
  }

  public static function run():Void {
    commonCastingThread();
    remoteCurvedBoundary();
    analyticDistances();
    sourcePattern();
    final source = fixture();
    final spec = source.insertSpec();
    final baseThin = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    final thinLigament = withSpec(baseThin, [for (hole in baseThin.holes)
      hole.id == "mounting" ? withHole(hole, {
        frame: AssemblyFrame(5, hole.frame.y, hole.frame.z, hole.frame.qx, hole.frame.qy, hole.frame.qz, hole.frame.qw)
      })
      : hole]);
    rejects(() -> InsertAnchorGeometry.components(thinLigament), "source hole mounting clearance");
    final baseCol = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    final colliding = withSpec(baseCol, [for (hole in baseCol.holes)
      hole.id == "mounting" ? withHole(hole, {
        frame: AssemblyFrame(14, hole.frame.y, hole.frame.z, hole.frame.qx, hole.frame.qy, hole.frame.qz, hole.frame.qw)
      })
      : hole]);
    rejects(() -> InsertAnchorGeometry.components(colliding), "source hole mounting clearance");
    final collisionValues = source.values().copy().setToken("holes", InsertHoles.fromNeutral(colliding.holes));
    rejects(() -> materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues()
      .setNumber("width", 120).setNumber("depth", 100).setNumber("height",
      80),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: CastInsert(collisionValues),
        pose: F.translation(0, 0, 60),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]),
      "Insert seat: Anchor");
    final encoded = materia.project.CanonicalJson.write(C.record(spec.anchorage));
    check(materia.project.CanonicalJson
      .write(C.record(C.snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(encoded))))
      == encoded,
      "strict source anchor round trip");
    var copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy).reverse();
    check(materia.project.CanonicalJson.write(C.record(C.copy(copy.anchorage))) == encoded,
      "anchor source order is canonical");
    final cb0 = bolts(copy)[0];
    bolts(copy)[0] = withAnchorScrew(cb0, null, null, withScrewDim(cb0.screw, cb0.screw.headHeightMm + 1));
    check(materia.project.CanonicalJson.write(C.record(spec.anchorage)) == encoded,
      "source hardware facts are defensive copies");
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor hardware differs from selected standard components");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    final cf0 = bolts(copy)[0];
    bolts(copy)[0] = withAnchorScrew(cf0, null, null, withScrewDim(cf0.screw, null, cf0.screw.flangeThicknessMm + 0.1));
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor hardware differs from selected standard components");
    final parts = InsertAnchorGeometry.components(spec);
    final screwGeometry = parts[0].part.geometry();
    {
      defer screwGeometry.close();
      check(screwGeometry.shape.threadedFaces().length == 1,
        "real anchor component retains its external thread metadata");
    }
    check(parts.length == 2, "two real flange bolts, with no separate washer");
    check(parts.count(p -> (p.part is materia.machine.standard.HexFlangeBolt)) == 2,
      "anchors use standard BOM components");
    for (anchor in bolts(spec)) {
      final screw = parts.filter(p -> p.anchorId == anchor.id && p.kind == InsertAnchorComponentKind.Bolt)[0];
      final tip = F.transformPoint(screw.pose, 0, 0, -anchor.screw.lengthMm);
      final hole = spec.holes.filter(h -> h.id == anchor.holeId)[0];
      check(Math.abs(tip.z - anchor.insertionMm) < 1e-8 && Math.abs(tip.x - hole.frame.x) < 1e-8,
        "actual screw tip has its declared insertion in the source hole");
      check(Math.abs(screw.pose.z - (anchor.insertionMm - anchor.screw.lengthMm)) < 1e-8,
        "the continuous flange starts on the declared bearing plane");
    }
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy)[0] = withAnchorScrew(bolts(copy)[0], null, 1);
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor source thread fit fails");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    final stockedHoles = [for (hole in copy.holes) withHole(hole, {
      frame: hole.id != "mounting" ? AssemblyFrame(hole.frame.x, hole.frame.y, 1, hole.frame.qx, hole.frame.qy,
        hole.frame.qz, hole.frame.qw) : hole.frame,
      depth: hole.depth - 1,
      threadDepth: hole.threadDepth != null ? hole.threadDepth - 1 : hole.threadDepth,
      setThreadDepth: hole.threadDepth != null
    })];
    copy = withSpec(copy, stockedHoles, null, [{
      id: "back-stock",
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.fromRotationMatrix(0,
        0,
        1,
        [1, 0, 0, 0, -1, 0, 0, 0, -1])),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
      allowanceMm: 1,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: []
    }]);
    final stocked = InsertAnchorGeometry.components(copy);
    final first = stocked[0];
    final anchor = bolts(copy)[0];
    final stockedTip = F.transformPoint(first.pose, 0, 0, -anchor.screw.lengthMm);
    check(Math.abs(stockedTip.z - 1 - anchor.insertionMm) < 1e-8,
      "disposable back stock never counts toward permanent source thread engagement");
    final rules = switch copy.anchorage {
      case Bolted(r, _):
        r;
      default:
        throw "Expected bolt rules";
    };
    // A small counterbore clears the incomplete upper thread, but cannot
    // contain the much wider flange. Interval fit must not certify its head.
    final cbHoles = [for (hole in copy.holes)
      hole.id != "mounting" ? withHole(hole, {
        counterbore: {diameter: 8, depth: 3},
        setCounterbore: true
      }) : hole];
    copy = withSpec(copy, cbHoles, InsertAnchorGeometry.choose(withSpec(copy, cbHoles), rules, [for (a in bolts(copy)) {
      id: a.id, holeId: a.holeId, lengthMm: 12, insertionMm: 11.5,
      locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
    }]));
    final occupied = bolts(copy)[0];
    final serviceHole = copy.holes.filter(h -> h.id == occupied.holeId)[0];
    final rawHole = materia.casting.InsertStages.holes(copy,
      materia.casting.InsertStages.InsertStage.BeforeCasting).filter(h -> h.id == occupied.holeId)[0];
    final bearing = C.bearingFrame(serviceHole, occupied);
    final fit = materia.casting.ThreadedFastenerFit.checkIntervals(serviceHole,
      serviceHole.frame,
      {shankLength: occupied.screw.lengthMm, threadedLength: occupied.screw.threadedLengthMm, bearingFrame: bearing},
      occupied.id).concat(materia.casting.ThreadedFastenerFit.checkIntervals(rawHole,
      rawHole.frame,
      {shankLength: occupied.screw.lengthMm, threadedLength: occupied.screw.threadedLengthMm, bearingFrame: bearing},
      occupied.id));
    check(!fit.any(f -> !f.passed),
      "raw-stock collision control passes every source and pre-cast thread-fit rule");
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor flange intersects pre-cast steel");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy)[0] = withAnchorScrew(bolts(copy)[0], "missing");
    rejects(() -> InsertSpecCodec.snapshot(InsertSpecCodec.record(copy)), "Unknown anchor source hole");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], {extent: materia.casting.InsertHole.HoleExtent.Through});
    rejects(() -> C.references(copy.anchorage, copy.body, copy.holes, copy.origin, copy.interfaces),
      "Anchor requires a blind source tap");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], {frame: F.translation(-15, 0, 20)});
    rejects(() -> C.references(copy.anchorage, copy.body, copy.holes, copy.origin, copy.interfaces), "back face");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], {depth: copy.holes[0].depth + 0.1});
    rejects(() -> InsertSpecCodec.snapshot(InsertSpecCodec.record(copy)), "back-wall rule");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    final hf0 = copy.holes[0].frame;
    copy.holes[0] = withHole(copy.holes[0], {
      frame: AssemblyFrame(29, hf0.y, hf0.z, hf0.qx, hf0.qy, hf0.qz, hf0.qw)
    });
    rejects(() -> InsertSpecCodec.snapshot(InsertSpecCodec.record(copy)), "radial-wall rule");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy)[0] = withAnchorScrew(bolts(copy)[0], null, null, null, InsertAnchorLock.Shoulder);
    check(switch C.copy(copy.anchorage) {
      case Bolted(_, a):
        (switch (a[0].locking) {
          case InsertAnchorLock.Shoulder: true;
          default: false;
        });
      default:
        false;
    }, "shoulder intent never invents a flange-to-insert clamp or a thread-runout stop");
    rejects(() -> C.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "bolted",
      rules: {
        demand: rules.demand,
        minimumEmbedmentMm: 1,
        minimumBearingAreaMm2: 1,
        minimumSpacingMm: 1,
        minimumCoverMm: 1
      },
      anchors: Array<std.json.JsonValue>()
    })),
      "requires 1..256 anchors");
    final old = materia.casting.CastingRecordCodec.withoutField(InsertSpecCodec.record(spec), "anchorage");
    rejects(() -> InsertSpecCodec.snapshot(old), "Unexpected casting record fields");
    final input:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: "seat",
      body: spec.body,
      holes: spec.holes,
      origin: spec.origin,
      anchorage: spec.anchorage,
      interfaces: spec.interfaces,
      material: source.insertMaterial(),
      pose: F.identity(),
      role: materia.casting.InsertSpec.InsertRole.GenericMount,
      label: "synthetic anchored seat",
      positionTolerance: 0.01,
      finish: materia.casting.InsertSpec.InsertFinish.AsSupplied
    };
    check(materia.tooling.casting.InsertFixturePlanner.holes(input).length == 3
      && materia.tooling.casting.InsertFixturePlanner.availableHoles(input).length == 1,
      "occupied anchor taps remain source drilling but receive no fixture screw or duplicate bore mask");
    final manufacturing = materia.tooling.casting.InsertManufacturingPlan.build(input);
    check(manufacturing.operations.count(op -> op.kind
      == materia.tooling.casting.InsertManufacturingPlan.InsertOperationKind.FitAnchors
      && op.stage == materia.tooling.casting.InsertManufacturingPlan.InsertOperationStage.BeforeCasting) == 2,
      "each source anchor appears in the pre-cast operation sheet");
    final checks = materia.casting.InsertAnchorage.InsertAnchorageChecks.check(input);
    check(!checks.any(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
      "valid nominal anchor limits pass their implemented checks");
    check(checks.count(c -> c.rule.contains(".capacity")
      && c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) == 1,
      "capacity requires physical evidence");
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks).ready,
      "nominal thread fit cannot qualify casting occupancy or capacity");
    final origLocked = bolts(spec)[0];
    final shoulderAnchors = [withAnchorScrew(origLocked, null, null, null, InsertAnchorLock.Shoulder)]
      .concat(bolts(spec).slice(1));
    final shoulderInput:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: input.id,
      body: input.body,
      holes: input.holes,
      origin: input.origin,
      anchorage: Bolted(rules, shoulderAnchors),
      interfaces: input.interfaces,
      material: input.material,
      pose: input.pose,
      role: input.role,
      label: input.label,
      positionTolerance: input.positionTolerance,
      finish: input.finish
    };
    check(InsertAnchorage.InsertAnchorageChecks.check(shoulderInput).count(c -> c.rule.contains(".locking")
      && c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
      "an undeclared physical shoulder stays Unsupported even with nominal standard hardware");
    foundationGeometry(source);
    println('InsertAnchorTests: $assertions assertions passed');
  }
}
