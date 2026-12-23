import machinekit.structural.CastInsert;
import machinekit.structural.InsertHoles;
import machinekit.tooling.InsertAnchorGeometry;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;
import materia.tooling.process.CastabilityAnalysis.CastabilityAction;

/** Synthetic anchor choices exercise rules, not a production fastening pattern. */
class InsertAnchorTests {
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
  static function bolts(spec:InsertSpec):Array<InsertBoltAnchor> return switch spec.anchorage {
    case Bolted(_, anchors):
      anchors;
    default:
      throw "Expected bolted source";
  };
  static function withHole(base:materia.casting.InsertHole,
      ?id:String,
      ?frame:materia.assembly.AssemblyRecord.AssemblyFrame,
      ?depth:Null<Float>,
      ?extent:materia.casting.InsertHole.HoleExtent,
      ?threadDepth:Null<Float>,
      ?counterbore:Null<materia.casting.InsertHole.InsertCounterbore>,
      setThreadDepth:Bool = false,
      setCounterbore:Bool = false):materia.casting.InsertHole return {
        id: id == null ? base.id : id,
        frame: frame == null ? base.frame : frame,
        diameter: base.diameter,
        depth: depth == null ? base.depth : depth,
        extent: extent == null ? base.extent : extent,
        thread: base.thread,
        tapDrill: base.tapDrill,
        threadDepth: setThreadDepth ? threadDepth : base.threadDepth,
        clearanceDiameter: base.clearanceDiameter,
        counterbore: setCounterbore ? counterbore : base.counterbore,
        relief: base.relief,
        limits: base.limits
      };
  static function withAnchorScrew(base:InsertBoltAnchor,
      ?holeId:String,
      ?insertionMm:Null<Float>,
      ?screw:InsertAnchorScrew,
      ?locking:InsertAnchorLock):InsertBoltAnchor return {
        id: base.id,
        holeId: holeId == null ? base.holeId : holeId,
        insertionMm: insertionMm == null ? base.insertionMm : insertionMm,
        screw: screw == null ? base.screw : screw,
        locking: locking == null ? base.locking : locking
      };
  static function withScrewDim(base:InsertAnchorScrew,
      ?headHeightMm:Null<Float>,
      ?flangeThicknessMm:Null<Float>):InsertAnchorScrew return {
        partNumber: base.partNumber,
        thread: base.thread,
        lengthMm: base.lengthMm,
        threadedLengthMm: base.threadedLengthMm,
        headHeightMm: headHeightMm == null ? base.headHeightMm : headHeightMm,
        headAcrossFlatsMm: base.headAcrossFlatsMm,
        flangeDiameterMm: base.flangeDiameterMm,
        flangeThicknessMm: flangeThicknessMm == null ? base.flangeThicknessMm : flangeThicknessMm,
        bearingInnerDiameterMm: base.bearingInnerDiameterMm,
        bearingOuterDiameterMm: base.bearingOuterDiameterMm,
        assemblyPreloadN: base.assemblyPreloadN,
        preloadReference: base.preloadReference
      };
  static function withAnchorRules(base:InsertAnchorRules,
      ?minimumCoverMm:Null<Float>,
      ?minimumBearingAreaMm2:Null<Float>):InsertAnchorRules return {
        demand: base.demand,
        minimumEmbedmentMm: base.minimumEmbedmentMm,
        minimumBearingAreaMm2: minimumBearingAreaMm2 == null ? base.minimumBearingAreaMm2 : minimumBearingAreaMm2,
        minimumSpacingMm: base.minimumSpacingMm,
        minimumCoverMm: minimumCoverMm == null ? base.minimumCoverMm : minimumCoverMm
      };
  static function withSpec(base:InsertSpec,
      ?holes:Array<materia.casting.InsertHole>,
      ?anchorage:InsertAnchorage,
      ?interfaces:Array<materia.casting.InterfaceRequirement>):InsertSpec return {
        body: base.body,
        holes: holes == null ? base.holes : holes,
        origin: base.origin,
        anchorage: anchorage == null ? base.anchorage : anchorage,
        interfaces: interfaces == null ? base.interfaces : interfaces
      };
  static function withInputInsert0(input:materia.tooling.casting.CastingToolingInput,
      ?holes:Array<materia.casting.InsertHole>,
      ?anchorage:InsertAnchorage):materia.tooling.casting.CastingToolingInput {
    var i0 = input.inserts[0];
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
        holes: holes == null ? i0.holes : holes,
        origin: i0.origin,
        anchorage: anchorage == null ? i0.anchorage : anchorage,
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
        input: input == null ? base.input : input,
        setup: setup == null ? base.setup : setup,
        recipe: recipe == null ? base.recipe : recipe
      };
  static function withRecipe(base:materia.tooling.ToolingRecipe,
      ?core:materia.tooling.casting.CoreStockSpec,
      ?hardware:materia.tooling.ToolingRecipe.ToolingHardware,
      ?designReview:materia.tooling.ToolingRecipe.CastingReviewLimits):materia.tooling.ToolingRecipe return {
        former: base.former,
        featureRules: base.featureRules,
        designReview: designReview == null ? base.designReview : designReview,
        id: base.id,
        revision: base.revision,
        panel: base.panel,
        core: core == null ? base.core : core,
        jointClearance: base.jointClearance,
        jointLiningAllowance: base.jointLiningAllowance,
        jointMachiningAllowance: base.jointMachiningAllowance,
        hardware: hardware == null ? base.hardware : hardware,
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
    var thread = InsertHoles.metricThread(machinekit.standard.FastenerThreads.coarse(6).mating());
    var holes = new Array<materia.casting.InsertHole>();
    for (x in [-15.0, 15.0]) {
      var hole = withHole(InsertHoles.records(InsertHoles.tappedBlind(thread, 20))[0],
        x < 0 ? "back-left" : "back-right",
        F.translation(x, 0, 0));
      holes.push(hole);
    }
    var front =
      withHole(InsertHoles.records(InsertHoles.tappedBlind(InsertHoles.metricThread(machinekit.standard.FastenerThreads
      .coarse(6).mating()),
      20))[0], "mounting");
    holes.push(front);
    var values = CastInsert.precastHoles(CastInsert.boxValues(60, 50, 20),
      InsertHoles.fromNeutral(holes)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount);
    var base = new CastInsert(values), spec = base.insertSpec();
    var anchorage = InsertAnchorGeometry.choose(spec, {
      demand: InsertAnchorGeometry.demand(spec, "fixture-demand-v1", 1.5, 0, ["back-left", "back-right"]),
      minimumEmbedmentMm: 10,
      minimumBearingAreaMm2: 20,
      minimumSpacingMm: 5,
      minimumCoverMm: 8
    }, [for (hole in holes) if (hole.id != "mounting") {
      id: hole.id, holeId: hole.id,
      lengthMm: 25, insertionMm: materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement + 0.5,
      locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput
        .Unresolved("Anchor retaining compound and cure/torque evidence"))
    }]);
    values.setToken("anchorage", materia.project.CanonicalJson.write(C.record(anchorage)));
    return new CastInsert(values);
  }
  static function foundationGeometry(source:CastInsert):Void {
    var foundation =
      new machinekit.structural.MineralFoundation(new machinekit.component.ComponentValues().setNumber("width",
      120).setNumber("depth", 100).setNumber("height", 80),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: source,
        pose: F.translation(0, 0, 60),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]);
    var spec = source.insertSpec(), anchors = bolts(spec), bill = foundation.billOfMaterials();
    check(bill.quantity(anchors[0].screw.partNumber) == 2, "foundation BOM includes one real ISO 4162 bolt per anchor");
    var context = machinekit.tooling.FoundationAssemblyContext.snapshot(foundation,
      "casting",
      [{id: "seat", member: "seat"}]);
    var input = machinekit.tooling.FoundationToolingAdapter.snapshot(foundation, "anchored-foundation", 1, context);
    check(input.inserts.length == 1 && materia.tooling.ToolingCodec.canonical(input.inserts[0].anchorage)
      == materia.tooling.ToolingCodec.canonical(spec.anchorage),
      "adapter copies anchor source, not extra dummy inserts");
    var native = machinekit.tooling.InsertAnchorGeometry.review(input);
    check(native.filter(record -> record.rule.indexOf(".cad.") >= 0).length == 6
      && native.filter(record -> record.rule.indexOf(".cad.") >= 0
      && record.status != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 0
      && native.filter(record -> record.rule.indexOf(".capacity.") >= 0
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending).length == 4,
      "both flange anchors have native bearing/cover while the two mix checks remain Pending");
    var sourceBolted = switch input.inserts[0].anchorage {
      case Bolted(rules, anchors):
        {rules: rules, anchors: anchors};
      default:
        throw "Expected bolted source";
    };
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 50), sourceBolted.anchors));
    check(machinekit.tooling.InsertAnchorGeometry.review(input).filter(record -> record.rule.endsWith(".cover")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail
      && record.affectedIds[0] == "seat").length == 2,
      "casting cover is checked against native boundary faces and reports the insert owner");
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 8, 1000), sourceBolted.anchors));
    check(machinekit.tooling.InsertAnchorGeometry.review(input).filter(record -> record.rule.endsWith(".bearing-area")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail).length == 2,
      "bearing area cannot be supplied by nominal flange diameter alone");
    input = withInputInsert0(input, null, Bolted(withAnchorRules(sourceBolted.rules, 8, 20), sourceBolted.anchors));
    var badInput = materia.tooling.ToolingCodec.copyInput(input);
    var bh0 = badInput.inserts[0].holes[0];
    badInput = withInputInsert0(badInput,
      [withHole(bh0, null, null, bh0.depth + 0.1)].concat(badInput.inserts[0].holes.slice(1)));
    rejects(() -> materia.tooling.ToolingCodec.copyInput(badInput), "Invalid insert seat: Anchor");
    check(foundation.body.collisionHullQualification.status
      == machinekit.structural.CastingCollisionQualification.CastingCollisionStatus.Unsupported,
      "anchor voids are not approximated by box collision hulls");
    rejects(() -> foundation.body.minimumSectionIy(-20, 20), "Unsupported non-box anchor material for inserts: seat");
    check(materia.tooling.process.FillAnalysis.sourceSupport(input).filter(c -> c.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
      && c.affectedIds.indexOf("seat") >= 0).length == 1,
      "fill box consumers report the anchor owner explicitly");
    var baseDoc = SinglePocketSetup.document(), bs = baseDoc.setup;
    var document = withDoc(baseDoc, input, {
      id: bs.id,
      revision: bs.revision,
      sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(input),
      sourceToMold: F.fromRotationMatrix(0, 0, 80, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      fillHeightMm: 80,
      freeboardMm: bs.freeboardMm
    });
    var options:materia.tooling.casting.CastingMoldPlan.CastingMoldOptions = {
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
    var sourceReview = machinekit.structural.FoundationIntegrity.castingReview(foundation, document, context);
    check(sourceReview.validation.filter(record -> record.rule.indexOf(".cad.") >= 0
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 6,
      "native anchor source geometry reaches foundation design diagnostics");
    var capability = sourceReview.validation.filter(record -> record.rule == "process.level1.geometry.seat");
    check(capability.length == 1
      && capability[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
      "one source geometry capability finding covers anchor occupancy without duplicating bearing/capacity qualifications");
    var baseSourceOnly = materia.tooling.ToolingCodec.copy(document), sdr = baseSourceOnly.recipe.designReview;
    var sourceOnly = withDoc(baseSourceOnly, null, null, withRecipe(baseSourceOnly.recipe, null, null, {
      minimumCornerRadiusMm: sdr.minimumCornerRadiusMm,
      minimumInsertCoverMm: sdr.minimumInsertCoverMm,
      minimumInsertEdgeMm: sdr.minimumInsertEdgeMm,
      minimumFixingAccessMm: sdr.minimumFixingAccessMm,
      minimumLiftingPoints: 4,
      removalClearanceMm: sdr.removalClearanceMm
    }));
    var previous = materia.tooling.casting.CastingMoldPlanner.geometry;
    materia.tooling.casting.CastingMoldPlanner.setGeometry(null);
    try {
      var screening = materia.tooling.process.CastabilityAnalysis.sourceReview(sourceOnly);
      check(screening.proposals.filter(proposal -> proposal.action == CastabilityAction.DeclareLiftingPoint).length
        == 4,
        "box-plus-anchor source moments still produce lifting review positions without a native fill kernel");
      check(screening.validation.filter(record -> record.rule == "process.level1.geometry.seat"
        && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported).length == 1,
        "exact source moments do not falsely qualify unsupported box-only anchor filling or sweeps");
    } catch (error:Exception) {
      materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
      throw error;
    }
    materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
    var assessment = materia.tooling.casting.CastingMoldPlanner.assess(document, options);
    check(assessment.plan != null && !assessment.fabrication.ready,
      "panel mold planning retains exact native anchors while non-box fill remains a step-3 requirement");
    var interference = machinekit.tooling.InsertAnchorGeometry.reviewMold(cast assessment.plan);
    check(interference.length == 2 && interference.filter(record -> record.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail).length == 0,
      "source anchor pairs clear every actual mold member");
    var baseProcessSpec = ProcessTests.spec();
    var processSpec:materia.tooling.process.CastingProcessSpec = {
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
    var process = materia.tooling.process.CastingProcessAnalysis.analyze(cast assessment.plan, processSpec, 9.80665);
    check(process.fill == null && process.sections == null && process.pour == null && !process.fabrication.ready,
      "non-box source keeps unavailable process reports explicit without a box substitute or aborting the kit");
    check(process.validation.filter(record -> record.rule.startsWith("process.sections.geometry")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported).length == 1,
      "non-box sections remain explicitly unsupported");
    var nativeProcess = materia.tooling.process.CastingProcessAnalysis.analyze(cast assessment.plan,
      processSpec,
      9.80665,
      null,
      machinekit.tooling.CastingFillAnalysis.fromPlan);
    check(nativeProcess.fill != null && nativeProcess.pour != null && nativeProcess.sections == null,
      "native fill enters the shared process and pour pipeline while orthogonal sections remain unsupported");
    var anchorFill:materia.tooling.process.FillAnalysis.FillReport = cast nativeProcess.fill;
    check(anchorFill.trappedPockets.length == 0, "continuous flanges and external hexes create no washer/socket trap");
    check(nativeProcess.castability.proposals.filter(proposal -> proposal.rule.startsWith("process.fill.trap.")).length
      == 0,
      "a genuinely trap-free anchor layout needs no vent or pre-pour seal workaround");
    check(machinekit.tooling.CastingMoldCad.anchorComponents(cast assessment.plan, "seat").length == anchors.length,
      "every source anchor maps to one real flange bolt in the mold");

    check(nativeProcess.validation.filter(record -> record.rule == "process.fill.geometry"
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 1,
      "native source geometry replaces the unavailable fill projection");
    check(nativeProcess.validation.filter(record -> record.rule.startsWith("process.sections.geometry")
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported).length == 1,
      "exact fill does not qualify unsupported geometric section measurements");
    var processDirectory = std.fs.Files.workingDirectory().toString() + "/build/tooling/anchor-process-"
      + nativeProcess.sourceFingerprint.substr(0,
      12);
    machinekit.tooling.ToolingFiles.directory(processDirectory);
    var exportChecks = machinekit.tooling.ToolingProcessExport.write(cast assessment.plan,
      processSpec,
      9.80665,
      processDirectory,
      null,
      null,
      foundation,
      nativeProcess,
      context);
    check(exportChecks.filter(record -> record.rule == "process.fill.cad-volume-agreement"
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 1,
      "exact fill export checks the actual foundation CAD independently of a swept-graph review");
    var exportedFill:Dynamic =
      cadkit.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(processDirectory + "/fill-analysis.json").unwrap());
    check(exportedFill != null && exportedFill.model == "exact-brep-flat-free-surface",
      "export retains the available native fill report when section geometry is unsupported");
    check(cadkit.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(processDirectory + "/pour-plan.json").unwrap()) != null,
      "export retains native fill quantities and pending mixer planning");
    check(cadkit.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(processDirectory + "/section-geometry.json").unwrap()) == null,
      "unimplemented non-box orthogonal sections remain explicitly unavailable");
    var baseChangedSpec = materia.tooling.process.CastingProcessSpec.ProcessSpecs.copy(processSpec);
    var changedSpec:materia.tooling.process.CastingProcessSpec = {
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
    rejects(() -> machinekit.tooling.ToolingProcessExport.write(cast assessment.plan,
      changedSpec,
      9.80665,
      processDirectory,
      null,
      null,
      foundation,
      nativeProcess,
      context),
      "Stale process export report");
    rejects(() -> machinekit.tooling.ToolingProcessExport.write(cast assessment.plan,
      processSpec,
      9.80665,
      processDirectory,
      null,
      null,
      foundation,
      nativeProcess),
      "Process CAD foundation differs from source revision");
    var baseLayered = SinglePocketSetup.document(), lrc = baseLayered.recipe.core, lrh = baseLayered.recipe.hardware;
    // This synthetic bridge fits the 80 mm pocket; the library minimum is not weakened.
    var layeredDocument = withDoc(baseLayered, null, null, withRecipe(baseLayered.recipe, {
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
    var layered = materia.tooling.casting.CastingMoldPlanner.plan(layeredDocument, options), core = layered.cores[0];
    check(core.layers.length > 1
      && materia.tooling.casting.MoldRegions.volume(materia.tooling.casting.MoldCores.foam(core),
      core.id) < materia.tooling.casting.MoldRegions.volume(core.cavity,
      core.id),
      "uplift fixture really has lined and glued stock layers");
    var layeredSettings:materia.tooling.process.FillAnalysis.FillSourceSettings = {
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
    var layeredFill = machinekit.tooling.CastingFillAnalysis.fromPlan(layered, layeredSettings).report;
    check(layeredFill != null, "layered core fill has an exact native report");
    var layeredReport:materia.tooling.process.FillAnalysis.FillReport = cast layeredFill;
    var finalLevel = layeredReport.levels[layeredReport.levels.length - 1],
      coreLift = finalLevel.cores.filter(row -> row.id == core.id)[0];
    check(Math.abs(coreLift.submergedVolumeMm3 - materia.tooling.casting.MoldRegions.volume(core.cavity, core.id))
      < 1e-5,
      "native gross uplift includes lining and adhesive instead of only the separated foam stock");
    var restored = machinekit.assembly.MachineAssembly.decode(foundation.encode());
    check(restored.billOfMaterials().quantity(anchors[0].screw.partNumber) == 2,
      "source assembly round trip preserves actual anchor hardware");
    var owned:Array<cadkit.modeling.Part> = [];
    defer {
      for (part in owned) part.close();
    }
    var mold:materia.tooling.casting.CastingMoldPlan = cast assessment.plan;
    var resin = machinekit.tooling.CastingMoldCad.source(mold);
    owned.push(resin);
    check(Math.abs(materia.tooling.casting.CastHandling.resinVolume(mold.document) - resin.volume()) < 1e-6,
      "effort resin volume subtracts real exposed anchors from the shared source cavities");
    var effort = materia.tooling.export.ToolingFabrication.effort(mold, FabricationTests.spec());
    check(Math.abs(effort.mixMassKg - resin.volume() * mold.document.recipe.mixDensityKgM3 * 1e-9) < 1e-6,
      "anchored orientation mix mass agrees with actual foundation CAD");
    var reconstructed = machinekit.tooling.CastingMoldCad.reconstructed(mold);
    owned.push(reconstructed);
    var missing = resin.subtract(reconstructed);
    owned.push(missing);
    var added = reconstructed.subtract(resin);
    owned.push(added);
    check(missing.volume() + added.volume() < 1e-6, "panel reconstruction includes exact anchor occupancy");
    var metal = machinekit.tooling.CastingMoldCad.steel(mold, "seat");
    owned.push(metal);
    var nominalMass = (resin.volume()
      * mold.document.recipe.mixDensityKgM3 + metal.volume() * mold.document.recipe.steelDensityKgM3) * 1e-9;
    check(Math.abs(nominalMass - mold.handling.castingMassKg) < 1e-6,
      "source anchor moments agree with exact nominal metal/resin mass");
    var composite = foundation.asCastCompositeGeometry();
    owned.push(composite);
    var backing = machinekit.tooling.ToolingBlock.placedBox({
      x: -30.0,
      y: -25.0,
      z: 30.0,
      width: 60.0,
      depth: 50.0,
      height: 30.0
    });
    owned.push(backing);
    var nominalResin = foundation.body.asCastGeometry();
    owned.push(nominalResin);
    var resinGap = backing.subtract(nominalResin), compositeGap = backing.subtract(composite);
    owned.push(resinGap);
    owned.push(compositeGap);
    check(resinGap.volume() > 100 && compositeGap.volume() < 1e-6,
      "Permanent steel anchors fill their real backing occupancy; they are not air voids or extra resin");
    var cut = materia.casting.CastingPatterns.box("test-void",
      materia.casting.CastingFeature.CastingFeatureKind.Lightening,
      [materia.casting.CastingPatterns.face("body.z-min")],
      20,
      20,
      20,
      45,
      0,
      0);
    var hollow = new machinekit.structural.MineralFoundation(new machinekit.component.ComponentValues()
      .setNumber("width", 120).setNumber("depth", 100).setNumber("height",
      80).setToken("features",
      materia.casting.CastingPatterns.encode([cut])),
      foundation.insertLocations());
    var hollowComposite = hollow.asCastCompositeGeometry();
    owned.push(hollowComposite);
    var probe = machinekit.tooling.ToolingBlock.placedBox({
      x: 40.0,
      y: -5.0,
      z: 0.0,
      width: 10.0,
      depth: 10.0,
      height: 10.0
    });
    owned.push(probe);
    var realGap = probe.subtract(hollowComposite);
    owned.push(realGap);
    check(Math.abs(realGap.volume() - 1000) < 1e-6, "Composite backing checks still expose genuine source cavities");
    var actual = foundation.body.geometry();
    owned.push(actual);
    var baseline =
      new machinekit.structural.MineralCasting(foundation.body.values().copy().setToken("embeddedAnchors",
      "[]")).geometry();
    owned.push(baseline);
    check(baseline.volume() - actual.volume() > 100,
      "embedded hardware removes real resin volume beyond the insert recess");
    var detached = machinekit.tooling.ToolingSourceCasting.fromInput(input).geometry();
    owned.push(detached);
    var a = actual.subtractAll([detached]);
    owned.push(a);
    var b = detached.subtractAll([actual]);
    owned.push(b);
    check(a.volume() + b.volume() < 1e-6,
      "detached source resin matches foundation CAD by symmetric difference with real anchor voids");
    var cache = new machinekit.assembly.PosedParts();
    defer cache.close();
    for (hardware in InsertAnchorGeometry.components(spec)) {
      var part = cache.posed(hardware.part, F.compose(F.translation(0, 0, 60), hardware.pose));
      owned.push(part);
      part.shape.setThreadedFaces([]);
      var common = new cadkit.modeling.Part(actual.shape.common(part.shape));
      owned.push(common);
      check(common.volume() < 1e-6, "casting resin excludes actual " + hardware.kind + " hardware");
    }
  }

  static function sourcePattern():Void {
    var values = CastInsert.boxValues(60,
      50, 20).setToken("role", materia.casting.InsertSpec.InsertRole.GenericMount).setToken("holes",
      InsertHoles.tappedBlind(InsertHoles.metricThread(machinekit.standard.FastenerThreads.coarse(6).mating()), 20));
    var source = new CastInsert(values), origin = switch source.insertSpec().origin {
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
    source = new CastInsert(values);
    var rules:materia.casting.InsertAnchorage.InsertAnchorRules = {
      demand: InsertAnchorGeometry.demand(source.insertSpec(), "source-pattern-demand-v1", 1.5, 0, []),
      minimumEmbedmentMm: 10,
      minimumBearingAreaMm2: 20,
      minimumSpacingMm: 5,
      minimumCoverMm: 8
    };
    var points:Array<materia.casting.InsertAnchorage.InsertBackAnchorChoice> = [for (x in [-15.0, 15.0]) {
      id: x < 0 ? "back-left" : "back-right",
      xMm: x, yMm: 0, lengthMm: 25, insertionMm: 8.3, locking: InsertAnchorLock.RetainingCompound(materia.casting
        .CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
    }];
    var anchored = InsertAnchorGeometry.backPattern(source,
      machinekit.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points);
    check(source.insertSpec().holes.length == 1 && anchored.insertSpec().holes.length == 3,
      "source back pattern owns its new holes without mutating the input insert");
    var plan = switch anchored.insertSpec().origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Expected source plan";
    };
    check(plan.holeRoutes.filter(route -> route.holeId == "fixing"
      && route.route == materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting).length == 1,
      "adding anchors never changes a bought-part mounting-hole route");
    check(plan.holeRoutes.filter(route -> route.route
      == materia.casting.InsertManufacturing.InsertHoleRoute.BeforeCasting).length == 2,
      "only the new source anchor holes are declared pre-cast");
    check(InsertAnchorGeometry.components(anchored.insertSpec()).length == 2,
      "source pattern selects actual ISO 4162 flange bolts");
    rejects(() -> InsertAnchorGeometry.backPattern(anchored,
      machinekit.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points),
      "already declared");
    var p0 = points[0];
    points[0] = {
      id: "fixing",
      xMm: p0.xMm,
      yMm: p0.yMm,
      lengthMm: p0.lengthMm,
      insertionMm: p0.insertionMm,
      locking: p0.locking
    };
    rejects(() -> InsertAnchorGeometry.backPattern(source,
      machinekit.standard.FastenerThreads.coarse(6).mating(),
      rules,
      points),
      "Duplicate source anchor hole");
  }

  static function analyticDistances():Void {
    var targets:Array<{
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
      var vectors = [for (p in target.points) new cadkit.modeling.Vector(p.x,
        p.y, p.z)],
        wire = cadkit.modeling.Curve.polyline(vectors,
          true),
        sketch:Null<cadkit.modeling.Sketch> = null,
        cylinder:Null<cadkit.modeling.Part> = null,
        hex:Null<cadkit.modeling.Part> = null;
      try {
        var normal = new cadkit.modeling.Vector(target.normal.x, target.normal.y, target.normal.z);
        var plane = new cadkit.modeling.Plane(vectors[0], vectors[1].subtract(vectors[0]), normal);
        sketch = cadkit.modeling.Sketch.face(wire, [], plane);
        cylinder = cadkit.modeling.Part.cylinderSpan(1, 0, 1);
        hex = cadkit.modeling.Part.prism(cadkit.modeling.Polygon.regular(6, 4), 0, 1);
        var face:materia.casting.InsertAnchorage.AnchorFace = {
          normal: target.normal,
          edges: [for (i in 0...target.points.length) {
            a: target.points[i], b: target.points[(i + 1) % target.points.length]
          }]
        };
        var actual = cylinder.shape.distance(sketch.shape),
          screen = InsertAnchorScreen.cylinderFace({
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
      } catch (error:Exception) {
        if (hex != null) hex.close();
        if (cylinder != null) cylinder.close();
        if (sketch != null) sketch.close();
        wire.close();
        throw error;
      }
      if (hex != null) hex.close();
      if (cylinder != null) cylinder.close();
      if (sketch != null) sketch.close();
      wire.close();
    }
  }
  static function remoteCurvedBoundary():Void {
    var source = new CastInsert(CastInsert.boxValues(60, 50, 20).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    var rule = InsertAnchorSelection.sourceDemandRule("remote-boundary-regression");
    var owned:Array<cadkit.modeling.Part> = [];
    function keep(part:cadkit.modeling.Part):cadkit.modeling.Part {
      owned.push(part);
      return part;
    }
    defer {
      for (part in owned) part.close();
    }
    var body = keep(cadkit.modeling.Part.box(400, 400, 400));
    var cylinder = keep(cadkit.modeling.Part.cylinderSpan(10, 0, 400));
    var cut = keep(machinekit.assembly.PosedParts.moved(cylinder, F.translation(150, 150, 0)));
    var drilled = keep(body.subtract(cut));
    check(drilled.volume() < body.volume() - 100000, "control casting contains a real remote cylindrical opening");
    var pose = F.translation(0, 0, 380);
    var plain = InsertAnchorGeometry.derive("plain-window", source, rule, Casting(body, pose, null), 0);
    var curved = InsertAnchorGeometry.derive("curved-window", source, rule, Casting(drilled, pose, null), 0);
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
    var rows:Array<machinekit.structural.MineralFoundation.CastInsertPlacement> = [];
    for (diameter in [4, 12]) {
      var part = new machinekit.structural.CastInsert(machinekit.structural.CastInsert
        .precastHoles(machinekit.structural.CastInsert.boxValues(100, 80, 30),
        machinekit.structural.InsertHoles.tappedBlind(machinekit.structural.InsertHoles
        .metricThread(machinekit.standard.FastenerThreads.coarse(diameter).mating()),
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
    var values = new machinekit.component.ComponentValues().setNumber("width", 400).setNumber("depth",
      300).setNumber("height",
      100);
    var selected = machinekit.structural.FoundationSizing.anchors(rows, rule, values, true), sizes:Array<Float> = [];
    for (row in selected) switch row.part.insertSpec().anchorage {
      case Bolted(_, anchors):
        for (anchor in anchors) sizes.push(anchor.screw.thread.majorDiameter);
      default:
        throw "Missing common anchor pattern";
    }
    check(sizes.length > 2 && sizes.filter(size -> size != sizes[0]).length == 0,
      "A whole casting uses one smallest passing declared anchor diameter across different demands");
    check(rule.allowedNominalDiametersMm.indexOf(sizes[0]) >= 0, "Common anchors use the shop's declared sizes");
    rule = withAllowed(rule, []);
    var message = "";
    try materia.casting.InsertAnchorage.InsertAnchorSelection.validateRule(rule) catch (error:Exception) message =
      '$error';
    check(message.indexOf("Invalid anchor pattern rule") >= 0, "An empty allowed thread list is rejected");
  }

  public static function main():Void run();

  public static function run():Void {
    commonCastingThread();
    remoteCurvedBoundary();
    analyticDistances();
    sourcePattern();
    var source = fixture(), spec = source.insertSpec();
    var baseThin = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    var thinLigament = withSpec(baseThin, [for (hole in baseThin.holes)
      hole.id == "mounting" ? withHole(hole, null,
      {
        x: 5,
        y: hole.frame.y,
        z: hole.frame.z,
        qx: hole.frame.qx,
        qy: hole.frame.qy,
        qz: hole.frame.qz,
        qw: hole.frame.qw
      })
      : hole]);
    rejects(() -> InsertAnchorGeometry.components(thinLigament), "source hole mounting clearance");
    var baseCol = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    var colliding = withSpec(baseCol, [for (hole in baseCol.holes)
      hole.id == "mounting" ? withHole(hole, null,
      {
        x: 14,
        y: hole.frame.y,
        z: hole.frame.z,
        qx: hole.frame.qx,
        qy: hole.frame.qy,
        qz: hole.frame.qz,
        qw: hole.frame.qw
      })
      : hole]);
    rejects(() -> InsertAnchorGeometry.components(colliding), "source hole mounting clearance");
    var collisionValues = source.values().copy().setToken("holes", InsertHoles.fromNeutral(colliding.holes));
    rejects(() -> new machinekit.structural.MineralFoundation(new machinekit.component.ComponentValues()
      .setNumber("width", 120).setNumber("depth", 100).setNumber("height",
      80),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: new CastInsert(collisionValues),
        pose: F.translation(0, 0, 60),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]),
      "Insert seat: Anchor");
    var encoded = materia.project.CanonicalJson.write(C.record(spec.anchorage));
    check(materia.project.CanonicalJson
      .write(C.record(C.snapshot(cadkit.parametric.DocumentCodec.parseJsonValue(encoded))))
      == encoded,
      "strict source anchor round trip");
    var copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy).reverse();
    check(materia.project.CanonicalJson.write(C.record(C.copy(copy.anchorage))) == encoded,
      "anchor source order is canonical");
    var cb0 = bolts(copy)[0];
    bolts(copy)[0] = withAnchorScrew(cb0, null, null, withScrewDim(cb0.screw, cb0.screw.headHeightMm + 1));
    check(materia.project.CanonicalJson.write(C.record(spec.anchorage)) == encoded,
      "source hardware facts are defensive copies");
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor hardware differs from selected standard components");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    var cf0 = bolts(copy)[0];
    bolts(copy)[0] = withAnchorScrew(cf0, null, null, withScrewDim(cf0.screw, null, cf0.screw.flangeThicknessMm + 0.1));
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor hardware differs from selected standard components");
    var parts = InsertAnchorGeometry.components(spec);
    var screwGeometry = parts[0].part.geometry();
    {
      defer screwGeometry.close();
      check(screwGeometry.shape.threadedFaces().length == 1,
        "real anchor component retains its external thread metadata");
    }
    check(parts.length == 2, "two real flange bolts, with no separate washer");
    check(parts.filter(p -> (p.part is machinekit.standard.HexFlangeBolt)).length == 2,
      "anchors use standard BOM components");
    for (anchor in bolts(spec)) {
      var screw = parts.filter(p -> p.anchorId == anchor.id && p.kind == InsertAnchorComponentKind.Bolt)[0];
      var tip = F.transformPoint(screw.pose, 0, 0, -anchor.screw.lengthMm);
      var hole = spec.holes.filter(h -> h.id == anchor.holeId)[0];
      check(Math.abs(tip.z - anchor.insertionMm) < 1e-8 && Math.abs(tip.x - hole.frame.x) < 1e-8,
        "actual screw tip has its declared insertion in the source hole");
      check(Math.abs(screw.pose.z - (anchor.insertionMm - anchor.screw.lengthMm)) < 1e-8,
        "the continuous flange starts on the declared bearing plane");
    }
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy)[0] = withAnchorScrew(bolts(copy)[0], null, 1);
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor source thread fit fails");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    var stockedHoles = [for (hole in copy.holes) withHole(hole, null,
      hole.id != "mounting" ? {
        x: hole.frame.x, y: hole.frame.y, z: 1,
        qx: hole.frame.qx, qy: hole.frame.qy, qz: hole.frame.qz, qw: hole.frame.qw
      } : hole.frame,
      hole.depth - 1,
      null,
      hole.threadDepth != null ? hole.threadDepth - 1 : hole.threadDepth,
      null,
      hole.threadDepth != null)];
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
    var stocked = InsertAnchorGeometry.components(copy), first = stocked[0], anchor = bolts(copy)[0];
    var stockedTip = F.transformPoint(first.pose, 0, 0, -anchor.screw.lengthMm);
    check(Math.abs(stockedTip.z - 1 - anchor.insertionMm) < 1e-8,
      "disposable back stock never counts toward permanent source thread engagement");
    var rules = switch copy.anchorage {
      case Bolted(r, _):
        r;
      default:
        throw "Expected bolt rules";
    };
    // A small counterbore clears the incomplete upper thread, but cannot
    // contain the much wider flange. Interval fit must not certify its head.
    var cbHoles = [for (hole in copy.holes)
      hole.id != "mounting" ? withHole(hole, null, null, null, null, null, {diameter: 8, depth: 3}, false,
      true) : hole];
    copy = withSpec(copy, cbHoles, InsertAnchorGeometry.choose(withSpec(copy, cbHoles), rules, [for (a in bolts(copy)) {
      id: a.id, holeId: a.holeId, lengthMm: 12, insertionMm: 11.5,
      locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput
        .Unresolved("Anchor retaining compound and cure/torque evidence"))
    }]));
    var occupied = bolts(copy)[0], serviceHole = copy.holes.filter(h -> h.id == occupied.holeId)[0];
    var rawHole = materia.casting.InsertStages.holes(copy,
      materia.casting.InsertStages.InsertStage.BeforeCasting).filter(h -> h.id == occupied.holeId)[0];
    var bearing = C.bearingFrame(serviceHole, occupied);
    var fit = materia.casting.ThreadedFastenerFit.checkIntervals(serviceHole,
      serviceHole.frame,
      {shankLength: occupied.screw.lengthMm, threadedLength: occupied.screw.threadedLengthMm, bearingFrame: bearing},
      occupied.id).concat(materia.casting.ThreadedFastenerFit.checkIntervals(rawHole,
      rawHole.frame,
      {shankLength: occupied.screw.lengthMm, threadedLength: occupied.screw.threadedLengthMm, bearingFrame: bearing},
      occupied.id));
    check(fit.filter(f -> !f.passed).length == 0,
      "raw-stock collision control passes every source and pre-cast thread-fit rule");
    rejects(() -> InsertAnchorGeometry.components(copy), "Anchor flange intersects pre-cast steel");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    bolts(copy)[0] = withAnchorScrew(bolts(copy)[0], "missing");
    rejects(() -> InsertSpecCodec.snapshot(InsertSpecCodec.record(copy)), "Unknown anchor source hole");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], null, null, null, materia.casting.InsertHole.HoleExtent.Through);
    rejects(() -> C.references(copy.anchorage, copy.body, copy.holes, copy.origin, copy.interfaces),
      "Anchor requires a blind source tap");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], null, F.translation(-15, 0, 20));
    rejects(() -> C.references(copy.anchorage, copy.body, copy.holes, copy.origin, copy.interfaces), "back face");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    copy.holes[0] = withHole(copy.holes[0], null, null, copy.holes[0].depth + 0.1);
    rejects(() -> InsertSpecCodec.snapshot(InsertSpecCodec.record(copy)), "back-wall rule");
    copy = InsertSpecCodec.snapshot(InsertSpecCodec.record(spec));
    var hf0 = copy.holes[0].frame;
    copy.holes[0] = withHole(copy.holes[0], null,
      {x: 29, y: hf0.y, z: hf0.z, qx: hf0.qx, qy: hf0.qy, qz: hf0.qz, qw: hf0.qw});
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
      anchors: new Array<Dynamic>()
    })),
      "requires 1..256 anchors");
    var old = materia.casting.CastingRecordCodec.withoutField(InsertSpecCodec.record(spec), "anchorage");
    rejects(() -> InsertSpecCodec.snapshot(old), "Unexpected casting record fields");
    var input:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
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
    var manufacturing = materia.tooling.casting.InsertManufacturingPlan.build(input);
    check(manufacturing.operations.filter(op -> op.kind
      == materia.tooling.casting.InsertManufacturingPlan.InsertOperationKind.FitAnchors
      && op.stage == materia.tooling.casting.InsertManufacturingPlan.InsertOperationStage.BeforeCasting).length == 2,
      "each source anchor appears in the pre-cast operation sheet");
    var checks = materia.casting.InsertAnchorage.InsertAnchorageChecks.check(input);
    check(checks.filter(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail).length == 0,
      "valid nominal anchor limits pass their implemented checks");
    check(checks.filter(c -> c.rule.indexOf(".capacity") >= 0
      && c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending).length == 1,
      "capacity requires physical evidence");
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks).ready,
      "nominal thread fit cannot qualify casting occupancy or capacity");
    var origLocked = bolts(spec)[0];
    var shoulderAnchors = [withAnchorScrew(origLocked, null, null, null, InsertAnchorLock.Shoulder)]
      .concat(bolts(spec).slice(1));
    var shoulderInput:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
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
    check(materia.casting.InsertAnchorage.InsertAnchorageChecks.check(shoulderInput)
      .filter(c -> c.rule.indexOf(".locking") >= 0
      && c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported).length == 1,
      "an undeclared physical shoulder stays Unsupported even with nominal standard hardware");
    foundationGeometry(source);
    println('InsertAnchorTests: $assertions assertions passed');
  }
}
