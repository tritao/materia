import manufacturingkit.testing.TestInsertHoles;
import manufacturingkit.testing.ToolingTestRules;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature.CastingDimension;
import materia.casting.CastingFeature.CastingDraft;
import materia.casting.CastingFeature.CastingFeature;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.CastingFeature.CastingGeometry;
import materia.casting.CastingFeature.CastingOpening;
import materia.casting.CastingInput;
import materia.casting.CastingLiftingPoint;
import materia.casting.CastingRegion;
import materia.casting.HoleClearanceBudget;
import materia.casting.InsertHole;
import materia.casting.InsertHole.HoleExtent;
import materia.casting.InsertHole.InsertCounterbore;
import materia.casting.InsertHole.InsertHoleLimits;
import materia.casting.InsertHole.InsertThread;
import materia.casting.InsertManufacturing;
import materia.casting.InsertManufacturing.InsertHoleRoute;
import materia.casting.InsertMountHoleRequirement;
import materia.casting.InsertOrigin;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.casting.InsertSpec.InsertFinish;
import materia.casting.InsertSpec.InsertRole;
import materia.casting.InterfaceRequirement;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingRecipe;
import materia.tooling.ToolingRecipe.CastingReviewLimits;
import materia.tooling.ToolingRecipe.ToolingHardware;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingValidation.FabricationReadiness;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.DesignChangeRequest;
import materia.tooling.casting.CastingMoldPlan.FoundationJointProcess;
import materia.tooling.casting.CastingMoldPlan.LiftingQualification;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldInsertFixture;
import materia.tooling.casting.CastingMoldPlan.MoldOpening;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.CastingMoldPlan.MoldOptions;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CastingSetup;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.tooling.casting.CoreSupport.SupportHardware;
import materia.tooling.casting.MoldCores;
import materia.tooling.casting.MoldRegions.MoldVolumeRecords;
import materia.tooling.casting.ReplicationJig;

class CastingMoldTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function rejects(fn:Void->Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }

  static function withFrame(f:AssemblyFrame, ?x:Float, ?y:Float, ?z:Float):AssemblyFrame return new AssemblyFrame(x
    == null ? f.x : x, y == null ? f.y : y, z == null ? f.z : z, f.qx, f.qy, f.qz, f.qw);

  static function withDocument(d:ToolingDocument,
      ?input:CastingToolingInput,
      ?setup:CastingSetup,
      ?recipe:ToolingRecipe):ToolingDocument return {
        input: input == null ? d.input : input,
        setup: setup == null ? d.setup : setup,
        recipe: recipe == null ? d.recipe : recipe
      };

  static function withInput(d:ToolingDocument,
      ?features:Array<CastingFeature>,
      ?inserts:Array<CastingToolingInsert>,
      ?liftingPoints:Array<CastingLiftingPoint>):ToolingDocument {
    var input = d.input;
    return withDocument(d, {
      id: input.id,
      revision: input.revision,
      lengthUnit: input.lengthUnit,
      datumScheme: input.datumScheme,
      interfaceContext: input.interfaceContext,
      interfaces: input.interfaces,
      envelope: input.envelope,
      features: features == null ? input.features : features,
      postCureInserts: input.postCureInserts,
      inserts: inserts == null ? input.inserts : inserts,
      liftingPoints: liftingPoints == null ? input.liftingPoints : liftingPoints
    });
  }

  static function withSetup(d:ToolingDocument,
      ?sourceFingerprint:String,
      ?sourceToMold:AssemblyFrame):ToolingDocument {
    var setup = d.setup;
    return withDocument(d, null, {
      id: setup.id,
      revision: setup.revision,
      sourceFingerprint: sourceFingerprint == null ? setup.sourceFingerprint : sourceFingerprint,
      sourceToMold: sourceToMold == null ? setup.sourceToMold : sourceToMold,
      fillHeightMm: setup.fillHeightMm,
      freeboardMm: setup.freeboardMm
    });
  }

  static function withRefreshedFingerprint(d:ToolingDocument):ToolingDocument
    return withSetup(d, ToolingCodec.inputFingerprint(d.input));

  static function withRecipe(d:ToolingDocument,
      ?minimumLigament:Float,
      ?hardware:ToolingHardware,
      ?designReview:CastingReviewLimits):ToolingDocument {
    var r = d.recipe;
    return withDocument(d, null, null, {
      former: r.former,
      featureRules: r.featureRules,
      designReview: designReview == null ? r.designReview : designReview,
      id: r.id,
      revision: r.revision,
      panel: r.panel,
      core: r.core,
      jointClearance: r.jointClearance,
      jointLiningAllowance: r.jointLiningAllowance,
      jointMachiningAllowance: r.jointMachiningAllowance,
      hardware: hardware == null ? r.hardware : hardware,
      coreWireAxis: r.coreWireAxis,
      adhesiveLineThickness: r.adhesiveLineThickness,
      mixDensityKgM3: r.mixDensityKgM3,
      steelDensityKgM3: r.steelDensityKgM3,
      handlingLoadFactor: r.handlingLoadFactor,
      linerThickness: r.linerThickness,
      routerDiameter: r.routerDiameter,
      minimumLigament: minimumLigament == null ? r.minimumLigament : minimumLigament,
      resinSpec: r.resinSpec,
      releaseSystem: r.releaseSystem,
      adhesiveSpec: r.adhesiveSpec,
      processEvidence: r.processEvidence
    });
  }

  static function withHardware(h:ToolingHardware,
      ?fixturePinSpacing:Float,
      ?minimumBridgeWidth:Float):ToolingHardware return {
        fixtureReceiver: h.fixtureReceiver,
        plugDepth: h.plugDepth,
        plugMaterial: h.plugMaterial,
        sealMargin: h.sealMargin,
        sealMaterial: h.sealMaterial,
        minimumBridgeWidth: minimumBridgeWidth == null ? h.minimumBridgeWidth : minimumBridgeWidth,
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
        fixturePinSpacing: fixturePinSpacing == null ? h.fixturePinSpacing : fixturePinSpacing,
        fixtureSlotToolDiameter: h.fixtureSlotToolDiameter
      };

  static function withLimits(l:CastingReviewLimits, minimumLiftingPoints:Null<Int>):CastingReviewLimits return {
    minimumCornerRadiusMm: l.minimumCornerRadiusMm,
    minimumInsertCoverMm: l.minimumInsertCoverMm,
    minimumInsertEdgeMm: l.minimumInsertEdgeMm,
    minimumFixingAccessMm: l.minimumFixingAccessMm,
    minimumLiftingPoints: minimumLiftingPoints,
    removalClearanceMm: l.removalClearanceMm
  };

  static function withFeature(f:CastingFeature,
      ?id:String,
      ?kind:CastingFeatureKind,
      ?geometry:CastingGeometry,
      ?openings:Array<CastingOpening>,
      ?draft:CastingDraft,
      ?cornerRadius:Float):CastingFeature return {
        id: id == null ? f.id : id,
        kind: kind == null ? f.kind : kind,
        geometry: geometry == null ? f.geometry : geometry,
        openings: openings == null ? f.openings : openings,
        draft: draft == null ? f.draft : draft,
        cornerRadius: cornerRadius == null ? f.cornerRadius : cornerRadius,
        owner: f.owner,
        adjustable: f.adjustable
      };

  static function withInsert(ins:CastingToolingInsert,
      ?id:String,
      ?body:InsertBody,
      ?holes:Array<InsertHole>,
      ?origin:InsertOrigin,
      ?interfaces:Array<InterfaceRequirement>,
      ?pose:AssemblyFrame,
      ?role:InsertRole,
      ?finish:InsertFinish):CastingToolingInsert return {
        id: id == null ? ins.id : id,
        body: body == null ? ins.body : body,
        holes: holes == null ? ins.holes : holes,
        origin: origin == null ? ins.origin : origin,
        anchorage: ins.anchorage,
        interfaces: interfaces == null ? ins.interfaces : interfaces,
        material: ins.material,
        pose: pose == null ? ins.pose : pose,
        role: role == null ? ins.role : role,
        label: ins.label,
        positionTolerance: ins.positionTolerance,
        finish: finish == null ? ins.finish : finish
      };

  static function withHoleLimits(l:InsertHoleLimits,
      threaded:Null<{minEngagement:Float, minTipGap:Float}>):InsertHoleLimits return {
        policyId: l.policyId,
        threaded: threaded,
        minBack: l.minBack,
        minWall: l.minWall,
        minClearance: l.minClearance,
        overrides: l.overrides
      };

  static function withHole(h:InsertHole,
      ?id:String,
      ?frame:AssemblyFrame,
      ?diameter:Float,
      ?depth:Float,
      ?extent:HoleExtent,
      ?thread:Null<InsertThread>,
      ?tapDrill:Null<Float>,
      ?threadDepth:Null<Float>,
      ?clearanceDiameter:Float,
      ?counterbore:Null<InsertCounterbore>,
      ?limits:InsertHoleLimits):InsertHole return {
        id: id == null ? h.id : id,
        frame: frame == null ? h.frame : frame,
        diameter: diameter == null ? h.diameter : diameter,
        depth: depth == null ? h.depth : depth,
        extent: extent == null ? h.extent : extent,
        thread: thread == null ? h.thread : thread,
        tapDrill: tapDrill == null ? h.tapDrill : tapDrill,
        threadDepth: threadDepth == null ? h.threadDepth : threadDepth,
        clearanceDiameter: clearanceDiameter == null ? h.clearanceDiameter : clearanceDiameter,
        counterbore: counterbore == null ? h.counterbore : counterbore,
        relief: h.relief,
        limits: limits == null ? h.limits : limits
      };

  static function withManufacturing(m:InsertManufacturing,
      ?holeRoutes:Array<{holeId:String, route:InsertHoleRoute}>,
      ?mountingRequirements:Array<InsertMountHoleRequirement>):InsertManufacturing return {
        material: m.material,
        blank: m.blank,
        holeRoutes: holeRoutes == null ? m.holeRoutes : holeRoutes,
        mountingRequirements: mountingRequirements == null ? m.mountingRequirements : mountingRequirements,
        inspections: m.inspections,
        processReference: m.processReference
      };

  static function withMountRequirement(r:InsertMountHoleRequirement,
      ?permittedRoutes:Array<InsertHoleRoute>,
      ?budget:HoleClearanceBudget):InsertMountHoleRequirement return {
        holeId: r.holeId,
        componentPath: r.componentPath,
        componentFingerprint: r.componentFingerprint,
        connectorId: r.connectorId,
        connectorFrame: r.connectorFrame,
        clearanceReference: r.clearanceReference,
        permittedRoutes: permittedRoutes == null ? r.permittedRoutes : permittedRoutes,
        budget: budget == null ? r.budget : budget
      };

  static function withBudget(b:HoleClearanceBudget, machiningErrorMm:CastingInput):HoleClearanceBudget return {
    boltDiameterMm: b.boltDiameterMm,
    clearanceDiameterMm: b.clearanceDiameterMm,
    distanceFromDatumMm: b.distanceFromDatumMm,
    placementOffsetMm: b.placementOffsetMm,
    placementAngleRad: b.placementAngleRad,
    assemblyAdjustmentMm: b.assemblyAdjustmentMm,
    cureBowMm: b.cureBowMm,
    machiningErrorMm: machiningErrorMm,
    pitchAccumulationMm: b.pitchAccumulationMm,
    requiredMarginMm: b.requiredMarginMm
  };

  static function withInterfaceAllowance(r:InterfaceRequirement, allowanceMm:Float):InterfaceRequirement return {
    id: r.id,
    geometry: r.geometry,
    route: r.route,
    allowanceMm: allowanceMm,
    finishingProcessErrorMm: r.finishingProcessErrorMm,
    permittedFinishes: r.permittedFinishes,
    positionToleranceMm: r.positionToleranceMm,
    datumReference: r.datumReference,
    relationshipIds: r.relationshipIds
  };

  static function withOptions(o:CastingMoldOptions,
      ?foundationJointProcesses:Array<FoundationJointProcess>,
      ?replicationJigs:Array<ReplicationJig>,
      ?serviceOrientation:AssemblyFrame,
      ?liftingEvidence:Array<LiftingQualification>):CastingMoldOptions return {
        foundationJointProcesses: foundationJointProcesses == null
          ? o.foundationJointProcesses : foundationJointProcesses,
        replicationJigs: replicationJigs == null ? o.replicationJigs : replicationJigs,
        precision: o.precision,
        compaction: o.compaction,
        serviceOrientation: serviceOrientation == null ? o.serviceOrientation : serviceOrientation,
        overlapRule: o.overlapRule,
        liftingEvidence: liftingEvidence == null ? o.liftingEvidence : liftingEvidence
      };

  static function withLiftingCapacity(q:LiftingQualification, capacityKg:Float):LiftingQualification return {
    method: q.method,
    equipmentReference: q.equipmentReference,
    capacityKg: capacityKg,
    verifiedMassKg: q.verifiedMassKg,
    centerOfMass: q.centerOfMass,
    positionToleranceMm: q.positionToleranceMm,
    attachmentIds: q.attachmentIds,
    verificationReference: q.verificationReference
  };

  static function withPlan(p:CastingMoldPlan,
      ?hardware:Array<SupportHardware>,
      ?validation:Array<ToolingValidation>,
      ?fabrication:FabricationReadiness):CastingMoldPlan return {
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
        hardware: hardware == null ? p.hardware : hardware,
        changeRequests: p.changeRequests,
        validation: validation == null ? p.validation : validation,
        fabrication: fabrication == null ? p.fabrication : fabrication
      };

  static function withVolume(v:MoldVolume,
      ?pieces:Array<MoldBox>,
      ?regions:Array<CastingRegion>):MoldVolume return {
        id: v.id,
        material: v.material,
        pieces: pieces == null ? v.pieces : pieces,
        regions: regions == null ? v.regions : regions,
        profiles: v.profiles,
        cuts: v.cuts
      };

  static function withFixtureLocationRank(fixture:MoldInsertFixture, rank:Int):MoldInsertFixture {
    var loc = fixture.location;
    var rep = loc.report;
    return {
      insertId: fixture.insertId,
      location: {
        contacts: loc.contacts,
        origin: loc.origin,
        referenceLengthMm: loc.referenceLengthMm,
        report: {
          rank: rank,
          freeMotions: rep.freeMotions,
          redundantLocations: rep.redundantLocations,
          preloadIds: rep.preloadIds
        },
        unsupportedReasons: loc.unsupportedReasons
      },
      support: fixture.support,
      mountingFace: fixture.mountingFace,
      attachmentEvidence: fixture.attachmentEvidence,
      fixings: fixture.fixings,
      boreMasks: fixture.boreMasks,
      assemblyClearance: fixture.assemblyClearance
    };
  }

  static function withFixtureDatumPieces(fixture:MoldInsertFixture, pieces:Array<MoldBox>):MoldInsertFixture {
    var support = switch fixture.support {
      case OnDatum(volume, withdrawal, lateralLocation):
        OnDatum(withVolume(volume, pieces), withdrawal, lateralLocation);
      case OnPanel(_):
        throw "Panel fixture has no separate datum volume: " + fixture.insertId;
    };
    return {
      insertId: fixture.insertId,
      location: fixture.location,
      support: support,
      mountingFace: fixture.mountingFace,
      attachmentEvidence: fixture.attachmentEvidence,
      fixings: fixture.fixings,
      boreMasks: fixture.boreMasks,
      assemblyClearance: fixture.assemblyClearance
    };
  }

  static function withOpeningPlug(o:MoldOpening,
      plug:Null<{diameter:Float, length:Float, materialSpec:String}>):MoldOpening {
    var prot = o.protection;
    if (prot == null) throw "Expected protected opening: " + o.operationId;
    return {
      panelId: o.panelId,
      operationId: o.operationId,
      kind: o.kind,
      sealingIds: o.sealingIds,
      sealSpec: o.sealSpec,
      protection: {
        kind: prot.kind,
        insertId: prot.insertId,
        sourceHoleId: prot.sourceHoleId,
        coreId: prot.coreId,
        sealMargin: prot.sealMargin,
        sealingFace: prot.sealingFace,
        plug: plug
      }
    };
  }

  static function withSupportHardwareLength(h:SupportHardware, length:Float):SupportHardware return {
    attachmentIds: h.attachmentIds,
    id: h.id,
    kind: h.kind,
    pose: h.pose,
    diameter: h.diameter,
    length: length
  };

  static function withBox(b:MoldBox, y:Float, depth:Float):MoldBox return {
    x: b.x,
    y: y,
    z: b.z,
    width: b.width,
    depth: depth,
    height: b.height
  };

  static function withChangeBlockingChecks(c:DesignChangeRequest,
      blockingChecks:Array<String>):DesignChangeRequest return {
        id: c.id,
        kind: c.kind,
        sourceIds: c.sourceIds,
        reason: c.reason,
        blockingChecks: blockingChecks
      };

  public static function options(d:ToolingDocument):CastingMoldOptions return {
    replicationJigs: [],
    foundationJointProcesses: [],
    precision: [for (i in d.input.inserts) {
      insertId: i.id, jigReference: null,
      masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null, evidence: []
    }],
    compaction: {
      method: Undeclared,
      bedInterfaceReference: null,
      frequencyHz: null,
      amplitudeMm: null,
      durationSeconds: null,
      evidence: []
    },
    serviceOrientation: materia.assembly.AssemblyFrames.identity(),
    overlapRule: ReservedThenPriority,
    liftingEvidence: []
  };

  static function unrealizedGeometry():Void {
    for (draft in [true, false]) {
      var d = ToolingTests.fixture();
      var featureIndex = -1;
      for (i in 0...d.input.features.length) if (d.input.features[i].kind
        != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) {
        featureIndex = i;
        break;
      }
      var feature = d.input.features[featureIndex];
      d.input.features[featureIndex] = draft
        ? withFeature(feature, null, null, null, null, {degrees: 3, axis: feature.draft.axis})
        : withFeature(feature, null, null, null, null, null, 4);
      d = withRefreshedFingerprint(d);
      var encoded = ToolingCodec.encode(d);
      check(ToolingCodec.encode(ToolingCodec.decode(encoded)) == encoded,
        "non-box intent survives its strict source codec");
      var assessment = CastingMoldPlanner.assess(d, options(d));
      check(assessment.plan == null && !assessment.fabrication.ready && assessment.changeRequests.length == 1,
        "draft/radius capability gap produces an explicit unrealized assessment and source request");
      check(assessment.changeRequests[0].sourceIds.indexOf(feature.id) >= 0
        && assessment.validation.filter(v -> v.status
        == "unsupported" && v.affectedIds.indexOf(feature.id) >= 0).length == 1,
        "unrealized request and Unsupported name the actual source feature");
      var levelOne = materia.tooling.process.CastabilityAnalysis.sourceReview(d);
      check(levelOne.validation.filter(v -> v.status == "unsupported"
        && v.affectedIds.indexOf(feature.id) >= 0).length == 1,
        "plan-free castability accepts the intent and reports its geometry capability gap");
    }

  }

  static function mountingRouteRequest():Void {
    var d = withRecipe(ToolingTests.fixture(), 2), insert = d.input.inserts[0], hole = insert.holes[0];
    hole = withHole(hole,
      null,
      null,
      8.5,
      null,
      null,
      {
        designation: "M10",
        majorDiameter: 10,
        pitch: 1.5,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      8.5,
      hole.depth,
      11,
      null,
      withHoleLimits(hole.limits, {minEngagement: 13, minTipGap: 1.5}));
    insert.holes[0] = hole;
    var manufacturing = switch insert.origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Fabricated fixture required";
    };
    manufacturing = withManufacturing(manufacturing, [], [{
      holeId: hole.id,
      componentPath: "rail",
      connectorId: "mount1",
      componentFingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("test rail")).toHex(),
      connectorFrame: F.alongY(0, 0, 20, 0, 0, 1),
      clearanceReference: materia.casting.CastingInput.CastingTextInput.Known("test clearance reference"),
      permittedRoutes: [],
      budget: {
        boltDiameterMm: 10,
        clearanceDiameterMm: Known(11),
        distanceFromDatumMm: 0,
        placementOffsetMm: Known(0),
        placementAngleRad: Known(0),
        assemblyAdjustmentMm: Known(0),
        cureBowMm: Known(0),
        machiningErrorMm: Known(0.01),
        pitchAccumulationMm: Known(0),
        requiredMarginMm: Known(0.01)
      }
    }]);
    insert = withInsert(insert, null, null, null, Fabricated(manufacturing));
    d.input.inserts[0] = insert;
    d = withRefreshedFingerprint(d);
    var p = CastingMoldPlanner.plan(d, options(d));
    var rule = materia.tooling.casting.InsertManufacturingPlan.mountingRule(insert.id, hole.id);
    check(p.changeRequests.filter(request -> request.kind == DesignChangeKind.MountingHoleRoute
      && request.sourceIds.indexOf(insert.id) >= 0 && request.blockingChecks.indexOf(rule) >= 0).length == 1,
      "forbidden mounting routes produce a source request referencing the real failed manufacturing rule");
    manufacturing.mountingRequirements[0] = withMountRequirement(manufacturing.mountingRequirements[0],
      [InsertHoleRoute.TransferAfterCasting]);
    manufacturing = withManufacturing(manufacturing, [{
      holeId: hole.id,
      route: InsertHoleRoute.TransferAfterCasting
    }]);
    insert = withInsert(insert, null, null, null, Fabricated(manufacturing));
    d.input.inserts[0] = insert;
    d = withRefreshedFingerprint(d);
    var resolved = CastingMoldPlanner.plan(d, options(d));
    check(resolved.changeRequests.filter(request -> request.kind == DesignChangeKind.MountingHoleRoute).length == 0,
      "source permission and closed transfer budget clear the mounting-route request on replan");
    hole = withHole(hole, null, null, null, 17.5, Blind, null, null, 15.5);
    insert.holes[0] = hole;
    manufacturing.mountingRequirements[0] = withMountRequirement(manufacturing.mountingRequirements[0],
      [InsertHoleRoute.BeforeCasting],
      withBudget(manufacturing.mountingRequirements[0].budget, Unresolved("machiningErrorMm")));
    manufacturing = withManufacturing(manufacturing, []);
    insert = withInsert(insert, null, null, null, Fabricated(manufacturing));
    d.input.inserts[0] = insert;
    var insertPose = F.fromRotationMatrix(0, 0, 20, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    var pending = materia.tooling.casting.InsertFixturePlanner.missingFixing(insert,
      insertPose,
      F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      d.recipe.hardware);
    check(pending.change == null
      && pending.check.status == "pending" && pending.check.rule == "tooling.fixture.hole-stage." + insert.id,
      "permitted pre-cast route awaiting budget inputs blocks the fixture as Pending, without a source-hole request");
    check(manufacturing.holeRoutes.length == 0 && hole.frame.z == 20,
      "fixture feasibility changes neither the source stage nor its single hole frame");
  }

  static function liftingSourceDeclaration():Void {
    var d = withRecipe(ToolingTests.fixture(), 2, null, withLimits(ToolingTests.fixture().recipe.designReview, 1));
    var insert = d.input.inserts[0], hole = insert.holes[0];
    hole = withHole(hole,
      null,
      null,
      5,
      12,
      Blind,
      {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      5,
      10,
      6.6,
      null,
      withHoleLimits(hole.limits, {minEngagement: 7.8, minTipGap: 1}));
    insert.holes[0] = hole;
    insert = withInsert(insert, null, null, null, null, null, null, InsertRole.LiftingMount);
    d.input.inserts[0] = insert;
    d = withRefreshedFingerprint(withInput(d, null, null, [{id: "lift", insertId: insert.id, holeId: hole.id}]));
    var p = CastingMoldPlanner.plan(d, options(d));
    check(p.changeRequests.filter(change -> change.kind == LiftingPoints).length == 0,
      "source lifting inserts clear the source design request independently of equipment");
    check(p.validation.filter(check -> check.rule == "tooling.handling.flip" && check.status == "pending").length == 1,
      "source declarations do not qualify rigging, capacity or the flip procedure");
    var levelOne = materia.tooling.process.CastabilityAnalysis.sourceReview(d);
    check(levelOne.validation.filter(row -> row.rule == "process.level1.lifting-points"
      && row.status == "pass" && row.affectedIds.length == 1 && row.affectedIds[0] == d.input.id).length == 1,
      "the source-only lifting rule passes with the actual declared source ID");
    var twin = ToolingCodec.copy(d), plate = twin.input.inserts[0];
    var first = withHole(plate.holes[0], null, withFrame(plate.holes[0].frame, -10));
    plate.holes[0] = first;
    var second = withHole(InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue([first]))[0],
      "second-lift", withFrame(first.frame, 10));
    plate.holes.push(second);
    var fixture = withHole(InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue([first]))[0],
      "fixture-only", withFrame(first.frame, 0, 10));
    plate.holes.push(fixture);
    var routes = switch plate.origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Fabricated lifting plate required";
    };
    routes = withManufacturing(routes, [for (plateHole in plate.holes) {
      holeId: plateHole.id, route: InsertHoleRoute.BeforeCasting
    }]);
    twin.input.inserts[0] = withInsert(plate, null, null, null, Fabricated(routes));
    twin = withRecipe(withInput(twin, null, null, [
      {id: "lift-a", insertId: plate.id, holeId: first.id},
      {id: "lift-b", insertId: plate.id, holeId: second.id}
    ]), null, null, withLimits(twin.recipe.designReview, 2));
    var copied = ToolingCodec.copyInput(twin.input);
    twin = withDocument(twin, copied);
    check(materia.tooling.casting.CastHandling.liftingIds(twin).join(",") == "lift-a,lift-b",
      "two declared lifting threads on one plate count twice; the fixture-only thread does not count");
    check(materia.tooling.casting.CastHandling.sourceDeclared(twin),
      "the two-point source requirement uses threads, not plate count");
    var fingerprint = ToolingCodec.inputFingerprint(copied);
    twin.input.liftingPoints.pop();
    check(!materia.tooling.casting.CastHandling.sourceDeclared(twin),
      "removing a lifting declaration restores the missing-point finding");
    check(ToolingCodec.inputFingerprint(twin.input) != fingerprint,
      "lifting declarations enter the source fingerprint");
    twin.input.liftingPoints.push({id: "duplicate", insertId: plate.id, holeId: first.id});
    var duplicate = "";
    try ToolingCodec.copyInput(twin.input) catch (error:Exception) duplicate = '$error';
    check(duplicate == "Duplicate source lifting thread: " + plate.id + "/" + first.id,
      "one physical thread cannot satisfy two lifting-point declarations");
    var manufacturing = switch insert.origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Fabricated lifting insert required";
    };
    manufacturing = withManufacturing(manufacturing, [{
      holeId: hole.id,
      route: InsertHoleRoute.TransferAfterCasting
    }]);
    insert = withInsert(insert, null, null, null, Fabricated(manufacturing));
    d.input.inserts[0] = insert;
    d = withRefreshedFingerprint(d);
    check(CastingMoldPlanner.plan(d, options(d)).changeRequests.filter(change -> change.kind == LiftingPoints).length
      == 1,
      "a future post-cast thread cannot clear the initial lifting request");
    manufacturing = withManufacturing(manufacturing, [{
      holeId: hole.id,
      route: InsertHoleRoute.BeforeCasting
    }]);
    insert = withInsert(insert, null, null, null, Fabricated(manufacturing), null, null, InsertRole.GuideSeat);
    d.input.inserts[0] = insert;
    d = withRefreshedFingerprint(withInput(d, null, null, []));
    var missing = CastingMoldPlanner.plan(d, options(d));
    check(missing.changeRequests.filter(change -> change.kind == LiftingPoints
      && change.blockingChecks.indexOf("tooling.handling.lifting-points") >= 0).length == 1,
      "removing the source lifting declaration restores its design request");
    d = withRecipe(d, null, null, withLimits(d.recipe.designReview, 0));
    check(CastingMoldPlanner.plan(d, options(d)).changeRequests.filter(change -> change.kind == LiftingPoints).length
      == 1,
      "a zero count limit cannot stand in for declared lifting connections or a qualified cradle");
  }

  static function straddlingDatum():Void {
    var d = withRecipe(ToolingTests.fixture(), 2);
    var extra = withInsert(ToolingCodec.copy(d).input.inserts[0],
      "raised-seat",
      null,
      null,
      null,
      null,
      F.translation(-70, 0, 79));
    d.input.features.push(materia.casting.CastingPatterns.box("raised-seat-access",
      InterfaceRecess,
      [materia.casting.CastingPatterns.face("body.z-max")],
      50,
      45,
      1,
      -70,
      0,
      99));
    d.input.inserts.push(extra);
    d.input.features.push({
      id: "insert-raised-seat",
      kind: InsertRecess,
      owner: extra.id,
      geometry: {solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(extra.body), pose: extra.pose},
      openings: [materia.casting.CastingPatterns.feature("raised-seat-access")],
      draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
      cornerRadius: 0,
      adjustable: []
    });
    d = withRefreshedFingerprint(d);
    var p = CastingMoldPlanner.plan(d, options(d));
    var fixture = p.fixtures.filter(fixture -> fixture.insertId == extra.id)[0];
    var bed = p.panels.members.filter(member -> member.panel.id == "bed")[0];
    var socket = bed.panel.operations.filter(operation -> operation.id == MoldFixtures.datum(fixture).id)[0];
    var seals = p.seals.filter(seal -> seal.insertId == extra.id);
    check(seals.length == 1 && seals[0].volume.profiles[0].operationId == socket.id,
      "straddling datum's exact receiver clearance and corner relief have a traced cured closure");
    var top = bed.pose.z + bed.panel.stock.measuredThickness, below = 0;
    for (piece in MoldFixtures.datum(fixture).pieces) if (piece.z < top - 1e-7) {
      below++;
      var contactTolerance = 1e-6;
      check(materia.casting.CastingProfileGeometry.containsRect(socket.contour,
        piece.x - bed.pose.x + contactTolerance,
        piece.y - bed.pose.y + contactTolerance,
        piece.width - 2 * contactTolerance,
        piece.depth - 2 * contactTolerance),
        "datum interior fits its bed socket; boundary contact is permitted");
    }
    check(below > 0
      && MoldFixtures.datum(fixture).pieces.filter(piece -> piece.z + piece.height > top + 1e-7).length > 0,
      "raised datum fixture actually straddles the bed surface");
  }

  static function offCentreFixingPost():Void {
    var d = withRecipe(ToolingTests.fixture(), 2);
    var insert = d.input.inserts[0];
    var bore = withHole(TestInsertHoles.through(20, 20)[0], "service-bore");
    var rawFixing = TestInsertHoles.through(5, 20)[0];
    var fixing = withHole(rawFixing,
      "fixture",
      withFrame(rawFixing.frame, 35),
      null,
      12,
      Blind,
      {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      5,
      10,
      6.6,
      null,
      withHoleLimits(rawFixing.limits, {minEngagement: 7.8, minTipGap: 1}));
    insert = withInsert(insert,
      null,
      Primitive(Box(100, 80, 20)),
      [bore, fixing],
      null,
      null,
      F.fromRotationMatrix(0, 0, 60, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
    TestInsertHoles.beforeCasting(insert);
    d.input.inserts[0] = insert;
    d = withInput(d, [
      {
        id: "insert-seat",
        kind: InsertRecess,
        owner: insert.id,
        geometry: {solid: Insert(insert.body), pose: insert.pose},
        openings: [],
        draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
        cornerRadius: 0,
        adjustable: []
      },
      materia.casting.CastingPatterns.box("bed-access",
        InterfaceRecess,
        [materia.casting.CastingPatterns.face("body.z-min")],
        100,
        80,
        40)
    ]);
    d = withRefreshedFingerprint(withSetup(d, null, F.identity()));
    var p = CastingMoldPlanner.plan(d, options(d)), fixture = p.fixtures[0];
    check(fixture.fixings.length == 1 && fixture.fixings[0].sourceHoleId == fixing.id,
      "An offset source thread gets a supported fixing chase instead of an unused mask");
    check(fixture.boreMasks.length == 1 && fixture.boreMasks[0].sourceHoleId == bore.id,
      "The central unthreaded bore retains its own separate mask");
    check(p.validation.filter(check -> check.rule == "tooling.fixture.clearance." + insert.id).length == 0,
      "Post geometry clears the actual off-centre source fixing");
  }

  static function bedVoidAroundDatum():Void {
    var d = withSetup(withInput(ToolingTests.fixture(),
      [materia.casting.CastingPatterns.box("bed-void",
      ServiceOpening,
      [materia.casting.CastingPatterns.face("body.z-min")],
      100,
      100,
      60,
      0,
      0,
      0)],
      []), null, F.identity());
    var post = {x: -10.0, y: -10.0, z: 0.0, width: 20.0, depth: 20.0, height: 60.0};
    var strategies:Array<materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy> = [{
      featureId: "bed-void",
      strategy: SacrificialEPS,
      priority: 0,
      withdrawal: {x: 0, y: 0, z: -1}
    }];
    var networks = materia.tooling.casting.EPSAccessNetworks.plan(d, strategies, [], [post]);
    check(networks.length == 1 && networks[0].kind == materia.tooling.casting.CoreSupport.CoreSupportKind.RoutedSocket,
      "A bed-open cavity around a datum uses the existing locating-foot EPS network");
    check(Math.abs(materia.tooling.casting.MoldRegions.volume(networks[0].cavity, "bed-void") - 576000) < 1e-6,
      "The datum is reserved from the EPS without changing the source cavity");
    check(materia.tooling.casting.MoldRegions.volume(Intersection([
      networks[0].cavity,
      materia.tooling.casting.MoldRegions.box(post)
    ]),
      "bed-void") < 1e-6,
      "The routed-foot EPS network never occupies its datum support");
    d = withSetup(d, null, F.fromRotationMatrix(0, 0, 100, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]));
    check(materia.tooling.casting.EPSAccessNetworks.plan(d, strategies, [], [post]).length == 0,
      "An ordinary fill-open EPS cavity keeps its existing support route");
  }

  public static function run(d:ToolingDocument):Void {
    var contractDocument = withRecipe(ToolingCodec.copy(d), 2);
    straddlingDatum();
    offCentreFixingPost();
    bedVoidAroundDatum();
    liftingSourceDeclaration();
    mountingRouteRequest();
    unrealizedGeometry();
    replicationReservation(d);
    d = withRecipe(ToolingCodec.copy(d), 2);
    // An intentional recessed seat exercises a real datum support. Proud raw
    // steel now rests directly in a bed rebate, with no backing slivers.
    d = ToolingCodec.copy(d);
    var recessed = withInsert(d.input.inserts[0], null, null, null, null, null,
      withFrame(d.input.inserts[0].pose, null, null, 76));
    d.input.inserts[0] = recessed;
    for (i in 0...d.input.features.length) if (d.input.features[i].owner == recessed.id) {
      var rf = d.input.features[i];
      d.input.features[i] = withFeature(rf, null, null, {solid: rf.geometry.solid, pose: recessed.pose}, [
        materia.casting.CastingPatterns.face("body.x-max"),
        materia.casting.CastingPatterns.feature("seat-access")
      ]);
      break;
    }
    d.input.features.push(materia.casting.CastingPatterns.box("seat-access",
      InterfaceRecess,
      [materia.casting.CastingPatterns.face("body.z-max"), materia.casting.CastingPatterns.face("body.x-max")],
      40,
      30,
      4,
      80,
      0,
      96));
    d = withRefreshedFingerprint(d);
    var late = ToolingCodec.copy(d);
    var lateOrigin:InsertOrigin = switch late.input.inserts[0].origin {
      case Fabricated(manufacturing):
        var routes = manufacturing.holeRoutes.copy();
        routes[0] = {holeId: routes[0].holeId, route: InsertHoleRoute.TransferAfterCasting};
        Fabricated(withManufacturing(manufacturing, routes));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    };
    late.input.inserts[0] = withInsert(late.input.inserts[0], null, null, null, lateOrigin);
    late = withRefreshedFingerprint(late);
    var earlyPlan = CastingMoldPlanner.plan(d, options(d)), latePlan = CastingMoldPlanner.plan(late, options(late));
    var lateHole = late.input.inserts[0].holes[0];
    var steelAdded = Math.PI
      * lateHole.diameter * lateHole.diameter / 4 * lateHole.depth * d.recipe.steelDensityKgM3 * 1e-9;
    check(Math.abs(latePlan.handling.castingMassKg - earlyPlan.handling.castingMassKg - steelAdded) < 1e-9,
      "handling uses solid pre-cast steel where a through bore is drilled later");
    check(latePlan.fixtures[0].boreMasks.length == 0 && earlyPlan.fixtures[0].boreMasks.length == 1,
      "generic mold protection follows the same manufacturing stage as handling");
    var o = options(d), p = CastingMoldPlanner.plan(d, o);
    FabricationTests.run(p);
    var sourceThreads = ToolingCodec.copy(d);
    sourceThreads = withRecipe(sourceThreads, null, withHardware(sourceThreads.recipe.hardware, 24));
    var threads = TestInsertHoles.through(5, InsertBodies.height(sourceThreads.input.inserts[0].body));
    var threadSpec:InsertThread = {
      designation: "M6",
      majorDiameter: 6,
      pitch: 1,
      starts: 1,
      hand: Right,
      internal: true,
      toleranceClass: "6H",
      profile: Metric
    };
    var threadLimits:InsertHoleLimits = {
      policyId: "steel-threaded-hole-v1",
      threaded: {minEngagement: 6, minTipGap: 1},
      minBack: 1.5,
      minWall: 3,
      minClearance: 0.6,
      overrides: []
    };
    threads[0] = withHole(threads[0],
      null,
      withFrame(threads[0].frame, null, -5),
      null,
      null,
      null,
      threadSpec,
      5,
      threads[0].depth,
      6.6,
      null,
      threadLimits);
    var second = withHole(InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue(threads))[0], "second",
      withFrame(threads[0].frame, null, 5));
    threads.push(second);
    var rawUnused = TestInsertHoles.through(3, InsertBodies.height(sourceThreads.input.inserts[0].body))[0];
    var unused = withHole(rawUnused,
      "unused",
      F.translation(10, 0, 0),
      5,
      null,
      null,
      threadSpec,
      5,
      rawUnused.depth,
      6.6,
      null,
      threadLimits);
    threads.push(unused);
    sourceThreads.input.inserts[0] = withInsert(sourceThreads.input.inserts[0], null, null, threads);
    TestInsertHoles.beforeCasting(sourceThreads.input.inserts[0]);
    sourceThreads = withRefreshedFingerprint(sourceThreads);
    var fixed = CastingMoldPlanner.plan(sourceThreads, options(sourceThreads));
    check(fixed.fixtures[0].fixings.length == 2, "datum selects both accessible source steel threads");
    var offsetThread = ToolingCodec.copy(sourceThreads), offsetInsert = offsetThread.input.inserts[0];
    var offsetHole = withHole(InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue(threads))[0],
      null,
      withFrame(threads[0].frame, 17.5, 0));
    offsetInsert = withInsert(offsetInsert,
      null,
      materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(71, 45, 20)),
      [offsetHole],
      null,
      null,
      F.translation(65, 0, 76));
    TestInsertHoles.beforeCasting(offsetInsert);
    offsetThread.input.inserts[0] = offsetInsert;
    for (i in 0...offsetThread.input.features.length) {
      var feat = offsetThread.input.features[i];
      if (feat.id == "seat-access") {
        offsetThread.input.features[i] = withFeature(feat, null, null, {
          solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(71, 45, 4)),
          pose: F.translation(65, 0, 96)
        });
      } else if (feat.owner == offsetInsert.id) {
        offsetThread.input.features[i] = withFeature(feat, null, null, {
          solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(offsetInsert.body),
          pose: offsetInsert.pose
        });
      }
    }
    offsetThread = withRefreshedFingerprint(offsetThread);
    var offsetPlan = CastingMoldPlanner.plan(offsetThread, options(offsetThread));
    check(offsetPlan.fixtures[0].fixings.length == 1,
      "an offset source thread stays accessible between datum locators");
    var locatorPins = offsetPlan.hardware.filter(item -> item.kind
      == materia.tooling.casting.CoreSupport.SupportHardwareKind.FixturePin);
    check(locatorPins.length == 2 && Math.abs(locatorPins[0].pose.x - locatorPins[1].pose.x) < 1e-7
      && Math.abs(locatorPins[0].pose.y - locatorPins[1].pose.y) > 1,
      "datum locators use the clear orthogonal baseline rather than blocking the offset fixing bore");
    var fixtureLocation = fixed.fixtures[0].location;
    check(fixtureLocation.unsupportedReasons.length == 0 && fixtureLocation.report.rank == 3,
      "flat insert support locates three DOFs, independently of datum-to-bed pins");
    var freeCoordinates:Array<String> = [];
    for (motion in fixtureLocation.report.freeMotions) for (coordinate in motion.affectedCoordinates)
      if (freeCoordinates.indexOf(coordinate) < 0) freeCoordinates.push(coordinate);
    std.Comparison.sort(freeCoordinates);
    check(freeCoordinates.join(",") == "rotation-z,translation-x,translation-y",
      "real insert fixture exposes its two lateral translations and yaw");
    check(fixtureLocation.report.preloadIds.length == 2 && fixtureLocation.report.redundantLocations.length == 0,
      "both source-thread screws clamp without becoming lateral locators");
    check(fixed.validation.filter(v -> v.rule == "tooling.fixture.location." + fixed.fixtures[0].insertId
      && v.status == Pending && v.message.indexOf("translation-x") >= 0).length == 1,
      "under-constrained real fixture blocks readiness with named free directions");
    fixed.fixtures[0] = withFixtureLocationRank(fixed.fixtures[0], 6);
    rejects(() -> CastingMoldPlanner.validate(fixed), "forged six-DOF fixture report is rejected");
    fixed.fixtures[0] = withFixtureLocationRank(fixed.fixtures[0], 3);
    var reordered = ToolingCodec.copy(sourceThreads).input.inserts[0];
    reordered.holes.reverse();
    var datum = fixed.fixtures[0],
      reversedCuts = materia.tooling.casting.MoldRegions.MoldVolumeRecords.copy(MoldFixtures.datum(datum));
    reversedCuts.cuts.reverse();
    reversedCuts.pieces.reverse();
    var permuted = materia.tooling.casting.DatumFixtureLocation.plan(reordered,
      sourceThreads.setup.sourceToMold,
      {mountingFace: datum.mountingFace, datum: reversedCuts, fixings: datum.fixings});
    check(ToolingCodec.canonical(permuted) == ToolingCodec.canonical(fixtureLocation),
      "fixture contact report is independent of source hole and support order");
    var clearContacts = true;
    for (contact in fixtureLocation.contacts) if (contact.role == materia.casting.FixtureConstraints
      .FixtureConstraintRole.Location) for (hole in sourceThreads.input.inserts[0].holes) {
      var entry = F.compose(F.compose(sourceThreads.setup.sourceToMold, sourceThreads.input.inserts[0].pose),
        hole.frame);
      var dx = contact.point.x - entry.x, dy = contact.point.y - entry.y;
      if (dx * dx + dy * dy <= 9) clearContacts = false;
    }
    check(clearContacts, "support witnesses lie outside every source thread footprint");
    var missingSupport = withVolume(MoldVolumeRecords.copy(MoldFixtures.datum(datum)), []);
    var unsupportedLocation = materia.tooling.casting.DatumFixtureLocation.plan(reordered,
      sourceThreads.setup.sourceToMold,
      {mountingFace: datum.mountingFace, datum: missingSupport, fixings: datum.fixings});
    check(unsupportedLocation.report.rank == 0
      && unsupportedLocation.unsupportedReasons.length == 1
      && materia.tooling.casting.DatumFixtureLocation.validation(datum.insertId,
      unsupportedLocation).status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
      "screws alone cannot stand in for a missing support contact model");
    check(fixed.fixtures[0].boreMasks.length == 1 && fixed.fixtures[0].boreMasks[0].sourceHoleId == "unused",
      "only the non-fixing hole receives a bore mask");
    var unusedMask = fixed.fixtures[0].boreMasks[0];
    check(unusedMask.plugLength == sourceThreads.recipe.hardware.plugDepth
      && unusedMask.farEndId != null && fixed.hardware.filter(h -> h.id == unusedMask.farEndId).length == 1,
      "unused through-thread has separate entry and resin-side threaded plugs");
    var needsCap = ToolingCodec.copy(sourceThreads);
    for (i in 0...needsCap.input.inserts[0].holes.length) if (needsCap.input.inserts[0].holes[i].id == "unused") {
      needsCap.input.inserts[0].holes[i] = withHole(needsCap.input.inserts[0].holes[i],
        null, null, null, null, null, null, null, null, null, {diameter: 8, depth: 2});
      break;
    }
    needsCap = withRefreshedFingerprint(needsCap);
    var capPlan = CastingMoldPlanner.plan(needsCap, options(needsCap));
    check(capPlan.validation.filter(v -> v.rule
      == "tooling.fixture.hole-protection." + needsCap.input.inserts[0].id + ".unused" && v.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported).length == 1 && !capPlan.fabrication.ready,
      "threaded counterbore needs an explicit sealing cap, never a smooth-pin fallback");
    var protectedHardware = fixed.hardware;
    fixed = withPlan(fixed, protectedHardware.filter(h -> h.id != unusedMask.farEndId));
    rejects(() -> CastingMoldPlanner.validate(fixed), "missing unused-hole far-end mask rejected");
    fixed = withPlan(fixed, protectedHardware);
    for (fixing in fixed.fixtures[0].fixings) {
      var screw = fixed.hardware.filter(h -> h.id == fixing.hardwareId)[0];
      var penetration = MoldOpenings.records(fixed,
        fixed.fixtures[0].insertId).filter(pen -> pen.sourceHoleId == fixing.sourceHoleId)[0];
      check(penetration.plug != null && fixing.engagement + 1 + penetration.plug.length <= threads[0].depth,
        "through-thread fixing has a resin-side plug and a separate tip gap");
      check(Math.abs(screw.length - (fixing.entry.z - screw.pose.z + 6)) < 1e-7,
        "screw clamps the bed and datum with policy thread engagement");
    }
    var targetOpId = fixed.fixtures[0].fixings[0].operationId;
    var targetOpeningIndex = -1;
    for (i in 0...fixed.openings.length)
      if (fixed.openings[i].operationId == targetOpId && fixed.openings[i].protection != null) {
        targetOpeningIndex = i;
        break;
      }
    var savedOpening = fixed.openings[targetOpeningIndex];
    fixed.openings[targetOpeningIndex] = withOpeningPlug(savedOpening, null);
    rejects(() -> CastingMoldPlanner.validate(fixed), "missing resin-side protection rejected");
    fixed.openings[targetOpeningIndex] = savedOpening;
    for (i in 0...fixed.hardware.length) if (fixed.hardware[i].id == fixed.fixtures[0].fixings[0].hardwareId) {
      fixed.hardware[i] = withSupportHardwareLength(fixed.hardware[i], fixed.hardware[i].length + 1);
      break;
    }
    rejects(() -> CastingMoldPlanner.validate(fixed), "altered fixing stack rejected");
    check(p.fixtures[0].fixings.length == 0
      && p.changeRequests.filter(r -> r.kind == "insert-fixture-hole").length == 1,
      "an insert without a usable steel thread blocks its fixture with a source change request");
    var handlingOptions = withOptions(options(d), null, null,
      materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [
        0,
        -1,
        0,
        1,
        0,
        0,
        0,
        0,
        1
      ]),
      d.setup.sourceToMold));
    check(!materia.tooling.casting.CastHandling.plan(d, handlingOptions).requiresFlip,
      "yaw preserves the vertical and does not require lifting/flip");
    handlingOptions = withOptions(handlingOptions, null, null,
      materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [
        1,
        0,
        0,
        0,
        0,
        -1,
        0,
        1,
        0
      ]),
      d.setup.sourceToMold));
    check(materia.tooling.casting.CastHandling.plan(d, handlingOptions).requiresFlip,
      "changing vertical requires handling/flip");
    var bridgePlan = CastingMoldPlanner.plan(d, o);
    var extraCore = CastingMoldPlanner.plan(d, o).cores[0];
    var extraCavity = MoldCores.singleBox(extraCore.cavity, extraCore.id);
    extraCavity = withBox(extraCavity, extraCavity.y - 20, extraCavity.depth + 40);
    // The larger source cavity must also produce larger physical foam and
    // cutting layers; a bounds-only mutation is not a valid later core.
    extraCore = materia.tooling.casting.MoldCoreLayers.box(extraCavity,
      "later-bridge-core",
      d.recipe,
      materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge);
    bridgePlan.cores.push(extraCore);
    var bridgePanels:Array<materia.tooling.panel.PanelAssemblyPlan.PanelPlacement> = [];
    materia.tooling.casting.CoreSupports.sharedBridges(bridgePlan.cavity,
      bridgePlan.document.recipe,
      bridgePlan.cores,
      bridgePanels,
      []);
    var bridgeBounds = materia.casting.CastingProfileGeometry.bounds(materia.tooling.panel.PanelContours
      .outside(bridgePanels.filter(v -> v.panel.id == "core-bridge-0")[0].panel));
    check(Math.abs(bridgeBounds.height - extraCavity.depth / 2) < 1e-8,
      "row bridge uses the largest depth including a later core");
    var rotatedPanels:Array<materia.tooling.panel.PanelAssemblyPlan.PanelPlacement> = [];
    var originalCore = bridgePlan.cores[0], layersBefore = ToolingCodec.canonical(originalCore.layers);
    var rotatedCores = [originalCore];
    materia.tooling.casting.CoreSupports.sharedBridges(bridgePlan.cavity,
      bridgePlan.document.recipe,
      rotatedCores,
      rotatedPanels,
      [],
      materia.tooling.casting.MoldPanels.RaisedWalls.NorthSouth);
    originalCore = rotatedCores[0];
    var carrier = rotatedPanels.filter(panel -> panel.panel.id == MoldCores.carrierId(originalCore))[0];
    var carrierBounds =
      materia.casting.CastingProfileGeometry.bounds(materia.tooling.panel.PanelContours.outside(carrier.panel));
    var actualCarrier = CastingMoldPlanner.box(carrierBounds.width,
      carrierBounds.height,
      carrier.panel.stock.measuredThickness,
      F.compose(carrier.pose, F.translation(carrierBounds.width / 2, carrierBounds.height / 2, 0)));
    var expectedCarrier = MoldCores.stockBounds(originalCore.foamEnvelope, originalCore.id);
    check(Math.abs(actualCarrier.x - expectedCarrier.x) + Math.abs(actualCarrier.y - expectedCarrier.y)
      + Math.abs(actualCarrier.width - expectedCarrier.width) + Math.abs(actualCarrier.depth - expectedCarrier.depth)
      < 1e-7,
      "Rotated shared construction puts the carrier on the original foam footprint");
    check(originalCore.support.bondAreaMm2 > 0 && originalCore.support.bridgeBondAreaMm2 > 0
      && originalCore.support.bridgeBondAreaMm2 <= originalCore.support.bondAreaMm2,
      "Rotated bonds use the transformed foam sections");
    check(ToolingCodec.canonical(originalCore.layers) == layersBefore,
      "Bridge orientation never changes source wire-cut layers");
    var narrowBridge = ToolingCodec.copy(d);
    narrowBridge = withRecipe(narrowBridge, null, withHardware(narrowBridge.recipe.hardware, null, 1000));
    rejects(() -> CastingMoldPlanner.plan(narrowBridge, options(narrowBridge)), "undersized bridge row rejected");
    var intersecting = CastingMoldPlanner.plan(d, o);
    var resinPieces = BoxAlgebra.subtract([p.envelope],
      [for (f in p.document.input.features) CastingMoldPlanner.featureBox(p.document, f)]);
    intersecting.fixtures[0] = withFixtureDatumPieces(intersecting.fixtures[0], [resinPieces[0]]);
    rejects(() -> CastingMoldPlanner.validate(intersecting), "datum/resin intersection rejected before CAD");
    var jigOptions = withOptions(options(d), null, [{
      id: "synthetic-jig",
      datumSchemeId: "synthetic-datums",
      frameReference: "synthetic-frame",
      pose: materia.assembly.AssemblyFrames.identity(),
      masters: [{
        id: "synthetic-bar",
        kind: materia.tooling.casting.ReplicationJig.ReplicationMasterKind.GroundBar,
        body: materia.casting.CastingSolid.Box(60, 20, 10),
        pose: materia.assembly.AssemblyFrames.identity(),
        reference: materia.assembly.AssemblyFrames.identity(),
        members: [materia.casting.InterfaceRelationship.InterfaceMember.ComponentInterface("synthetic-member",
          "synthetic-plane")],
        finish: materia.casting.InterfaceRequirement.InterfaceFinish.JigMaster,
        jacks: [],
        releaseSpec: null,
        flatnessMm: null,
        inspectionReference: null
      }]
    }]);
    var jigPlan = CastingMoldPlanner.plan(d, jigOptions);
    var filteredValidation = jigPlan.validation.filter(check -> !check.rule.startsWith("tooling.replication."));
    jigPlan = withPlan(jigPlan,
      null,
      filteredValidation,
      materia.tooling.ToolingValidation.ToolingReadiness.evaluate(filteredValidation));
    rejects(() -> CastingMoldPlanner.validate(jigPlan),
      "Replication jig validation differs from source and authored jig inventory");

    check(p.features.length == d.input.features.length && p.cores.length == 1, "complete source ownership");
    var cuts = [for (f in d.input.features) CastingMoldPlanner.featureBox(d, f)],
      negative = MoldCores.boxes(p.cores[0].cavity,
        p.cores[0].id);
    for (f in p.formers) for (b in f.volume.pieces) negative.push(b);
    for (fixture in p.fixtures) switch fixture.support {
      case OnDatum(supportDatum, _, _):
        for (piece in supportDatum.pieces) negative.push(piece);
      case OnPanel(_):
    }
    for (i in d.input.inserts) {
      var dimensions = InsertBodies.box(i.body, i.id);
      negative.push(materia.tooling.casting.CastingMoldPlanner.box(dimensions.width,
        dimensions.depth,
        dimensions.height,
        materia.assembly.AssemblyFrames.compose(d.setup.sourceToMold, i.pose)));
    }
    var source = BoxAlgebra.subtract([p.envelope], cuts), reconstructed = BoxAlgebra.subtract([p.cavity], negative);
    check(BoxAlgebra.volume(BoxAlgebra.subtract(source, reconstructed))
      + BoxAlgebra.volume(BoxAlgebra.subtract(reconstructed,
      source)) < 1e-5,
      "orthogonal source/reconstruction symmetric difference");
    check(p.changeRequests.filter(c -> c.kind == "lifting-points").length == 1,
      "unqualified flip requests lifting points");
    check(p.changeRequests.filter(c -> c.id == "allowance-" + d.input.inserts[0].id).length == 1,
      "replication requires source allowance decision");
    p.features.pop();
    rejects(() -> CastingMoldPlanner.validate(p), "missing feature rejected");
    p = CastingMoldPlanner.plan(d, o);
    p.openings.pop();
    rejects(() -> CastingMoldPlanner.validate(p), "unclassified opening rejected");
    var legacyOptions = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec
      .parseJsonValue(ToolingCodec.canonical(o)), "anchorage", new Array<Any>());
    rejects(() -> MoldOptions.read(legacyOptions), "obsolete duplicate process anchorage rejected");
    var raw = materia.casting.CastingRecordCodec.withField(MoldOptions.record(o), "requiresFlip", 1);
    rejects(() -> MoldOptions.read(raw), "handling follows source orientation");
    var volume:materia.tooling.casting.CastingMoldPlan.MoldVolume = {
      id: "test-former",
      material: FormerStock,
      cuts: [],
      regions: [],
      profiles: [],
      pieces: [{x: 0.0, y: 0.0, z: 0.0, width: 10.0, depth: 20.0, height: 30.0}]
    };
    var encoded = ToolingCodec.canonical(MoldVolumeRecords.record(volume));
    check(ToolingCodec.canonical(MoldVolumeRecords.record(MoldVolumeRecords.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(encoded))))
      == encoded,
      "delivered fixture geometry records are canonical");
    raw = materia.casting.CastingRecordCodec.withoutField(materia.casting.CastingRecordCodec.parseJsonValue(encoded),
      "regions");
    rejects(() -> MoldVolumeRecords.snapshot(raw), "region collection is required");
    var shaped = withVolume(MoldVolumeRecords.copy(volume), [], [materia.casting.CastingRegion.Drafted("shaped-former",
      materia.casting.CastingProfiles.rectangle(-20, -15, 40, 30),
      F.identity(),
      60,
      2)]);
    var shapedText = ToolingCodec.canonical(MoldVolumeRecords.record(shaped));
    check(ToolingCodec.canonical(MoldVolumeRecords.record(MoldVolumeRecords.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(shapedText))))
      == shapedText,
      "region-only tooling volume round-trips without box stand-ins");
    var stock = materia.tooling.casting.MoldVolumeBounds.pieces(shaped);
    check(stock.length == 1 && Math.abs(stock[0].width - 40) < 1e-7
      && Math.abs(stock[0].depth - 30) < 1e-7 && Math.abs(stock[0].height - 60) < 1e-7,
      "draft bounds describe stock only, not displaced material");

    raw = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(encoded),
      "material", "mystery");
    rejects(() -> MoldVolumeRecords.snapshot(raw), "unknown material rejected");
    var a = {x: 0.0, y: 0.0, z: 0.0, width: 10.0, depth: 10.0, height: 10.0},
      b = {
        x: 3.0,
        y: 3.0,
        z: 0.0,
        width: 4.0,
        depth: 4.0,
        height: 10.0
      };
    check(Math.abs(BoxAlgebra.volume(BoxAlgebra.subtract([a], [b])) - 840) < 1e-8, "through-hole box subtraction");
    check(BoxAlgebra.groups(BoxAlgebra.subtract([a], [{x: 4, y: -1, z: -1, width: 2, depth: 12, height: 12}])).length
      == 2,
      "disconnected formers split into physical members");
    var unsupported = ToolingCodec.copy(d);
    unsupported = ToolingTestRules.first(unsupported,
      materia.tooling.casting.CastingSetup.CoreStrategy.Unsupported, null);
    var unsupportedPlan = CastingMoldPlanner.plan(unsupported, options(unsupported));
    check(unsupportedPlan.features.filter(f -> f.kind == UnsupportedFeature).length == 1
      && !unsupportedPlan.fabrication.ready,
      "unsupported strategy records a blocking decision without a fake solid");
    check(unsupportedPlan.validation.filter(v -> v.status == "unsupported").length == 1,
      "unsupported strategy has a typed validation");
    var rigid = ToolingCodec.copy(d);
    rigid = ToolingTestRules.first(rigid,
      materia.tooling.casting.CastingSetup.CoreStrategy.ReusableFormer, {x: 0, y: 0, z: 1});
    var rigidPlan = CastingMoldPlanner.plan(rigid, options(rigid));
    check(rigidPlan.changeRequests.filter(v -> v.kind == ReleaseAlternative).length > 0,
      "zero draft emits a physical-release request");
    var overlap = ToolingCodec.copy(d);
    overlap.input.inserts[0] = withInsert(overlap.input.inserts[0],
      null, null, null, null, null, withFrame(overlap.input.inserts[0].pose, 30, null, 40));
    for (i in 0...overlap.input.features.length) if (overlap.input.features[i].kind == "insert-recess") {
      var ovFeature = overlap.input.features[i];
      overlap.input.features[i] = withFeature(ovFeature, null, null,
        {solid: ovFeature.geometry.solid, pose: withFrame(ovFeature.geometry.pose, 30, null, 40)}, []);
      break;
    }
    overlap = withRefreshedFingerprint(overlap);
    rejects(() -> CastingMoldPlanner.plan(overlap, options(overlap)),
      "EPS/insert overlap cannot silently allocate away either body");
    var rotated = withSetup(ToolingCodec.copy(d), null, materia.assembly.AssemblyFrames.fromRotationMatrix(0,
      0,
      100,
      [0, -1, 0, -1, 0, 0, 0, 0, -1]));
    var rotatedPlan = CastingMoldPlanner.plan(rotated, options(rotated));
    var rotatedNegative:Array<materia.casting.Box3> = [];
    for (c in rotatedPlan.cores) rotatedNegative = rotatedNegative.concat(MoldCores.boxes(c.cavity, c.id));
    for (f in rotatedPlan.formers) for (pieceBox in f.volume.pieces) rotatedNegative.push(pieceBox);
    for (fixture in rotatedPlan.fixtures) switch fixture.support {
      case OnDatum(supportDatum, _, _):
        for (piece in supportDatum.pieces) rotatedNegative.push(piece);
      case OnPanel(_):
    }
    for (i in rotated.input.inserts)
      rotatedNegative.push(materia.tooling.casting.CastingMoldPlanner.box(InsertBodies.box(i.body, i.id).width,
        InsertBodies.box(i.body, i.id).depth,
        InsertBodies.box(i.body, i.id).height,
        materia.assembly.AssemblyFrames.compose(rotated.setup.sourceToMold, i.pose)));
    var rotatedSource = BoxAlgebra.subtract([rotatedPlan.envelope],
      [for (f in rotated.input.features) CastingMoldPlanner.featureBox(rotated, f)]),
      rotatedRebuilt = BoxAlgebra.subtract([rotatedPlan.cavity],
        rotatedNegative);
    check(BoxAlgebra.volume(BoxAlgebra.subtract(rotatedSource, rotatedRebuilt))
      + BoxAlgebra.volume(BoxAlgebra.subtract(rotatedRebuilt,
      rotatedSource)) < 1e-5,
      "changed setup orientation preserves exact source reconstruction");
    check(CastingMoldPlanner.fingerprint(rotatedPlan) != CastingMoldPlanner.fingerprint(CastingMoldPlanner.plan(d,
      options(d))),
      "setup orientation regenerates tooling");
    var service = withOptions(options(d), null, null, d.setup.sourceToMold);
    check(!CastingMoldPlanner.plan(d, service).handling.requiresFlip, "service orientation derives flip requirement");
    var physical = CastingMoldPlanner.plan(d, options(d));
    check(physical.handling.castingMassKg > 0, "casting handling includes density-weighted resin and bored-steel mass");
    for (change in physical.changeRequests) for (rule in change.blockingChecks)
      check(physical.validation.filter(v -> v.rule == rule).length == 1,
      "every change request references a real validation rule");
    var handling = physical.handling;
    var qualified = withOptions(options(d), null, null, null, [{
      method: ExternalCradle,
      equipmentReference: "cradle-study",
      capacityKg: handling.castingMassKg * d.recipe.handlingLoadFactor,
      verifiedMassKg: handling.castingMassKg,
      centerOfMass: handling.centerOfMassMoldMm,
      positionToleranceMm: 0.01,
      attachmentIds: ["body"],
      verificationReference: "verified-handling-record"
    }]);
    check(CastingMoldPlanner.plan(d, qualified).changeRequests.filter(c -> c.kind == LiftingPoints).length == 0,
      "typed capacity/CoM/cradle qualification can resolve handling request");
    qualified.liftingEvidence[0] = withLiftingCapacity(qualified.liftingEvidence[0], 1);
    check(CastingMoldPlanner.plan(d, qualified).changeRequests.filter(c -> c.kind == LiftingPoints).length == 1,
      "insufficient typed lifting capacity stays blocking");
    var joint:FoundationJointProcess = {
      jointId: "duplicate",
      materialReference: null,
      cureEvidence: []
    };
    var grout = withOptions(options(d), [joint, joint]);
    rejects(() -> MoldOptions.copy(grout), "duplicate foundation joint process IDs rejected");
    volume.pieces.push({x: 10, y: 0, z: 0, width: 10, depth: 20, height: 30});
    var ordered = ToolingCodec.canonical(MoldVolumeRecords.record(volume));
    volume.pieces.reverse();
    check(ToolingCodec.canonical(MoldVolumeRecords.record(volume)) == ordered,
      "mold box pieces encode in canonical coordinate order");
    volume.pieces.push({x: 5, y: 0, z: 0, width: 10, depth: 20, height: 30});
    rejects(() -> ToolingCodec.canonical(MoldVolumeRecords.record(volume)), "overlapping mold box pieces rejected");
    var machiningSource = ToolingCodec.copy(d);
    machiningSource.input.inserts[0] = withInsert(machiningSource.input.inserts[0],
      null, null, null, null, null, null, null, InsertFinish.MachinedAfterCasting);
    machiningSource = withRefreshedFingerprint(machiningSource);
    var machining = options(machiningSource);
    check(CastingMoldPlanner.plan(machiningSource,
      machining).changeRequests.filter(c -> c.id == "allowance-" + d.input.inserts[0].id).length == 1,
      "source machining requires an allowance decision");
    var oldPrecisionBase = materia.casting.CastingRecordCodec.parseJsonValue(ToolingCodec.canonical(machining));
    var oldPrecisionRows = materia.casting.CastingRecordCodec.array(oldPrecisionBase, "precision");
    var oldPrecision = materia.casting.CastingRecordCodec.withField(oldPrecisionBase, "precision", [
      for (i in 0...oldPrecisionRows.length) i == 0
        ? materia.casting.CastingRecordCodec.withField(oldPrecisionRows[i], "allowance", 1) : oldPrecisionRows[i]
    ]);
    rejects(() -> MoldOptions.read(oldPrecision), "mold options cannot carry source finishing allowances");
    var stockSource = ToolingCodec.copy(d), stockInsert = stockSource.input.inserts[0];
    var stockHole = stockInsert.holes[0];
    stockInsert.holes[0] = withHole(stockHole, null, withFrame(stockHole.frame, null, null, 19), null, 19);
    stockInsert = withInsert(stockInsert, null, null, null, null, [{
      id: "finished-top",
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry
        .Plane(materia.assembly.AssemblyFrames.translation(0,
        0,
        19)),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
      allowanceMm: 1,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: []
    }], null, null, InsertFinish.GroundAfterCasting);
    stockSource.input.inserts[0] = stockInsert;
    stockSource = withRefreshedFingerprint(stockSource);
    var stockOptions = options(stockSource);
    var stockPlan = CastingMoldPlanner.plan(stockSource, stockOptions);
    var stockRule = "tooling.precision.allowance." + stockInsert.id;
    check(stockPlan.validation.filter(v -> v.rule == stockRule && v.status == Pass).length == 1
      && stockPlan.changeRequests.filter(c -> c.id == "allowance-" + stockInsert.id).length == 0,
      "source finishing layer clears the allowance request");
    stockInsert.interfaces[0] = withInterfaceAllowance(stockInsert.interfaces[0], 2);
    stockInsert.holes[0] = withHole(stockInsert.holes[0],
      null, withFrame(stockInsert.holes[0].frame, null, null, 20), null, 20);
    stockSource = withRefreshedFingerprint(stockSource);
    var badStock = CastingMoldPlanner.plan(stockSource, stockOptions);
    check(badStock.validation.filter(v -> v.rule == stockRule && v.status == Fail).length == 1
      && badStock.changeRequests.filter(c -> c.id == "allowance-" + stockInsert.id).length == 1,
      "allowance request returns when modeled stock no longer matches");
    var stockOrigin:InsertOrigin = switch stockSource.input.inserts[0].origin {
      case Fabricated(manufacturing):
        Fabricated(withManufacturing(manufacturing, [{
          holeId: stockSource.input.inserts[0].holes[0].id,
          route: InsertHoleRoute.TransferAfterCasting
        }]));
      case Catalogue(_):
        throw "Fabricated source expected";
    };
    stockSource.input.inserts[0] = withInsert(stockSource.input.inserts[0], null, null, null, stockOrigin);
    stockSource = withRefreshedFingerprint(stockSource);
    var manufacturingReview = CastingMoldPlanner.assess(stockSource, stockOptions);
    check(manufacturingReview.plan != null && manufacturingReview.validation.filter(v -> v.rule
      == "fabrication.insert.hole-geometry." + stockSource.input.inserts[0].id
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 1,
      "resolved post-cast holes preserve nominal mold review with distinct pre-cast geometry");
    check(manufacturingReview.changeRequests.filter(request -> request.blockingChecks
      .indexOf("fabrication.insert.hole-geometry." + stockSource.input.inserts[0].id) >= 0).length == 0,
      "manufacturing work is not turned into a casting geometry change request");
    var finishing = ToolingCodec.copy(d);
    finishing.input.inserts[0] = withInsert(finishing.input.inserts[0],
      null, null, null, null, null, null, null, InsertFinish.ReplicatedAfterCasting);
    finishing = withRefreshedFingerprint(finishing);
    var sourceReplication = CastingMoldPlanner.plan(finishing, options(finishing));
    check(sourceReplication.validation.filter(check -> check.rule
      == "tooling.precision.replication." + finishing.input.inserts[0].id && check.status == Pending).length == 1,
      "source replication requires its master and release without an options route");
    var invalidEvidence = materia.casting.CastingRecordCodec.withField(MoldOptions.record(o), "liftingEvidence",
      ["nonempty string is not qualification"]);
    rejects(() -> MoldOptions.read(invalidEvidence), "lifting requires a typed qualification record");
    var invalidRule = CastingMoldPlanner.plan(d, o);
    invalidRule.changeRequests[0] = withChangeBlockingChecks(invalidRule.changeRequests[0], ["missing-rule"]);
    rejects(() -> CastingMoldPlanner.validate(invalidRule), "change requests cannot name nonexistent validation rules");
    ReviewContractTests.run(CastingMoldPlanner.plan(contractDocument, options(contractDocument)));
    ProcessTests.run(CastingMoldPlanner.plan(contractDocument, options(contractDocument)));
    println('CastingMoldTests: $assertions assertions passed');
  }

  static function replicationReservation(document:ToolingDocument):Void {
    var d = ToolingCodec.copy(document), insert = d.input.inserts[0];
    insert = withInsert(insert,
      null,
      materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(40, 30, 14)),
      [],
      null,
      [{
        id: "replication-face",
        geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 15)),
        route: materia.casting.InterfaceRequirement.InterfaceRoute.Replicated,
        allowanceMm: 1,
        finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
        permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.JigMaster],
        positionToleranceMm: 0.01,
        datumReference: "primary",
        relationshipIds: []
      }],
      F.translation(80, 0, 85),
      null,
      InsertFinish.ReplicatedAfterCasting);
    TestInsertHoles.beforeCasting(insert);
    d.input.inserts[0] = insert;
    var recessIndex = -1;
    for (i in 0...d.input.features.length) if (d.input.features[i].owner == insert.id) {
      recessIndex = i;
      break;
    }
    var recess = withFeature(d.input.features[recessIndex],
      null,
      null,
      {solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(insert.body), pose: insert.pose},
      [materia.casting.CastingPatterns.face("body.x-max")]);
    d.input.features[recessIndex] = recess;
    var occupied = materia.tooling.casting.InterfaceQualification.finishingStock(d.input, insert);
    check(occupied.status == Fail && occupied.affectedIds.join(",") == insert.id
      && occupied.message.indexOf("replication-face") >= 0 && occupied.message.indexOf("casting material") >= 0,
      "a nominal replication gap fails when it is still occupied by source casting material");
    var gap = withFeature(materia.casting.CastingFeatureCodec.copy([recess])[0],
      "replication-gap",
      materia.casting.CastingFeature.CastingFeatureKind.InterfaceRecess,
      {
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(40, 30, 1)),
        pose: F.translation(80, 0, 99)
      },
      [
        materia.casting.CastingPatterns.face("body.x-max"),
        materia.casting.CastingPatterns.face("body.z-max")
      ]);
    d.input.features.push(gap);
    var reserved = materia.tooling.casting.InterfaceQualification.finishingStock(d.input, insert);
    check(reserved.status == Pass, "explicit source gap clears the nominal allowance decision");
    var obstruction = withInsert(materia.tooling.ToolingCodec.copy(document).input.inserts[0],
      "gap-obstruction",
      materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(2, 2, 1)),
      [],
      null,
      null,
      F.translation(80, 0, 99));
    TestInsertHoles.beforeCasting(obstruction);
    d.input.inserts.push(obstruction);
    var blocked = materia.tooling.casting.InterfaceQualification.finishingStock(d.input, insert);
    check(blocked.status == Fail && blocked.message.indexOf("gap-obstruction") >= 0,
      "a second insert cannot occupy the reserved replication gap");
  }
}
