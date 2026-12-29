import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingFeature;
import materia.casting.CastingFeature.CastingDimension;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.CastingPrism;
import materia.casting.CastingRecordCodec;
import materia.casting.InsertHole;
import materia.casting.InsertManufacturing;
import materia.casting.InsertMaterial.InsertMaterialSpec;
import materia.casting.InsertOrigin;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertSpec.InsertFinish;
import materia.casting.InsertSpec.InsertRole;
import materia.casting.InterfaceRequirement;
import materia.fabrication.testing.SpecFixtures;
import materia.fabrication.testing.TestInsertHoles;
import materia.fabrication.testing.ToolingTestRules;
import materia.project.CanonicalJson;
import materia.tooling.ReleaseSystem;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingEnums.CoatedFace;
import materia.tooling.ToolingEnums.ContactFace;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.ToolingEnums.StockDirection;
import materia.tooling.ToolingEnums.ToolingLengthUnit;
import materia.tooling.ToolingRecipe;
import materia.tooling.ToolingRecipe.FixtureReceiver;
import materia.tooling.ToolingRecipe.ToolingHardware;
import materia.tooling.ToolingReview;
import materia.tooling.casting.CastingSetup;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.CastingStrategies.CastingStrategyRule;
import materia.tooling.casting.CastingStrategies.WithdrawalAxis;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.tooling.casting.CoreStockSpec;
import materia.tooling.casting.FormerConstruction.FormerRecipe;
import materia.tooling.casting.InsertFixturePlanner.FixtureScrewStock;
import materia.tooling.casting.InsertFixturePlanner.InsertPlateOptions;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;
import materia.tooling.casting.InsertFixturePlanner.InsertPlateSite;
import materia.tooling.panel.PanelAssemblyPlan.PanelPlacement;
import materia.tooling.panel.PanelPlan;
import materia.tooling.panel.PanelStockSpec;

private typedef HolePatch = {
  var ?id:String;
  var ?frame:AssemblyFrame;
  var ?diameter:Float;
  var ?depth:Float;
  var ?extent:HoleExtent;
  var ?thread:InsertThread;
  var ?tapDrill:Float;
  var ?threadDepth:Float;
  var ?clearanceDiameter:Float;
  var ?counterbore:InsertCounterbore;
  var ?relief:InsertBoreRelief;
  var ?limits:InsertHoleLimits;
}

private typedef InsertPatch = {
  var ?body:InsertBody;
  var ?holes:Array<InsertHole>;
  var ?origin:InsertOrigin;
  var ?interfaces:Array<InterfaceRequirement>;
  var ?material:InsertMaterialSpec;
  var ?pose:AssemblyFrame;
  var ?role:InsertRole;
  var ?finish:InsertFinish;
}

private typedef RecipePatch = {
  var ?former:FormerRecipe;
  var ?featureRules:Array<CastingStrategyRule>;
  var ?panel:PanelStockSpec;
  var ?core:CoreStockSpec;
  var ?hardware:ToolingHardware;
  var ?minimumLigament:Float;
  var ?releaseSystem:ReleaseSystem;
  var ?processEvidence:Array<String>;
}

/** Pure records/codec tests: this target has no CAD or MachineKit dependency. */
class ToolingTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function rejects(fn:() -> Void, expected:String):Void {
    var message:Null<String> = null;
    try fn() catch (e:Exception) message = '$e';
    check(message != null && message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function withFrame(f:AssemblyFrame, ?x:Float, ?z:Float,
      ?qw:Float):AssemblyFrame return AssemblyFrame(x ?? f.x, f.y, z ?? f.z, f.qx, f.qy, f.qz, qw ?? f.qw);

  static function withDraft(d:CastingDraft, ?degrees:Float,
      ?axis:{x:Float, y:Float, z:Float}):CastingDraft return {
        degrees: degrees ?? d.degrees,
        axis: axis ?? d.axis
      };

  static function withGeometry(g:CastingGeometry, ?solid:CastingGeometrySolid,
      ?pose:AssemblyFrame):CastingGeometry return {
        solid: solid ?? g.solid,
        pose: pose ?? g.pose
      };

  static function withFeature(f:CastingFeature, ?kind:CastingFeatureKind, ?geometry:CastingGeometry,
      ?draft:CastingDraft):CastingFeature return {
        id: f.id,
        kind: kind ?? f.kind,
        geometry: geometry ?? f.geometry,
        openings: f.openings,
        draft: draft ?? f.draft,
        cornerRadius: f.cornerRadius,
        owner: f.owner,
        adjustable: f.adjustable
      };

  static function withPrism(p:CastingPrism, ?profile:Array<CastingPoint2>,
      ?height:Float):CastingPrism return {
        id: p.id,
        profile: profile ?? p.profile,
        height: height ?? p.height,
        pose: p.pose
      };

  static function withHoleLimits(l:InsertHoleLimits, ?policyId:String,
      ?threaded:Null<{minEngagement:Float, minTipGap:Float}>):InsertHoleLimits return {
        policyId: policyId ?? l.policyId,
        threaded: threaded ?? l.threaded,
        minBack: l.minBack,
        minWall: l.minWall,
        minClearance: l.minClearance,
        overrides: l.overrides
      };

  static function withHole(h:InsertHole, patch:HolePatch):InsertHole return {
    id: patch.id ?? h.id,
    frame: patch.frame ?? h.frame,
    diameter: patch.diameter ?? h.diameter,
    depth: patch.depth ?? h.depth,
    extent: patch.extent ?? h.extent,
    thread: patch.thread ?? h.thread,
    tapDrill: patch.tapDrill ?? h.tapDrill,
    threadDepth: patch.threadDepth ?? h.threadDepth,
    clearanceDiameter: patch.clearanceDiameter ?? h.clearanceDiameter,
    counterbore: patch.counterbore ?? h.counterbore,
    relief: patch.relief ?? h.relief,
    limits: patch.limits ?? h.limits
  };

  static function withManufacturing(m:InsertManufacturing, ?material:InsertMaterialSpec,
      ?holeRoutes:Array<{holeId:String, route:InsertHoleRoute}>):InsertManufacturing return {
        material: material ?? m.material,
        blank: m.blank,
        holeRoutes: holeRoutes ?? m.holeRoutes,
        mountingRequirements: m.mountingRequirements,
        inspections: m.inspections,
        processReference: m.processReference
      };

  static function withCatalogue(c:CatalogueInsert, ?reference:String, ?revision:String,
      ?holePolicyId:String):CatalogueInsert return {
        manufacturer: c.manufacturer,
        reference: reference ?? c.reference,
        revision: revision ?? c.revision,
        holePolicyId: holePolicyId ?? c.holePolicyId,
        document: c.document,
        geometryBasis: c.geometryBasis,
        geometryFingerprint: c.geometryFingerprint,
        evidence: c.evidence
      };

  static function withInsert(i:CastingToolingInsert, patch:InsertPatch):CastingToolingInsert return {
    id: i.id,
    body: patch.body ?? i.body,
    holes: patch.holes ?? i.holes,
    origin: patch.origin ?? i.origin,
    anchorage: i.anchorage,
    interfaces: patch.interfaces ?? i.interfaces,
    material: patch.material ?? i.material,
    pose: patch.pose ?? i.pose,
    role: patch.role ?? i.role,
    label: i.label,
    positionTolerance: i.positionTolerance,
    finish: patch.finish ?? i.finish
  };

  static function withInput(i:CastingToolingInput, ?envelope:Array<CastingPrism>,
      ?features:Array<CastingFeature>, ?inserts:Array<CastingToolingInsert>):CastingToolingInput return {
        id: i.id,
        revision: i.revision,
        lengthUnit: i.lengthUnit,
        datumScheme: i.datumScheme,
        interfaceContext: i.interfaceContext,
        interfaces: i.interfaces,
        envelope: envelope ?? i.envelope,
        features: features ?? i.features,
        postCureInserts: i.postCureInserts,
        inserts: inserts ?? i.inserts,
        liftingPoints: i.liftingPoints
      };

  static function withSetup(s:CastingSetup, sourceFingerprint:String):CastingSetup return {
    id: s.id,
    revision: s.revision,
    sourceFingerprint: sourceFingerprint,
    fillHeightMm: s.fillHeightMm,
    freeboardMm: s.freeboardMm,
    sourceToMold: s.sourceToMold
  };

  static function withStrategyRule(r:CastingStrategyRule, ?preferredAxis:WithdrawalAxis,
      ?useEPSAboveBoardThickness:Bool):CastingStrategyRule return {
        kind: r.kind,
        opening: r.opening,
        strategy: r.strategy,
        priority: r.priority,
        preferredAxis: preferredAxis ?? r.preferredAxis,
        useEPSAboveBoardThickness: useEPSAboveBoardThickness ?? r.useEPSAboveBoardThickness
      };

  static function withStock(s:PanelStockSpec, ?nominalThickness:Float,
      ?measuredThickness:Float):PanelStockSpec return {
        materialSpec: s.materialSpec,
        nominalThickness: nominalThickness ?? s.nominalThickness,
        measuredThickness: measuredThickness ?? s.measuredThickness,
        thicknessVariation: s.thicknessVariation,
        width: s.width,
        height: s.height,
        coatedFace: s.coatedFace,
        allowedRotations: s.allowedRotations,
        directionConstraint: s.directionConstraint
      };

  static function withCore(c:CoreStockSpec, ?densityKgM3:Float,
      ?compressionStrengthPa:Float, ?compressionStrainFraction:Float,
      ?maximumTemperatureC:Float, ?evidence:Array<String>):CoreStockSpec return {
        materialSpec: c.materialSpec,
        width: c.width,
        depth: c.depth,
        height: c.height,
        densityKgM3: densityKgM3 ?? c.densityKgM3,
        compressionStrengthPa: compressionStrengthPa ?? c.compressionStrengthPa,
        compressionStrainFraction: compressionStrainFraction ?? c.compressionStrainFraction,
        maximumTemperatureC: maximumTemperatureC ?? c.maximumTemperatureC,
        evidence: evidence ?? c.evidence
      };

  static function withHardware(h:ToolingHardware, fixtureReceiver:FixtureReceiver):ToolingHardware return {
    fixtureReceiver: fixtureReceiver,
    plugDepth: h.plugDepth,
    plugMaterial: h.plugMaterial,
    sealMargin: h.sealMargin,
    sealMaterial: h.sealMaterial,
    minimumBridgeWidth: h.minimumBridgeWidth,
    locatingPinDiameter: h.locatingPinDiameter,
    supportScrewDiameter: h.supportScrewDiameter,
    supportClearanceDiameter: h.supportClearanceDiameter,
    secondaryPinTravel: h.secondaryPinTravel,
    padDepth: h.padDepth,
    labelOffset: h.labelOffset,
    datumThickness: h.datumThickness,
    datumPostWidth: h.datumPostWidth,
    formerFlangeThickness: h.formerFlangeThickness,
    formerFlangeMargin: h.formerFlangeMargin,
    fixturePinDiameter: h.fixturePinDiameter,
    fixturePinEmbed: h.fixturePinEmbed,
    fixturePinSpacing: h.fixturePinSpacing,
    fixtureSlotToolDiameter: h.fixtureSlotToolDiameter
  };

  static function withReleaseAgent(a:ReleaseAgent, coats:Int):ReleaseAgent return {
    reference: a.reference,
    coats: coats,
    drySeconds: a.drySeconds,
    buffSeconds: a.buffSeconds,
    recoatSeconds: a.recoatSeconds,
    cureSeconds: a.cureSeconds
  };

  static function withReleaseSystem(s:ReleaseSystem, agent:ReleaseAgent):ReleaseSystem return {
    sealer: s.sealer,
    agent: agent,
    pva: s.pva,
    epsCovering: s.epsCovering,
    epsSafety: s.epsSafety
  };

  static function withFormer(f:FormerRecipe, stocks:Array<PanelStockSpec>):FormerRecipe return {
    pocketScrew: f.pocketScrew,
    stocks: stocks,
    finishingStockMm: f.finishingStockMm,
    toleranceMm: f.toleranceMm,
    cutters: f.cutters
  };

  static function withRecipe(r:ToolingRecipe, patch:RecipePatch):ToolingRecipe return {
    former: patch.former ?? r.former,
    featureRules: patch.featureRules ?? r.featureRules,
    designReview: r.designReview,
    id: r.id,
    revision: r.revision,
    panel: patch.panel ?? r.panel,
    core: patch.core ?? r.core,
    jointClearance: r.jointClearance,
    jointLiningAllowance: r.jointLiningAllowance,
    jointMachiningAllowance: r.jointMachiningAllowance,
    hardware: patch.hardware ?? r.hardware,
    coreWireAxis: r.coreWireAxis,
    adhesiveLineThickness: r.adhesiveLineThickness,
    mixDensityKgM3: r.mixDensityKgM3,
    steelDensityKgM3: r.steelDensityKgM3,
    handlingLoadFactor: r.handlingLoadFactor,
    linerThickness: r.linerThickness,
    routerDiameter: r.routerDiameter,
    minimumLigament: patch.minimumLigament ?? r.minimumLigament,
    resinSpec: r.resinSpec,
    releaseSystem: patch.releaseSystem ?? r.releaseSystem,
    adhesiveSpec: r.adhesiveSpec,
    processEvidence: patch.processEvidence ?? r.processEvidence
  };

  static function withDoc(d:ToolingDocument, ?input:CastingToolingInput, ?setup:CastingSetup,
      ?recipe:ToolingRecipe):ToolingDocument return {
        input: input ?? d.input,
        setup: setup ?? d.setup,
        recipe: recipe ?? d.recipe
      };

  static function withPanel(p:PanelPlan, ?contactFace:ContactFace, ?labelSide:MachiningSide):PanelPlan return {
    id: p.id,
    revision: p.revision,
    stock: p.stock,
    operations: p.operations,
    minimumLigament: p.minimumLigament,
    contactFace: contactFace ?? p.contactFace,
    contactOpenings: p.contactOpenings,
    labelSide: labelSide ?? p.labelSide,
    labelX: p.labelX,
    labelY: p.labelY
  };

  static function withScrewStock(s:FixtureScrewStock, ?lengths:Array<Float>,
      ?threadedLength:Float):FixtureScrewStock return {
        thread: s.thread,
        lengths: lengths ?? s.lengths,
        threadedLength: threadedLength ?? s.threadedLength,
        washerThickness: s.washerThickness,
        driverDiameter: s.driverDiameter,
        driverToolDiameter: s.driverToolDiameter
      };

  static function withPlateOptions(o:InsertPlateOptions, ?insertIds:Array<String>,
      ?screwStock:Array<FixtureScrewStock>):InsertPlateOptions return {
        id: o.id,
        insertIds: insertIds ?? o.insertIds,
        contactZ: o.contactZ,
        edgeMargin: o.edgeMargin,
        locatorEndInset: o.locatorEndInset,
        locatorSideInset: o.locatorSideInset,
        screwStock: screwStock ?? o.screwStock
      };

  static function withPlateSite(s:InsertPlateSite, screwLength:Float):InsertPlateSite return {
    id: s.id,
    insertId: s.insertId,
    sourceHoleId: s.sourceHoleId,
    entry: s.entry,
    thread: s.thread,
    screwLength: screwLength,
    insertion: s.insertion,
    engagement: s.engagement,
    clearanceDiameter: s.clearanceDiameter,
    washerThickness: s.washerThickness,
    driverDiameter: s.driverDiameter,
    plug: s.plug
  };

  static function withPlatePlan(p:InsertPlatePlan, sites:Array<InsertPlateSite>):InsertPlatePlan return {
    document: p.document,
    options: p.options,
    assembly: p.assembly,
    sites: sites,
    penetrations: p.penetrations,
    primary: p.primary,
    secondary: p.secondary,
    clampPoints: p.clampPoints,
    validation: p.validation,
    changeRequests: p.changeRequests,
    masks: p.masks
  };

  static function relievedFixing():Void {
    final baseHole = TestInsertHoles.through(5, 25)[0];
    final threadedLimits = {minEngagement: 6.0, minTipGap: 1.0};
    var hole = withHole(baseHole, {
      frame: F.identity(),
      extent: Blind,
      thread: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      tapDrill: 5,
      threadDepth: 6,
      clearanceDiameter: 6.6,
      limits: withHoleLimits(baseHole.limits, null, threadedLimits)
    });
    final hardware = fixture().recipe.hardware;
    check(materia.tooling.casting.InsertFixturePlanner.select(hole,
      F.identity(),
      F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      hardware) == null,
      "short blind thread has no tip clearance without an explicit relief");
    hole = withHole(hole, {relief: {diameter: 6.2, start: 6}});
    final fixing = materia.tooling.casting.InsertFixturePlanner.select(hole,
      F.identity(),
      F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      hardware);
    check(fixing != null && fixing.engagement == 6 && fixing.clearanceDiameter == 6.6 && fixing.plug == null,
      "source relief permits short-thread fixing without a buried plug");
    hole = withHole(hole, {limits: withHoleLimits(hole.limits, null, {minEngagement: 7.0, minTipGap: 1.0})});
    check(materia.tooling.casting.InsertFixturePlanner.select(hole,
      F.identity(),
      F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      hardware) == null,
      "deep relief never contributes thread engagement");
  }

  static function boardLimitedStrategy():Void {
    final baseDoc = fixture();
    var feature = withFeature(baseDoc.input.features[0], ServiceOpening);
    var document = withDoc(baseDoc,
      withInput(baseDoc.input, null, [feature, baseDoc.input.features[1]]),
      null,
      withRecipe(baseDoc.recipe, {
        featureRules: [for (rule in baseDoc.recipe.featureRules) withStrategyRule(rule, null, true)]
      }));

    var selected = materia.tooling.casting.CastingStrategies.resolve(document)[0];
    check(selected.strategy == SacrificialEPS,
      "A deep body-open pocket uses EPS by recipe, without a feature-ID override");
    feature = withFeature(feature, null, withGeometry(feature.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(10, 80, 61))));
    document = withDoc(document, withInput(document.input, null, [feature, document.input.features[1]]));
    selected = materia.tooling.casting.CastingStrategies.resolve(document)[0];
    check(selected.strategy == SacrificialEPS,
      "A thin dimension without an opening cannot turn a deep pocket into a board former");
    feature = withFeature(feature, null, withGeometry(feature.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(100, 80, 11))));
    document = withDoc(document, withInput(document.input, null, [feature, document.input.features[1]]));
    selected = materia.tooling.casting.CastingStrategies.resolve(document)[0];
    check(selected.strategy == ReusableFormer, "A shallow opening fits the declared board");
    feature = withFeature(feature, null, withGeometry(feature.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(100, 80, 110)),
      withFrame(feature.geometry.pose, null, -100)));
    document = withDoc(document, withInput(document.input, null, [feature, document.input.features[1]]));
    selected = materia.tooling.casting.CastingStrategies.resolve(document)[0];
    check(selected.strategy == ReusableFormer,
      "Stock selection uses the finished 10 mm cavity, not the 110 mm intent cut");
    feature = withFeature(feature, null, withGeometry(feature.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(100, 80, 61)),
      withFrame(feature.geometry.pose, null, -1)));
    final stocks = document.recipe.former.stocks;
    final updatedStocks = [for (i in 0...stocks.length) i == 0 ? withStock(stocks[i], null, 70) : stocks[i]];
    document = withDoc(document,
      withInput(document.input, null, [feature, document.input.features[1]]),
      null,
      withRecipe(document.recipe, {former: withFormer(document.recipe.former, updatedStocks)}));
    selected = materia.tooling.casting.CastingStrategies.resolve(document)[0];
    check(selected.strategy == ReusableFormer,
      "Changing declared stock thickness changes the rule, not source geometry");
    final rawList =
      CastingRecordCodec.asList(CastingRecordCodec.parseJsonValue(CanonicalJson.write(document.recipe.featureRules)));
    if (rawList == null) throw "Expected feature rules list";
    final raw = std.json.JsonValue.List([
      for (i in 0...rawList.length) i == 0
        ? CastingRecordCodec.withField(rawList[i], "useEPSAboveBoardThickness",
        "yes") : CanonicalJson.toJsonValue(rawList[i])
    ]);
    rejects(() -> materia.tooling.casting.CastingStrategies.snapshotRules(raw), "Invalid casting strategy board limit");
  }

  static function epsFillPortal():Void {
    final baseDoc = fixture();
    var feature = materia.casting.CastingPatterns.box("multiple-portals",
      Lightening,
      [for (face in ["body.y-min",
      "body.y-max", "body.z-min", "body.z-max"]) materia.casting.CastingPatterns.face(face)],
      100,
      180,
      100);
    final input = withInput(baseDoc.input, null, [feature], []);
    var document = withDoc(baseDoc,
      input,
      withSetup(baseDoc.setup, ToolingCodec.inputFingerprint(input)),
      withRecipe(baseDoc.recipe, {
        featureRules: [for (rule in baseDoc.recipe.featureRules) withStrategyRule(rule, X)]
      }));
    final selected = materia.tooling.casting.CastingStrategies.resolve(document);
    check(selected[0].withdrawal != null && selected[0].withdrawal.z == 1,
      "EPS with a fill-face opening uses that declared portal despite other open sides");
    feature.openings.reverse();
    check(ToolingCodec.canonical(selected)
      == ToolingCodec.canonical(materia.tooling.casting.CastingStrategies.resolve(document)),
      "EPS fill access does not depend on opening order");
    feature = withFeature(feature, Clearance, null, withDraft(feature.draft, null, {x: 1, y: 0, z: 0}));
    document = withDoc(document, withInput(document.input, null, [feature]));
    rejects(() -> materia.tooling.casting.CastingStrategies.resolve(document), "Ambiguous feature withdrawal");
  }

  static function routedSocketFaces():Void {
    final rotations = [
      [1.0, 0, 0, 0, 1, 0, 0, 0, 1],
      [1.0, 0, 0, 0, -1, 0, 0, 0, -1],
      [1.0, 0, 0, 0, 0, -1, 0, 1, 0],
      [1.0, 0, 0, 0, 0, 1, 0, -1, 0],
      [0.0, 0, 1, 0, 1, 0, -1, 0, 0],
      [0.0, 0, -1, 0, 1, 0, 1, 0, 0]
    ];
    for (rotation in rotations) {
      for (positive in [false, true]) {
        final r = withRecipe(fixture().recipe, {minimumLigament: 2});
        final basePanel = materia.tooling.panel.PanelJoints.blank("socket-receiver",
          100,
          100,
          r.panel,
          r.routerDiameter,
          r.minimumLigament);
        final panel = withPanel(basePanel,
          positive
          ? materia.tooling.ToolingEnums.ContactFace.PositiveZ : materia.tooling.ToolingEnums.ContactFace.NegativeZ,
          positive
          ? materia.tooling.ToolingEnums.MachiningSide.NegativeZ
          : materia.tooling.ToolingEnums.MachiningSide.PositiveZ);
        final receiver:PanelPlacement = {
          panel: panel,
          pose: F.fromRotationMatrix(31, -27, 92, rotation),
          withdrawal: {x: 0, y: 0, z: 1}
        };
        final frame = materia.tooling.casting.CoreSupports.socketFrame(receiver);
        final cavity = materia.tooling.casting.CastingMoldPlanner.box(60,
          40,
          30,
          F.compose(frame, F.translation(50, positive ? 50 : -50, 0)));
        final built = materia.tooling.casting.CoreSupports.routedSocket(cavity, "side-pocket", r, receiver);
        final core = built.core;
        final operation = receiver.panel.operations.filter(op -> op.id == core.support.socketOperationId)[0];
        check(operation.side == (positive
          ? materia.tooling.ToolingEnums.MachiningSide.PositiveZ
          : materia.tooling.ToolingEnums.MachiningSide.NegativeZ),
          "Socket opens on the actual receiving face");
        check(built.penetration.panelId == panel.id && built.penetration.coreId == core.id,
          "Every socket penetration names its core and receiver");
        final actual = materia.tooling.casting.MoldCores.singleBox(core.cavity, core.id);
        check(Math.abs(actual.x - cavity.x) + Math.abs(actual.y - cavity.y) + Math.abs(actual.z - cavity.z)
          + Math.abs(actual.width - cavity.width) + Math.abs(actual.depth - cavity.depth)
          + Math.abs(actual.height - cavity.height) < 1e-6,
          "Routed support preserves the exact source cavity on every Cartesian face");
        final foot:materia.tooling.casting.CoreSupport.CoreFoot = core.support.foot
          ?? throw Exception("Missing foot");
        check(foot != null && core.support.panelIds[0] == panel.id, "Routed EPS foot belongs to its actual panel");
        final origin = F.transformPoint(F.inverse(frame),
          foot.cutting.stockToMold.x,
          foot.cutting.stockToMold.y,
          foot.cutting.stockToMold.z);
        check(origin.z < 0 && origin.z > -r.panel.measuredThickness,
          "Foot stock occupies only the receiving panel socket");
      }
    }
  }

  static function fixtureFaces():Void {
    final document = fixture();
    final baseHole = document.input.inserts[0].holes[0];
    final hole = withHole(baseHole, {
      frame: F.fromRotationMatrix(0, 0, 20, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      diameter: 5,
      depth: 12,
      extent: Blind,
      thread: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      tapDrill: 5,
      threadDepth: 9,
      clearanceDiameter: 6.6,
      limits: withHoleLimits(baseHole.limits, null, {
        minEngagement: 6,
        minTipGap: 1
      })
    });
    final rotations = [
      [1.0, 0, 0, 0, 1, 0, 0, 0, 1],
      [1.0, 0, 0, 0, -1, 0, 0, 0, -1],
      [1.0, 0, 0, 0, 0, -1, 0, 1, 0],
      [1.0, 0, 0, 0, 0, 1, 0, -1, 0],
      [0.0, 0, 1, 0, 1, 0, -1, 0, 0],
      [0.0, 0, -1, 0, 1, 0, 1, 0, 0]
    ];
    for (rotation in rotations) {
      final pose = F.fromRotationMatrix(31, -27, 92, rotation);
      final face = F.compose(pose, F.translation(0, 0, 20));
      final selected = materia.tooling.casting.InsertFixturePlanner.select(hole, pose, face, document.recipe.hardware);
      check(selected != null && selected.engagement == 6 && selected.clearanceDiameter == 6.6,
        "Source fixing works on every Cartesian support face");
      final wrongFace = F.compose(face, F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
      check(materia.tooling.casting.InsertFixturePlanner.select(hole, pose, wrongFace, document.recipe.hardware)
        == null,
        "Opposite face orientation cannot select the source thread");
      check(materia.tooling.casting.InsertFixturePlanner.select(hole,
        pose,
        F.compose(face, F.translation(0, 0, 1)),
        document.recipe.hardware) == null,
        "A different parallel support plane cannot select the source thread");
    }
  }

  static function fixturePanelFaces():Void {
    final rectangle = materia.tooling.panel.PanelContours.rectangle(0, 0, 100, 40);
    check(materia.casting.CastingProfileGeometry.containsRect(rectangle, 20, 0, 40, 40),
      "Receiver footprint may touch its straight panel boundary");
    check(!materia.casting.CastingProfileGeometry.containsRect(rectangle, 20, -0.01, 40, 40.01),
      "A real footprint breakout remains rejected");
    final rotations = [
      [1.0, 0, 0, 0, 1, 0, 0, 0, 1],
      [1.0, 0, 0, 0, -1, 0, 0, 0, -1],
      [1.0, 0, 0, 0, 0, -1, 0, 1, 0],
      [1.0, 0, 0, 0, 0, 1, 0, -1, 0],
      [0.0, 0, 1, 0, 1, 0, -1, 0, 0],
      [0.0, 0, -1, 0, 1, 0, 1, 0, 0]
    ];
    final sample = fixture().input.inserts[0];
    final size = materia.casting.InsertSpec.InsertBodyCodec.box(sample.body, sample.id);
    final shapes = [
      materia.casting.CastingSolid.Box(size.width, size.depth, size.height),
      materia.casting.CastingSolid.Cylinder(16, size.height),
      materia.casting.CastingSolid.Cylinder(8, size.height)
    ];
    for (shape in shapes) {
      for (rotation in rotations) {
        final document = fixture();
        final baseSource = document.input.inserts[0];
        final diameter:Null<Float> = switch shape {
          case Cylinder(d, _):
            d;
          case Box(_, _, _):
            null;
        };
        final thin = diameter != null && diameter == 8;
        final source = withInsert(baseSource, {
          body: materia.casting.InsertSpec.InsertBody.Primitive(shape),
          holes: thin ? [withHole(baseSource.holes[0], {diameter: 6, clearanceDiameter: 6.6})] : baseSource.holes
        });
        final transform = F.fromRotationMatrix(31, -27, 92, rotation);
        final stock = F.compose(transform, source.pose);
        final face = F.compose(stock,
          F.translation(0, 0, size.height));
        final thickness = document.recipe.panel.measuredThickness;
        final pose = F.compose(F.compose(face, F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
          F.translation(-50, -50, -thickness));
        var panel = withPanel(materia.tooling.panel.PanelJoints.blank("face-fixture", 100, 100, document.recipe.panel,
          6,
          2), materia.tooling.ToolingEnums.ContactFace.PositiveZ);
        panel.operations.push(materia.tooling.panel.PanelJoints.operation("mask-access",
          materia.tooling.panel.PanelPlan.PanelOperationKind.Drill,
          materia.tooling.panel.PanelContours.circle(50, 50, thin ? 3.3 : 4.5),
          thickness,
          thin ? 6.6 : 9, {
            side: materia.tooling.ToolingEnums.MachiningSide.PositiveZ,
            through: true
          }));
        final location = materia.tooling.casting.DatumFixtureLocation.onPanel(source,
          transform,
          face,
          {panel: panel, pose: pose, withdrawal: {x: 0, y: 0, z: 1}},
          []);
        check(location.unsupportedReasons.length == 0 && location.report.rank == 3,
          "Every Cartesian panel face supplies only the three real plane constraints");
        check(location.contacts.length == 3, "Clearance access hole receives no lateral locating credit");
        var placement:PanelPlacement = {panel: panel, pose: pose, withdrawal: {x: 0.0, y: 0.0, z: 1.0}};
        check(materia.tooling.casting.DatumFixtures.panelOnFace([placement], face) == placement,
          "Receiver selection follows every Cartesian mounting plane");
        check(materia.tooling.casting.DatumFixtures.panelOnFace([placement], F.compose(face, F.translation(0, 0, 1)))
          == null,
          "Parallel receiver off the mounting plane is rejected");
        rejects(() -> materia.tooling.casting.DatumFixtures.panelOnFace([placement, placement], face),
          "multiple receiver panels");
        panel = withPanel(panel, materia.tooling.ToolingEnums.ContactFace.NegativeZ);
        placement = {
          panel: panel,
          pose: F.compose(face, F.translation(-50, -50, 0)),
          withdrawal: placement.withdrawal
        };
        check(materia.tooling.casting.DatumFixtures.panelOnFace([placement], face) == placement,
          "Negative-Z wall contact selects the same exact mounting plane");
        final wallLocation = materia.tooling.casting.DatumFixtureLocation.onPanel(source, transform, face, placement,
          []);
        check(wallLocation.unsupportedReasons.length == 0 && wallLocation.report.rank == 3,
          "Wall receiver preserves three real plane constraints");
        for (contact in location.contacts) {
          final point = F.transformPoint(F.inverse(stock), contact.point.x, contact.point.y, contact.point.z);
          check(Math.abs(point.z - size.height) < 1e-7, "Contact witness lies on the actual steel mouth plane");
          check(diameter != null ? point.x * point.x + point.y * point.y <= diameter * diameter / 4 + 1e-7
            : Math.abs(point.x) <= size.width / 2 && Math.abs(point.y) <= size.depth / 2,
            "Contact witness lies on real steel, including circular mouths");
          check(point.x * point.x + point.y * point.y > (thin ? 9 : 16), "Contact witness avoids the source bore");
        }
      }
    }
  }

  static function unresolvedStockFixing():Void {
    final d = fixture();
    final baseInsert = d.input.inserts[0];
    final baseHole = baseInsert.holes[0];
    final hole = withHole(baseHole, {
      frame: F.fromRotationMatrix(0, 0, 20, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      diameter: 5,
      depth: 12,
      extent: Blind,
      thread: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      tapDrill: 5,
      threadDepth: 9,
      clearanceDiameter: 6.6,
      limits: withHoleLimits(baseHole.limits, null, {
        minEngagement: 6,
        minTipGap: 1
      })
    });
    final origin:InsertOrigin = switch baseInsert.origin {
      case Fabricated(manufacturing):
        Fabricated(withManufacturing(manufacturing, null, []));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    };
    final insert = withInsert(baseInsert, {
      body: materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(40, 30, 21)),
      holes: [hole],
      origin: origin,
      interfaces: [{
        id: "finished-top",
        geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 20)),
        route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
        allowanceMm: 1,
        finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
        permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
        positionToleranceMm: 0.01,
        datumReference: "primary",
        relationshipIds: []
      }]
    });
    final pose = F.fromRotationMatrix(0, 0, 21, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final face = F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final decision = materia.tooling.casting.InsertFixturePlanner.missingFixing(insert, pose, face, d.recipe.hardware);
    check(decision.change == null && decision.check.rule == "tooling.fixture.hole-stage.seat",
      "unknown hole timing through finishing stock needs a route, not a new source thread");
    check(materia.tooling.casting.InsertFixturePlanner.holes(insert).length == 0,
      "hypothetical route evaluation does not create a physical hole");
    TestInsertHoles.beforeCasting(insert);
    final precast = materia.tooling.casting.InsertFixturePlanner.holes(insert);
    check(precast.length == 1 && materia.tooling.casting.InsertFixturePlanner.select(precast[0],
      pose,
      face,
      d.recipe.hardware) != null,
      "declaring the source hole pre-cast clears the route blocker with its raw-stock entry");
  }

  static function sharedFixturePlate():Void {
    final baseDoc = fixture();
    final baseInsert = baseDoc.input.inserts[0];
    final baseHole = baseInsert.holes[0];
    final hole = withHole(baseHole, {
      diameter: 6.8,
      depth: 16,
      extent: Blind,
      thread: {
        designation: "M8",
        majorDiameter: 8,
        pitch: 1.25,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      tapDrill: 6.8,
      threadDepth: 12,
      clearanceDiameter: 9,
      limits: withHoleLimits(baseHole.limits, null, {
        minEngagement: 8,
        minTipGap: 1
      })
    });
    final insert = withInsert(baseInsert, {holes: [hole], pose: withFrame(baseInsert.pose, null, 80)});
    final features = [
      for (feature in baseDoc.input.features) feature.owner == "seat"
        ? withFeature(feature, null, withGeometry(feature.geometry, null, withFrame(feature.geometry.pose, null, 80)))
        : feature
    ];
    final input = withInput(baseDoc.input, null, features, [insert]);
    var d = withDoc(baseDoc, input, withSetup(baseDoc.setup, ToolingCodec.inputFingerprint(input)));
    var options:InsertPlateOptions = {
      id: "test-carrier",
      insertIds: ["seat"],
      contactZ: 0,
      edgeMargin: 50,
      locatorEndInset: 40,
      locatorSideInset: 20,
      screwStock: [{
        thread: hole.thread ?? throw Exception("Missing hole thread"),
        lengths: [25, 30, 35],
        threadedLength: 28,
        washerThickness: 1.6,
        driverDiameter: 16,
        driverToolDiameter: 6
      }]
    };
    final plan = materia.tooling.casting.InsertFixturePlanner.plate(d, options);
    check(plan.sites.length == 1 && plan.sites[0].sourceHoleId == hole.id && plan.sites[0].screwLength == 30,
      "shared plate derives fixing site and selects stock screw from source depth budget");
    check(plan.penetrations.count(pen -> pen.kind == InsertSealed && pen.sourceHoleId == hole.id
      && pen.sealingFace != null && pen.plug == null && pen.sealMaterial == d.recipe.hardware.sealMaterial) == 1,
      "shared carrier records the source-thread penetration and its insert sealing face");
    check(plan.assembly.members.length == 2
      && plan.assembly.members[1].pose.z == options.contactZ - d.recipe.panel.measuredThickness,
      "shared plate thickness and placement derive from measured stock");
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(plan.validation).ready,
      "nominal fixture geometry does not qualify seal and accuracy");
    final baseCounterbored = ToolingCodec.copy(d);
    final cbInsert = baseCounterbored.input.inserts[0];
    final cbHole = withHole(cbInsert.holes[0], {threadDepth: 14, counterbore: {diameter: 12, depth: 4}});
    final cbInput = withInput(baseCounterbored.input, null, null, [withInsert(cbInsert, {holes: [cbHole]})]);
    final counterbored = withDoc(baseCounterbored, cbInput,
      withSetup(baseCounterbored.setup, ToolingCodec.inputFingerprint(cbInput)));
    options = withPlateOptions(options, null, [withScrewStock(options.screwStock[0], [30, 32])]);
    final bored = materia.tooling.casting.InsertFixturePlanner.plate(counterbored, options);
    check(bored.sites[0].screwLength == 32 && bored.sites[0].insertion >= 12,
      "carrier screw selection reaches full engagement beyond the source counterbore");
    options = withPlateOptions(options, null, [withScrewStock(options.screwStock[0], [30], 4)]);
    rejects(() -> materia.tooling.casting.InsertFixturePlanner.plate(d, options), "No stock fixture screw satisfies");
    options = withPlateOptions(options, null, [withScrewStock(options.screwStock[0], [25, 35], 28)]);
    materia.tooling.casting.InsertFixturePlanner.validatePlate(plan);
    check(plan.options.screwStock[0].lengths.length == 3, "fixture keeps a detached copy of declared stock choices");
    final mutatedPlan = withPlatePlan(plan, [withPlateSite(plan.sites[0], 35)]);
    rejects(() -> materia.tooling.casting.InsertFixturePlanner.validatePlate(mutatedPlan),
      "Insert fixture plan differs");
    rejects(() -> materia.tooling.casting.InsertFixturePlanner.plate(d, options), "No stock fixture screw satisfies");
    options = withPlateOptions(options, ["seat", "seat"], [withScrewStock(options.screwStock[0], [30])]);
    rejects(() -> materia.tooling.casting.InsertFixturePlanner.plate(d, options), "Duplicate fixture insert");
    options = withPlateOptions(options, ["seat"]);
    final baseSide = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(CanonicalJson.toJsonValue([hole]))[0];
    final side = withHole(baseSide, {
      id: "side.service",
      frame: F.fromRotationMatrix(20, 0, 10, [0, 0, -1, 0, 1, 0, 1, 0, 0]),
      depth: 12,
      threadDepth: 10
    });
    d.input.inserts[0].holes.push(side);
    TestInsertHoles.beforeCasting(d.input.inserts[0]);
    d = withDoc(d, null, withSetup(d.setup, ToolingCodec.inputFingerprint(d.input)));
    final withMask = materia.tooling.casting.InsertFixturePlanner.plate(d, options);
    check(withMask.sites.length == 1 && withMask.masks.length == 1
      && withMask.masks[0].protection.sourceHoleId == side.id,
      "unused source hole retains protection, including a valid derived ID for a dotted hole ID");
    final emptyInsert = withInsert(d.input.inserts[0], {holes: []});
    TestInsertHoles.beforeCasting(emptyInsert);
    final emptyInput = withInput(d.input, null, null, [emptyInsert]);
    d = withDoc(d, emptyInput, withSetup(d.setup, ToolingCodec.inputFingerprint(emptyInput)));
    final absent = materia.tooling.casting.InsertFixturePlanner.plate(d, options);
    check(absent.sites.length == 0 && absent.changeRequests.length == 1
      && absent.validation.count(row -> row.rule == "tooling.fixture.source-hole.seat") == 1,
      "missing source thread blocks fixture without inventing a hole");
  }

  static function nominalProduct():Void {
    final baseDoc = fixture();
    final product:CatalogueInsert = {
      manufacturer: "fixture supplier",
      reference: "fixture-insert",
      revision: "fixture-v1",
      holePolicyId: baseDoc.input.inserts[0].holes[0].limits.policyId,
      document: "fixture-drawing",
      geometryBasis: materia.casting.InsertOrigin.InsertGeometryBasis.NominalStudy,
      geometryFingerprint: null,
      evidence: []
    };
    function docWithProduct(p:CatalogueInsert):ToolingDocument {
      final input = withInput(baseDoc.input, null, null,
        [withInsert(baseDoc.input.inserts[0], {origin: Catalogue(p)})]);
      return withDoc(baseDoc, input, withSetup(baseDoc.setup, ToolingCodec.inputFingerprint(input)));
    }
    var document = docWithProduct(product);
    final review = ToolingReview.inspect(document);
    check(review.count(row -> row.ruleId == "tooling.insert.geometry.seat" && row.status == "pending") == 1,
      "input review retains nominal product geometry as pending");
    final source = materia.tooling.casting.CastingMoldPlanner.sourceSupport(document.input);
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(source).ready,
      "exactly supported box geometry does not clear nominal product qualification");
    final fingerprint = ToolingCodec.inputFingerprint(document.input);
    document = docWithProduct(withCatalogue(product, "different-fixture-product"));
    check(ToolingCodec.inputFingerprint(document.input) != fingerprint,
      "product identity enters the source fingerprint");
    document = docWithProduct(withCatalogue(product, null, "fixture-v2"));
    check(ToolingCodec.inputFingerprint(document.input) != fingerprint,
      "catalogue revision enters the source fingerprint");
    final badPolicyInput = withInput(baseDoc.input, null, null,
      [withInsert(baseDoc.input.inserts[0], {
        origin: Catalogue(withCatalogue(product, null, null, "other-policy"))
      })]);
    final badPolicyDoc = withDoc(baseDoc, badPolicyInput, baseDoc.setup);
    rejects(() -> ToolingCodec.copy(badPolicyDoc), "Catalogue insert hole policy differs from product declaration");
    document = docWithProduct(product);
    runtime.DynamicAccess.setField(document.input.inserts[0], "origin", null);
    rejects(() -> ToolingCodec.copy(document), "Missing insert origin");
  }

  public static function fixture():ToolingDocument {
    final input:CastingToolingInput = {
      id: "sample-foundation",
      revision: 1,
      lengthUnit: ToolingLengthUnit.Millimetres,
      datumScheme: null,
      interfaces: [],
      interfaceContext: null,
      postCureInserts: [],
      liftingPoints: [],
      envelope: [{
        id: "body",
        profile: [{x: -100, y: -90}, {x: 100, y: -90}, {x: 100, y: 90}, {x: -100, y: 90}],
        height: 100,
        pose: F.identity()
      }],
      features: [
        {
          id: "pocket",
          kind: materia.casting.CastingFeature.CastingFeatureKind.Lightening,
          owner: null,
          geometry: {
            solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(100,
              80, 61)),
            pose: F.translation(0, 0, -1)
          },
          openings: [materia.casting.CastingPatterns.face("body.z-min")],
          draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
          cornerRadius: 0,
          adjustable: [CastingDimension.Width, CastingDimension.Depth, CastingDimension.Height]
        },
        {
          id: "insert-seat",
          kind: InsertRecess,
          owner: "seat",
          geometry: {
            solid: CastingFeature.CastingGeometrySolid.Insert(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(40,
              30,
              20))),
            pose: F.translation(80, 0, 90)
          },
          openings: [
            materia.casting.CastingPatterns.face("body.z-max"),
            materia.casting.CastingPatterns.face("body.x-max")
          ],
          draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
          cornerRadius: 0,
          adjustable: [CastingDimension.Width, CastingDimension.Depth, CastingDimension.Height]
        }
      ],
      inserts: [{
        id: "seat",
        body: materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(40, 30, 20)),
        anchorage: materia.casting.InsertAnchorage.Undeclared,
        origin: materia.casting.InsertOrigin.Fabricated(InsertManufacturing.InsertManufacturingCodec
          .draft(materia.casting.InsertMaterial.InsertMaterials.specification(C45Bright))),
        interfaces: [],
        holes: TestInsertHoles.through(8, 20),
        pose: F.translation(80, 0, 90),
        role: InsertRole.GuideSeat,
        label: "rail seat",
        positionTolerance: 0.01,
        material: materia.casting.InsertMaterial.InsertMaterials.specification(C45Bright),
        finish: InsertFinish.GroundAfterCasting
      }]
    };
    TestInsertHoles.beforeCasting(input.inserts[0]);
    final stock:PanelStockSpec = {
      materialSpec: "melamine-faced particleboard, study",
      nominalThickness: 18,
      measuredThickness: 17.8,
      thicknessVariation: 0.2,
      width: 2440,
      height: 1220,
      coatedFace: CoatedFace.Both,
      allowedRotations: [0, 90],
      directionConstraint: StockDirection.Free
    };
    final formerStocks = [stock];
    if (stock.measuredThickness < 25) {
      final thicker = withStock(ToolingCodec.stockSnapshot(CanonicalJson.toJsonValue(stock)), 25, 25);
      formerStocks.push(thicker);
    }
    final recipe:ToolingRecipe = {
      former: {
        pocketScrew: {diameterMm: 4, lengthMm: 30, jigAngleDegrees: 15, edgeDistanceMm: 20, maximumPitchMm: 100},
        stocks: formerStocks,
        finishingStockMm: 0.5,
        toleranceMm: 0.1,
        cutters: [
          {id: "former-straight-6", tipDiameterMm: 6, taperDegrees: 0, fluteLengthMm: 30, stickOutMm: 35},
          {id: "former-taper-3deg-6", tipDiameterMm: 6, taperDegrees: 3, fluteLengthMm: 30, stickOutMm: 35}
        ]
      },
      featureRules: materia.tooling.casting.CastingStrategies.standardRules(),
      id: "eps-panel-study",
      revision: 1,
      panel: stock,
      core: {
        materialSpec: "EPS grade unselected",
        width: 1000,
        depth: 500,
        height: 100,
        densityKgM3: null,
        compressionStrengthPa: null,
        compressionStrainFraction: null,
        maximumTemperatureC: null,
        evidence: []
      },
      jointLiningAllowance: 0.0,
      jointMachiningAllowance: 0.05,
      coreWireAxis: materia.tooling.ToolingRecipe.CoreWireAxis.Y,
      adhesiveLineThickness: 0.2,
      mixDensityKgM3: 2400,
      steelDensityKgM3: 7850,
      handlingLoadFactor: 1.5,
      hardware: {
        plugDepth: 5,
        plugMaterial: "steel",
        sealMargin: 3,
        sealMaterial: "pending compatible sealing compound",
        minimumBridgeWidth: 40,
        locatingPinDiameter: 6,
        supportScrewDiameter: 6,
        supportClearanceDiameter: 7,
        secondaryPinTravel: 2,
        padDepth: 54,
        labelOffset: 8,
        datumThickness: 8,
        datumPostWidth: 20,
        formerFlangeThickness: 12,
        formerFlangeMargin: 10,
        fixturePinDiameter: 3,
        fixturePinEmbed: 3,
        fixtureReceiver: materia.tooling.ToolingRecipe.FixtureReceiver.IndependentDatums,
        fixturePinSpacing: 8,
        fixtureSlotToolDiameter: 3
      },
      jointClearance: 0.3,
      linerThickness: 0.1,
      routerDiameter: 6,
      minimumLigament: 15,
      resinSpec: "binder unselected",
      releaseSystem: materia.tooling.ReleaseSystem.ReleaseSystems.unresolved(2,
        5,
        1,
        ReleaseSystem.EPSCoveringKind.Tape),
      adhesiveSpec: "adhesive unselected",
      processEvidence: [],
      designReview: {
        minimumCornerRadiusMm: null,
        minimumInsertCoverMm: null,
        minimumInsertEdgeMm: null,
        minimumFixingAccessMm: null,
        minimumLiftingPoints: null,
        removalClearanceMm: null
      }
    };
    return {
      input: input,
      recipe: recipe,
      setup: {
        id: "upside-down",
        revision: 1,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        fillHeightMm: 100,
        freeboardMm: 0,
        sourceToMold: F.fromRotationMatrix(0, 0, 100, [1, 0, 0, 0, -1, 0, 0, 0, -1])
      }
    };
  }

  static function withdrawalTie():Void {
    final baseDoc = fixture();
    final baseFeatures = baseDoc.input.features.filter(f -> f.kind
      == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess);
    final through = materia.casting.CastingPatterns.box("through-opening",
      ServiceOpening,
      [materia.casting.CastingPatterns.face("body.z-min"), materia.casting.CastingPatterns.face("body.z-max")],
      20,
      20,
      100);
    final badThrough = withFeature(through, null, null, withDraft(through.draft, null, {x: 1, y: 0, z: 0}));
    final badInput = withInput(baseDoc.input, null, baseFeatures.concat([badThrough]));
    var d = withDoc(baseDoc, badInput, withSetup(baseDoc.setup, ToolingCodec.inputFingerprint(badInput)));
    rejects(() -> ToolingCodec.copy(d), "Ambiguous feature withdrawal");
    final goodThrough = withFeature(through, null, null, withDraft(through.draft, null, {x: 0, y: 0, z: -1}));
    final goodInput = withInput(baseDoc.input, null, baseFeatures.concat([goodThrough]));
    d = withDoc(baseDoc, goodInput, withSetup(baseDoc.setup, ToolingCodec.inputFingerprint(goodInput)));
    final nominated = materia.tooling.casting.CastingStrategies.resolve(ToolingCodec.copy(d));
    final expected = materia.assembly.AssemblyFrames.transformVector(d.setup.sourceToMold, 0, 0, -1);
    final actual = nominated[0].withdrawal;
    check(actual != null
      && Math.abs(actual.x - expected.x) + Math.abs(actual.y - expected.y) + Math.abs(actual.z - expected.z) < 1e-8,
      "source axis chooses the intended end and follows the source-to-mold orientation without an ID-keyed override");
    check(!materia.tooling.casting.CastingStrategies.standardRules().any(rule -> rule.priority != 0),
      "generic strategy rules contain no machine-specific ownership priorities");
  }

  static function vocabularyRoundTrips():Void {
    final d = fixture();
    for (role in materia.casting.InsertSpec.InsertRoles.values()) {
      final input = withInput(d.input, null, null,
        [withInsert(d.input.inserts[0], {role: role})]);
      check(ToolingCodec.decodeInput(ToolingCodec.encodeInput(input)).inserts[0].role == role,
        "Every insert role token survives the source codec");
    }
    for (finish in materia.casting.InsertSpec.InsertFinishes.values()) {
      final input = withInput(d.input, null, null,
        [withInsert(d.input.inserts[0], {finish: finish})]);
      check(ToolingCodec.decodeInput(ToolingCodec.encodeInput(input)).inserts[0].finish == finish,
        "Every insert finish token survives the source codec");
    }
    for (grade in materia.casting.InsertMaterial.InsertMaterials.values()) {
      final material = materia.casting.InsertMaterial.InsertMaterials.specification(grade);
      check(materia.casting.InsertMaterial.InsertMaterials
        .snapshot(CastingRecordCodec.parseJsonValue(CanonicalJson.write(material)))
        .grade
        == grade,
        "Every stock token survives its codec");
    }
    for (kind in materia.casting.CastingFeature.CastingFeatureKinds.values()) {
      var feature = materia.casting.CastingPatterns.box("vocabulary",
        kind,
        [],
        10,
        10,
        10, {
          adjustable: materia.casting.CastingFeature.CastingDimensions.values()
        });
      if (kind == CastingFeatureKind.InsertRecess) {
        feature = withFeature(feature, null, withGeometry(feature.geometry,
          materia.casting.CastingFeature.CastingGeometrySolid.Insert(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(10,
          10, 10)))));
      }
      final round =
        materia.casting.CastingFeatureCodec.decode(materia.casting.CastingFeatureCodec.encode([feature]))[0];
      check(round.kind == kind
        && round.adjustable.length == materia.casting.CastingFeature.CastingDimensions.values().length,
        "Feature kinds and adjustable dimension tokens survive the source codec");
    }
    for (opening in materia.tooling
      .casting.CastingStrategies.StrategyOpenings.values()) {
      for (axis in materia.tooling.casting.CastingStrategies.WithdrawalAxes.values()) {
        for (strategy in materia.tooling.casting.CastingSetup.CoreStrategies.values()) {
          final round = materia.tooling.casting.CastingStrategies.snapshotRules(CanonicalJson.toJsonValue([{
            kind: "lightening",
            opening: (opening: String),
            strategy: (strategy: String),
            priority: 0,
            preferredAxis: (axis: String),
            useEPSAboveBoardThickness: false
          }]))[0];
          check(round.opening == opening && round.preferredAxis == axis && round.strategy == strategy,
            "Every strategy, opening and withdrawal token survives its codec");
        }
      }
    }
  }

  static function fixtureEnds():Void {
    final d = fixture();
    final baseInsert = d.input.inserts[0];
    final baseHole = baseInsert.holes[0];
    final hole = withHole(baseHole, {
      frame: F.identity(),
      diameter: 5,
      depth: 12,
      extent: Blind,
      thread: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      tapDrill: 5,
      threadDepth: 10,
      clearanceDiameter: 6.6,
      limits: withHoleLimits(baseHole.limits, "fixture-end-test", {
        minEngagement: 7.8,
        minTipGap: 1
      })
    });
    final insert = withInsert(baseInsert, {holes: [hole]});
    TestInsertHoles.beforeCasting(insert);
    final face = materia.tooling.casting.InsertFixturePlanner.mountingFace(insert, F.identity(), d.recipe.hardware);
    final normal = F.transformVector(face, 0, 0, 1);
    check(Math.abs(face.z - insert.pose.z) < 1e-8 && normal.z < -1 + 1e-8,
      "A source underside thread selects the actual negative end, without moving the steel or hole");
    check(materia.tooling.casting.InsertFixturePlanner.physicalEnd(insert, F.identity(), face),
      "The selected fixture plane is a physical source end");
    final moved = F.compose(F.translation(0, 0, 1), face);
    check(!materia.tooling.casting.InsertFixturePlanner.physicalEnd(insert, F.identity(), moved),
      "An interior plane cannot be credited as a source contact face");
    final socket = materia.casting.InsertSpec.InsertBody.CrimpedSocket(materia.casting.CastingSolid.Cylinder(8, 20),
      {length: 25, width: 11, thickness: 2.2, wave: 1.4, blend: 0.5});
    final ends = materia.casting.InsertSpec.InsertBodyCodec.planarEndFrames(socket);
    check(ends.length == 1 && ends[0].z == 45, "A crimped retention tail does not invent a planar back receiver");
  }

  static function releaseContract():Void {
    final source = fixture();
    var restored = ToolingCodec.decode(ToolingCodec.encode(source));
    check(restored.recipe.releaseSystem.sealer.coats == 2 && restored.recipe.releaseSystem.agent.coats == 5,
      "The complete source codec stores the declared release coat counts");
    check(switch restored.recipe.releaseSystem.agent.drySeconds {
      case Unresolved(reason):
        reason.contains("product timing");
      default:
        false;
    }, "Manufacturer timing remains an explicit unresolved source input after JSON roundtrip");
    final before = ToolingCodec.recipeFingerprint(source.recipe);
    restored = withDoc(restored, null, null, withRecipe(restored.recipe, {
      releaseSystem: withReleaseSystem(restored.recipe.releaseSystem,
        withReleaseAgent(restored.recipe.releaseSystem.agent, restored.recipe.releaseSystem.agent.coats + 1))
    }));
    check(ToolingCodec.recipeFingerprint(restored.recipe) != before,
      "Release process changes enter the recipe fingerprint");
    final raw = ToolingCodec.documentRecord(source);
    final badRecipe = CastingRecordCodec.withField(CastingRecordCodec.withoutField(CastingRecordCodec.field(raw,
      "recipe"), "releaseSystem"),
      "releaseSpec", "legacy placeholder");
    rejects(() -> ToolingCodec.snapshot(CastingRecordCodec.withField(raw, "recipe", badRecipe)),
      "Unknown recipe field: releaseSpec");
  }

  static function fixtureReceiverContract():Void {
    var source = fixture();
    final before = ToolingCodec.recipeFingerprint(source.recipe);
    for (choice in [
      materia.tooling.ToolingRecipe.FixtureReceiver.IndependentDatums,
      materia.tooling.ToolingRecipe.FixtureReceiver.PanelWhenCoplanar
    ]) {
      source = withDoc(source, null, null, withRecipe(source.recipe, {
        hardware: withHardware(source.recipe.hardware, choice)
      }));
      final restored = ToolingCodec.decode(ToolingCodec.encode(source));
      check(restored.recipe.hardware.fixtureReceiver == choice, "Fixture receiver choices survive the source boundary");
    }
    check(ToolingCodec.recipeFingerprint(source.recipe) != before,
      "Fixture receiver selection enters the recipe fingerprint");
    final raw = ToolingCodec.documentRecord(source);
    final recipe = CastingRecordCodec.requireObject(CastingRecordCodec.jsonField(raw,
      "recipe") ?? throw "missing recipe");
    final hardware = CastingRecordCodec.requireObject(CastingRecordCodec.jsonField(recipe, "hardware")
      ?? throw "missing hardware");
    final badHardware = CastingRecordCodec.withField(hardware, "fixtureReceiver", "unknown");
    rejects(() -> ToolingCodec.snapshot(CastingRecordCodec.withField(raw, "recipe",
      CastingRecordCodec.withField(recipe, "hardware", badHardware))), "Unknown fixture receiver");
    final noReceiverRecipe = CastingRecordCodec.withField(recipe, "hardware",
      CastingRecordCodec.withoutField(hardware, "fixtureReceiver"));
    rejects(() -> ToolingCodec.snapshot(CastingRecordCodec.withField(raw, "recipe", noReceiverRecipe)),
      "fixtureReceiver");
  }

  static function insertEnvelopeRecords():Void {
    final baseDoc = fixture();
    final source = withInsert(baseDoc.input.inserts[0], {
      body: materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Cylinder(40, 20))
    });
    final document = withDoc(baseDoc, withInput(baseDoc.input, null, null, [source]));
    final before = ToolingCodec.canonical(source);
    final region = materia.tooling.casting.MoldRegions.insert(document, source.id);
    check(materia.tooling.casting.MoldRegions.boxes(region) == null,
      "Round steel envelopes never become rectangular material");
    switch region {
      case Placed(geometry):
        check(ToolingCodec.canonical(geometry.pose) == ToolingCodec.canonical(F.compose(document.setup.sourceToMold,
          source.pose)),
          "Insert envelope placement composes the source and mold frames");
        check(ToolingCodec.canonical(geometry.solid)
          == ToolingCodec.canonical(materia.casting.CastingFeature.CastingGeometrySolid.Insert(source.body)),
          "Insert envelope retains the exact body variant");
      default:
        throw "Insert envelope needs its placed source body";
    }
    check(before == ToolingCodec.canonical(source), "Insert envelope queries do not mutate source records");
    rejects(() -> materia.tooling.casting.MoldRegions.insert(document, "absent"), "Expected one source insert");
  }

  public static function main():Void {
    fixtureReceiverContract();
    insertEnvelopeRecords();
    vocabularyRoundTrips();
    releaseContract();
    if (std.process.Environment.variable("TOOLING_ONLY") == "anchors") {
      AnchorCapacityTests.run(fixture());
      return;
    }
    if (std.process.Environment.variable("TOOLING_ONLY") == "fixture-faces") {
      fixtureFaces();
      fixturePanelFaces();
      println('FixtureFaceTests: $assertions assertions passed');
      return;
    }
    routedSocketFaces();
    boardLimitedStrategy();
    epsFillPortal();
    fixtureFaces();
    fixturePanelFaces();
    if (std.process.Environment.variable("TOOLING_ONLY") == "castability") {
      final baseDoc = fixture();
      final document = withDoc(baseDoc, null, null, withRecipe(baseDoc.recipe, {minimumLigament: 2})); // Same mold fixture as CastingMoldTests.run.
      final plan = materia.tooling.casting.CastingMoldPlanner.plan(document, CastingMoldTests.options(document));
      CastabilityTests.run(plan, SpecFixtures.process());
      return;
    }
    withdrawalTie();
    fixtureEnds();
    relievedFixing();
    sharedFixturePlate();
    unresolvedStockFixing();
    nominalProduct();
    final original = fixture();
    final encoded = ToolingCodec.encode(original);
    var decoded = ToolingCodec.decode(encoded);
    check(ToolingCodec.encode(decoded) == encoded, "canonical roundtrip");
    final detachedSource = ToolingCodec.encodeInput(original.input);
    check(ToolingCodec.encodeInput(ToolingCodec.decodeInput(detachedSource)) == detachedSource,
      "detached casting source uses the same strict input records");
    final sourceRecord = JsonEdit.set(CastingRecordCodec.parseJsonValue(detachedSource), "version",
      ToolingCodec.VERSION - 1);
    rejects(() -> ToolingCodec.decodeInput(CanonicalJson.write(sourceRecord)),
      "Unsupported tooling source format or version");
    final stored = CastingRecordCodec.parseJsonValue(encoded);
    final storedInsert = JsonEdit.at(stored, "document.input.inserts.0");
    check(JsonEdit.at(storedInsert, "body.kind").asText() == "primitive"
      && JsonEdit.at(storedInsert, "body.solid.kind").asText() == "box"
      && JsonEdit.at(storedInsert, "body.solid.width").asNumber() == 40
      && !CastingRecordCodec.has(storedInsert, "width")
      && !CastingRecordCodec.has(storedInsert, "depth")
      && !CastingRecordCodec.has(storedInsert, "height"),
      "one neutral body encoding without duplicate insert dimensions");
    final widened = JsonEdit.set(stored, "document.input.inserts.0.width", 40);
    rejects(() -> ToolingCodec.decode(CanonicalJson.write(widened)), "Unknown insert field: width");
    final baseStock = fixture();
    final groundMat = materia.casting.InsertMaterial.InsertMaterials.specification(C45Ground);
    var stock = withDoc(baseStock, withInput(baseStock.input, null, null,
      [withInsert(baseStock.input.inserts[0], {material: groundMat})]));
    rejects(() -> ToolingCodec.copyInput(stock.input), "Insert manufacturing grade differs from source stock");
    final stockOrigin:InsertOrigin = switch stock.input.inserts[0].origin {
      case Fabricated(manufacturing):
        Fabricated(withManufacturing(manufacturing, stock.input.inserts[0].material));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    };
    stock = withDoc(stock, withInput(stock.input, null, null,
      [withInsert(stock.input.inserts[0], {origin: stockOrigin})]));
    check(ToolingCodec.inputFingerprint(stock.input) != ToolingCodec.inputFingerprint(original.input),
      "insert stock condition enters the source fingerprint");
    final boreRules = decoded.input.inserts[0].holes[0].limits;
    check(boreRules.threaded == null && !CastingRecordCodec.has(boreRules, "minEngagement"),
      "plain bores carry no placeholder engagement or tip-gap rules");
    check(decoded.input.features[0].id == "insert-seat", "features canonicalized by ID");
    check(original.input.features[0].id == "pocket", "canonicalization does not reorder caller arrays");
    check(decoded.input.inserts[0].holes[0].diameter == 8 && decoded.input.inserts[0].positionTolerance == 0.01,
      "insert manufacturing interfaces survive roundtrip");
    final top = F.transformPoint(decoded.setup.sourceToMold, 0, 0, 100);
    check(Math.abs(top.z) < 1e-9, "setup maps rail-side source top to bed");
    check(decoded.input.features[1].geometry.pose.z == -1
      && materia.casting.CastingFeature.CastingGeometrySolids.height(decoded.input.features[1].geometry.solid) == 61,
      "design-cut extensions preserved, not misrepresented as clipped cavity sizes");
    final decodedEnvelope0 = decoded.input.envelope[0];
    final decodedProfile = decodedEnvelope0.profile.copy();
    decodedProfile[0] = {x: -999, y: decodedProfile[0].y};
    decoded = withDoc(decoded, withInput(decoded.input,
      [withPrism(decodedEnvelope0, decodedProfile)],
      null,
      [withInsert(decoded.input.inserts[0], {pose: withFrame(decoded.input.inserts[0].pose, -999)})]));
    decoded.recipe.core.evidence.push("changed");
    check(original.input.envelope[0].profile[0].x == -100
      && original.input.inserts[0].pose.x == 80 && original.recipe.core.evidence.length == 0,
      "nested snapshots are detached");
    var ordered = fixture();
    final fingerprint = ToolingCodec.documentFingerprint(ordered);
    ordered.input.features.reverse();
    check(ToolingCodec.documentFingerprint(ordered) == fingerprint,
      "named collection order does not change fingerprint");
    final before = ToolingCodec.recipeFingerprint(ordered.recipe);
    var defaults = fixture();

    var rules = materia.tooling.casting.CastingStrategies.resolve(ToolingCodec.copy(defaults));
    check(rules.length == 1 && rules[0].strategy == SacrificialEPS,
      "recipe rules select lightening cores without feature-ID tables");
    final defaultFeatures = [
      for (feature in defaults.input.features) feature.id == "pocket"
        ? withFeature(feature, ServiceOpening) : feature
    ];
    final defaultInput = withInput(defaults.input, null, defaultFeatures);
    defaults = withDoc(defaults, defaultInput, withSetup(defaults.setup, ToolingCodec.inputFingerprint(defaultInput)));
    rules = materia.tooling.casting.CastingStrategies.resolve(ToolingCodec.copy(defaults));
    check(rules[0].strategy == ReusableFormer && rules[0].withdrawal != null && rules[0].withdrawal.z == 1,
      "body opening and mold orientation derive a default former withdrawal");
    ordered = withDoc(ordered, null, null,
      withRecipe(ordered.recipe, {panel: withStock(ordered.recipe.panel, null, 17.6)}));
    check(ToolingCodec.recipeFingerprint(ordered.recipe) != before, "measured stock changes recipe fingerprint");
    final size = materia.casting.CastingFeature.CastingGeometrySolids.box(ordered.input.features[1].geometry.solid,
      "pocket");
    final resizedFeature = withFeature(ordered.input.features[1], null, withGeometry(ordered.input.features[1].geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(size.width,
      size.depth, size.height + 1))));
    ordered = withDoc(ordered, withInput(ordered.input, null, [ordered.input.features[0], resizedFeature]));
    rejects(() -> ToolingCodec.encode(ordered), "Stale tooling setup");
    ordered = withDoc(ordered, null, withSetup(ordered.setup, ToolingCodec.inputFingerprint(ordered.input)));
    check(ToolingCodec.encode(ordered) != "", "explicitly rebind setup to updated source");
    final baseAntipodal = fixture();
    final antipodalFeature = withFeature(baseAntipodal.input.features[1], null,
      withGeometry(baseAntipodal.input.features[1].geometry, null,
      withFrame(baseAntipodal.input.features[1].geometry.pose, null, null, -1)));
    final antipodalInput = withInput(baseAntipodal.input, null, [baseAntipodal.input.features[0], antipodalFeature]);
    final antipodal = withDoc(baseAntipodal, antipodalInput,
      withSetup(baseAntipodal.setup, ToolingCodec.inputFingerprint(antipodalInput)));
    check(ToolingCodec.encode(antipodal) != "", "antipodal quaternions describe the same insert pose");

    function corrupt(edit:(std.json.JsonValue) -> std.json.JsonValue, expected:String):Void {
      final raw = edit(stored);
      rejects(() -> ToolingCodec.decode(CanonicalJson.write(raw)), expected);
    }
    corrupt(r -> JsonEdit.set(r, "version", 7), "Unsupported tooling format");
    corrupt(r -> JsonEdit.set(r, "version", 1.5), "Expected tooling integer");
    corrupt(r -> JsonEdit.set(r, "document.input.lengthUnit", "inch"), "explicit mm");
    corrupt(r -> JsonEdit.set(r, "document.input.revision", 0), "revision must be positive");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope.0.height", "100"), "finite tooling number");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope.0.height", true), "finite tooling number");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope.0.height", 0), "positive tooling dimension");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope.0.pose.qw", 2), "frame");
    corrupt(r -> JsonEdit.editList(r, "document.input.envelope.0.profile", profile -> profile.reverse()),
      "convex and CCW");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope.0.profile.1", {x: 0, y: 0}), "convex and CCW");
    corrupt(r -> JsonEdit.editList(r, "document.input.envelope.0.profile", profile -> profile[1] = profile[0]),
      "convex and CCW");
    corrupt(r -> JsonEdit.editList(r, "document.input.features", features -> features.push(features[0])),
      "Duplicate casting feature");
    corrupt(r -> JsonEdit.set(r, "document.input.features.0.owner", "missing"), "Invalid insert reference");
    corrupt(r -> {
      final x = JsonEdit.at(r, "document.input.features.0.geometry.pose.x").asNumber()
        ?? throw Exception("Missing feature position");
      return JsonEdit.set(r, "document.input.features.0.geometry.pose.x", x + 1);
    }, "does not match insert");
    corrupt(r -> {
      final moved = JsonEdit.set(r, "document.input.features.0.geometry.pose.qx", Math.sin(0.00005));
      return JsonEdit.set(moved, "document.input.features.0.geometry.pose.qw", Math.cos(0.00005));
    }, "does not match insert");
    corrupt(r -> JsonEdit.set(r, "document.input.features.1.kind", "hole"), "Unknown casting feature kind");
    corrupt(r -> JsonEdit.set(r, "document.input.features.1.owner", 17), "Invalid casting text");
    corrupt(r -> JsonEdit.editList(r, "document.input.features", features -> features.splice(0, 1)), "Missing recess");
    corrupt(r -> {
      final moved = JsonEdit.set(r, "document.input.inserts.0.holes.0.diameter", 40);
      return JsonEdit.set(moved, "document.input.inserts.0.holes.0.clearanceDiameter", 40);
    }, "bore consumes");
    corrupt(r -> JsonEdit.set(r, "document.input.inserts.0.role", "unrecognized"), "Invalid insert role");
    corrupt(r -> JsonEdit.set(r, "document.input.inserts.0.finish", "ground after casting"), "Invalid insert finish");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope", Array<Any>()), "needs an envelope");
    corrupt(r -> JsonEdit.set(r, "document.input.envelope",
      [for (_ in 0...513) JsonEdit.at(r, "document.input.envelope.0")]), "Too many tooling records");
    corrupt(r -> JsonEdit.set(r, "document.recipe.featureRules", Array<Any>()),
      "Missing or duplicate recipe strategy rule");
    corrupt(r -> JsonEdit.set(r, "document.setup.features", Array<Any>()), "Unknown setup field: features");
    corrupt(r -> JsonEdit.set(r, "document.recipe.featureRules.0.strategy", "guess"), "Invalid casting rule strategy");
    corrupt(r -> JsonEdit.set(r, "document.recipe.panel.thicknessVariation", 18), "variation consumes");
    corrupt(r -> JsonEdit.set(r, "document.recipe.panel.coatedFace", "up"), "Invalid coated face");
    corrupt(r -> JsonEdit.set(r, "document.recipe.panel.allowedRotations", [0, 180]),
      "Invalid or duplicate panel stock rotation");
    corrupt(r -> JsonEdit.set(r, "document.recipe.panel.allowedRotations", [0, 0]),
      "Invalid or duplicate panel stock rotation");
    corrupt(r -> JsonEdit.set(r, "document.recipe.panel.directionConstraint", "width-aligned"),
      "Invalid panel direction constraint");
    corrupt(r -> JsonEdit.set(r, "document.recipe.core.compressionStrengthPa", 100000), "requires a strain fraction");
    corrupt(r -> JsonEdit.set(r, "document.recipe.core.densityKgM3", -1), "positive tooling dimension");
    corrupt(r -> JsonEdit.set(r, "document.recipe.routerDiameter", 0), "positive tooling dimension");
    corrupt(r -> JsonEdit.set(r, "document.recipe.processEvidence", ["trial", "trial"]), "Duplicate evidence");
    corrupt(r -> JsonEdit.set(r, "document.recipe",
      CastingRecordCodec.withoutField(JsonEdit.at(r, "document.recipe"), "linerThickness")), "Missing recipe field");
    corrupt(r -> JsonEdit.set(r, "document.recipe.linerThicknes", 1), "Unknown recipe field");
    rejects(() -> ToolingCodec.decode("[]"), "Expected tooling object");
    rejects(() -> ToolingCodec.decode("{"), "");
    rejects(() -> ToolingCodec.decode("".padStart(ToolingCodec.MAX_TEXT_BYTES + 1, "x")), "exceeds size limit");
    rejects(() -> ToolingCodec.decode("".padStart((ToolingCodec.MAX_TEXT_BYTES / 2).toInt() + 1, "é")),
      "exceeds size limit");
    final baseInvalid = fixture();
    var invalid = withDoc(baseInvalid,
      withInput(baseInvalid.input, [withPrism(baseInvalid.input.envelope[0], null, Math.NaN)]));
    rejects(() -> ToolingCodec.encode(invalid), "finite tooling number");
    invalid = withDoc(invalid,
      withInput(invalid.input, [withPrism(invalid.input.envelope[0], null, Math.POSITIVE_INFINITY)]));
    rejects(() -> ToolingCodec.inputFingerprint(invalid.input), "finite tooling number");

    final review = ToolingReview.inspect(fixture());
    final pendingRules = [for (diagnostic in review) if (diagnostic.status == "pending") diagnostic.ruleId];
    for (rule in ["tooling.geometry", "tooling.process", "tooling.loads", "tooling.core-stock"]) {
      check(pendingRules.contains(rule),
        "unknown qualification remains pending: " + rule);
    }
    for (insert in fixture().input.inserts) {
      check(pendingRules.contains("tooling.insert.anchorage." + insert.id + ".source"),
        "undeclared source anchorage remains pending: " + insert.id);
    }
    final unsupported = ToolingTestRules.first(fixture(), Unsupported, null);
    check(ToolingReview.inspect(unsupported).count(d -> d.status == "unsupported") == 1,
      "explicit unsupported strategy survives serialization and review");
    var reusable = ToolingTestRules.first(fixture(), ReusableFormer, {x: 0, y: 0, z: 1});
    final restoredDirection = materia.tooling.casting.CastingStrategies
      .resolve(ToolingCodec.decode(ToolingCodec.encode(reusable)))[0].withdrawal;
    check(restoredDirection != null && restoredDirection.z == 1, "explicit reusable former direction");
    reusable = withDoc(reusable, null, null, withRecipe(reusable.recipe, {
      core: withCore(reusable.recipe.core, 25, 100000, 0.1, 60, ["test-only supplier reference"]),
      processEvidence: ["test-only trial reference"]
    }));
    check(ToolingReview.inspect(reusable).count(d -> d.ruleId == "tooling.process" && d.status == "pending")
      == 1,
      "evidence references alone never qualify process");
    println('ToolingTests: $assertions assertions passed');
    ReleaseSystemTests.run();
    ReleasePlanTests.run();
    PanelTests.run();
    BoxPlannerTests.run(fixture());
    CastingMoldTests.run(fixture());
    MoldRegionMathTests.run();
    AnchorCapacityTests.run(fixture());
    FormerConstructionTests.run(fixture().recipe);
  }
}
