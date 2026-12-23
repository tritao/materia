import manufacturingkit.testing.SpecFixtures;
import manufacturingkit.testing.TestInsertHoles;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingRecordCodec;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.project.CanonicalJson;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.CoreSupports;
import materia.tooling.casting.MoldCores;
import materia.tooling.panel.PanelCodec;

/** Planning/persistence remain buildable with ProjectKit alone, without native CAD. */
class BoxPlannerTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function rejects(fn:Void->Void, label:String):Void {
    var caught = false;
    try fn() catch (_:Exception) caught = true;
    check(caught, label);
  }

  public static function main():Void run(ToolingTests.fixture());

  static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?y:Float,
      ?z:Float):materia.assembly.AssemblyRecord.AssemblyFrame return new AssemblyFrame(x != null ? x : f.x,
    y != null ? y : f.y, z != null ? z : f.z, f.qx, f.qy, f.qz, f.qw);
  static function withDoc(d:ToolingDocument, ?input:materia.tooling.casting.CastingToolingInput,
      ?setup:materia.tooling.casting.CastingSetup,
      ?recipe:materia.tooling.ToolingRecipe):ToolingDocument return {
        input: input != null ? input : d.input,
        setup: setup != null ? setup : d.setup,
        recipe: recipe != null ? recipe : d.recipe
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
      ?datumScheme:Null<materia.casting.FoundationDatumScheme>,
      ?setDatum:Bool):materia.tooling.casting.CastingToolingInput return {
        id: i.id,
        revision: i.revision,
        lengthUnit: i.lengthUnit,
        datumScheme: setDatum == true ? datumScheme : i.datumScheme,
        interfaceContext: i.interfaceContext,
        interfaces: i.interfaces,
        envelope: i.envelope,
        features: i.features,
        postCureInserts: i.postCureInserts,
        inserts: i.inserts,
        liftingPoints: i.liftingPoints
      };
  static function withInsert(i:materia.tooling.casting.CastingToolingInput.CastingToolingInsert,
      ?body:materia.casting.InsertSpec.InsertBody,
      ?holes:Array<materia.casting.InsertHole>,
      ?origin:materia.casting.InsertOrigin,
      ?interfaces:Array<materia.casting.InterfaceRequirement>,
      ?pose:materia.assembly.AssemblyRecord.AssemblyFrame):materia.tooling.casting.CastingToolingInput
    .CastingToolingInsert return {
      id: i.id,
      body: body != null ? body : i.body,
      holes: holes != null ? holes : i.holes,
      origin: origin != null ? origin : i.origin,
      anchorage: i.anchorage,
      interfaces: interfaces != null ? interfaces : i.interfaces,
      material: i.material,
      pose: pose != null ? pose : i.pose,
      role: i.role,
      label: i.label,
      positionTolerance: i.positionTolerance,
      finish: i.finish
    };
  static function withHole(h:materia.casting.InsertHole, ?id:String,
      ?frame:materia.assembly.AssemblyRecord.AssemblyFrame, ?depth:Float,
      ?thread:Null<materia.casting.InsertHole.InsertThread>, ?setThread:Bool,
      ?tapDrill:Null<Float>, ?setTapDrill:Bool,
      ?threadDepth:Null<Float>, ?setThreadDepth:Bool,
      ?clearanceDiameter:Float,
      ?counterbore:Null<materia.casting.InsertHole.InsertCounterbore>, ?setCounterbore:Bool,
      ?limits:materia.casting.InsertHole.InsertHoleLimits):materia.casting.InsertHole return {
        id: id != null ? id : h.id,
        frame: frame != null ? frame : h.frame,
        diameter: h.diameter,
        depth: depth != null ? depth : h.depth,
        extent: h.extent,
        thread: setThread == true ? thread : h.thread,
        tapDrill: setTapDrill == true ? tapDrill : h.tapDrill,
        threadDepth: setThreadDepth == true ? threadDepth : h.threadDepth,
        clearanceDiameter: clearanceDiameter != null ? clearanceDiameter : h.clearanceDiameter,
        counterbore: setCounterbore == true ? counterbore : h.counterbore,
        relief: h.relief,
        limits: limits != null ? limits : h.limits
      };
  static function withLimits(l:materia.casting.InsertHole.InsertHoleLimits,
      threaded:Null<{minEngagement:Float, minTipGap:Float}>):materia.casting.InsertHole.InsertHoleLimits return {
        policyId: l.policyId,
        threaded: threaded,
        minBack: l.minBack,
        minWall: l.minWall,
        minClearance: l.minClearance,
        overrides: l.overrides
      };
  static function withFeature(f:materia.casting.CastingFeature,
      ?geometry:materia.casting.CastingFeature.CastingGeometry,
      ?openings:Array<materia.casting.CastingFeature.CastingOpening>):materia.casting.CastingFeature return {
        id: f.id,
        kind: f.kind,
        geometry: geometry != null ? geometry : f.geometry,
        openings: openings != null ? openings : f.openings,
        draft: f.draft,
        cornerRadius: f.cornerRadius,
        owner: f.owner,
        adjustable: f.adjustable
      };
  static function withManufacturing(m:materia.casting.InsertManufacturing,
      holeRoutes:Array<{holeId:String,
    route:materia.casting.InsertManufacturing.InsertHoleRoute}>):materia.casting.InsertManufacturing return {
      material: m.material,
      blank: m.blank,
      holeRoutes: holeRoutes,
      mountingRequirements: m.mountingRequirements,
      inspections: m.inspections,
      processReference: m.processReference
    };
  static function withRecipe(r:materia.tooling.ToolingRecipe,
      ?panel:materia.tooling.panel.PanelStockSpec, ?jointClearance:Float,
      ?hardware:materia.tooling.ToolingRecipe.ToolingHardware,
      ?coreWireAxis:materia.tooling.ToolingRecipe.CoreWireAxis, ?adhesiveLineThickness:Float,
      ?minimumLigament:Float):materia.tooling.ToolingRecipe return {
        former: r.former,
        featureRules: r.featureRules,
        designReview: r.designReview,
        id: r.id,
        revision: r.revision,
        panel: panel != null ? panel : r.panel,
        core: r.core,
        jointClearance: jointClearance != null ? jointClearance : r.jointClearance,
        jointLiningAllowance: r.jointLiningAllowance,
        jointMachiningAllowance: r.jointMachiningAllowance,
        hardware: hardware != null ? hardware : r.hardware,
        coreWireAxis: coreWireAxis != null ? coreWireAxis : r.coreWireAxis,
        adhesiveLineThickness: adhesiveLineThickness != null ? adhesiveLineThickness : r.adhesiveLineThickness,
        mixDensityKgM3: r.mixDensityKgM3,
        steelDensityKgM3: r.steelDensityKgM3,
        handlingLoadFactor: r.handlingLoadFactor,
        linerThickness: r.linerThickness,
        routerDiameter: r.routerDiameter,
        minimumLigament: minimumLigament != null ? minimumLigament : r.minimumLigament,
        resinSpec: r.resinSpec,
        releaseSystem: r.releaseSystem,
        adhesiveSpec: r.adhesiveSpec,
        processEvidence: r.processEvidence
      };
  static function withPanelStock(p:materia.tooling.panel.PanelStockSpec,
      measuredThickness:Float):materia.tooling.panel.PanelStockSpec return {
        materialSpec: p.materialSpec,
        nominalThickness: p.nominalThickness,
        measuredThickness: measuredThickness,
        thicknessVariation: p.thicknessVariation,
        width: p.width,
        height: p.height,
        coatedFace: p.coatedFace,
        allowedRotations: p.allowedRotations,
        directionConstraint: p.directionConstraint
      };
  static function withHardware(h:materia.tooling.ToolingRecipe.ToolingHardware,
      locatingPinDiameter:Float):materia.tooling.ToolingRecipe.ToolingHardware return {
        fixtureReceiver: h.fixtureReceiver,
        plugDepth: h.plugDepth,
        plugMaterial: h.plugMaterial,
        sealMargin: h.sealMargin,
        sealMaterial: h.sealMaterial,
        minimumBridgeWidth: h.minimumBridgeWidth,
        locatingPinDiameter: locatingPinDiameter,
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
  static function withCore(c:materia.tooling.casting.CastingMoldPlan.CastingMoldCore,
      support:materia.tooling.casting.CoreSupport):materia.tooling.casting.CastingMoldPlan.CastingMoldCore return {
        id: c.id,
        featureId: c.featureId,
        cavity: c.cavity,
        foamEnvelope: c.foamEnvelope,
        layers: c.layers,
        coveringThickness: c.coveringThickness,
        support: support
      };
  static function withSupport(s:materia.tooling.casting.CoreSupport, ?kind:CoreSupportKind,
      ?foot:Null<materia.tooling.casting.CoreSupport.CoreFoot>, ?setFoot:Bool,
      ?bondedPanelIds:Array<String>):materia.tooling.casting.CoreSupport return {
        kind: kind != null ? kind : s.kind,
        assemblyByLayer: s.assemblyByLayer,
        breakoutAfterLift: s.breakoutAfterLift,
        adhesiveSpec: s.adhesiveSpec,
        adhesiveThickness: s.adhesiveThickness,
        fitClearance: s.fitClearance,
        embedDepth: s.embedDepth,
        bondAreaMm2: s.bondAreaMm2,
        bridgeBondAreaMm2: s.bridgeBondAreaMm2,
        clampBearingAreaMm2: s.clampBearingAreaMm2,
        socketOperationId: s.socketOperationId,
        registrationProfiles: s.registrationProfiles,
        foot: setFoot == true ? foot : s.foot,
        panelIds: s.panelIds,
        bondedPanelIds: bondedPanelIds != null ? bondedPanelIds : s.bondedPanelIds,
        hardware: s.hardware,
        padClosure: s.padClosure
      };
  static function withCutting(c:materia.tooling.casting.CoreSupport.CoreCutting,
      ?solid:materia.casting.CastingRegion,
      ?wireDirection:{x:Float, y:Float, z:Float}):materia.tooling.casting.CoreSupport.CoreCutting return {
        solid: solid != null ? solid : c.solid,
        block: c.block,
        stockToMold: c.stockToMold,
        wireDirection: wireDirection != null ? wireDirection : c.wireDirection,
        entryFace: c.entryFace,
        exitFace: c.exitFace
      };
  static function withPlan(p:materia.tooling.casting.CastingMoldPlan,
      ?hardware:Array<materia.tooling.casting.CoreSupport.SupportHardware>):materia.tooling.casting
    .CastingMoldPlan return {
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
      hardware: hardware != null ? hardware : p.hardware,
      changeRequests: p.changeRequests,
      validation: p.validation,
      fabrication: p.fabrication
    };
  static function withFixing(f:materia.tooling.casting.CastingMoldPlan.InsertFixtureFixing,
      engagement:Float):materia.tooling.casting.CastingMoldPlan.InsertFixtureFixing return {
        sourceHoleId: f.sourceHoleId,
        hardwareId: f.hardwareId,
        panelId: f.panelId,
        operationId: f.operationId,
        entry: f.entry,
        engagement: engagement,
        threadSpec: f.threadSpec
      };
  static function withFixtureRank(f:materia.tooling.casting.CastingMoldPlan.MoldInsertFixture,
      rank:Int):materia.tooling.casting.CastingMoldPlan.MoldInsertFixture return {
        insertId: f.insertId,
        location: {
          contacts: f.location.contacts,
          origin: f.location.origin,
          referenceLengthMm: f.location.referenceLengthMm,
          report: {
            rank: rank,
            freeMotions: f.location.report.freeMotions,
            redundantLocations: f.location.report.redundantLocations,
            preloadIds: f.location.report.preloadIds
          },
          unsupportedReasons: f.location.unsupportedReasons
        },
        support: f.support,
        mountingFace: f.mountingFace,
        attachmentEvidence: f.attachmentEvidence,
        fixings: f.fixings,
        boreMasks: f.boreMasks,
        assemblyClearance: f.assemblyClearance
      };
  static function withHardwareLength(h:materia.tooling.casting.CoreSupport.SupportHardware,
      length:Float):materia.tooling.casting.CoreSupport.SupportHardware return {
        attachmentIds: h.attachmentIds,
        id: h.id,
        kind: h.kind,
        pose: h.pose,
        diameter: h.diameter,
        length: length
      };
  static function withValidationStatus(v:materia.tooling.ToolingValidation,
      status:materia.tooling.ToolingDiagnostic.ToolingCheckStatus):materia.tooling.ToolingValidation return {
        rule: v.rule,
        affectedIds: v.affectedIds,
        status: status,
        severity: v.severity,
        message: v.message,
        evidence: v.evidence
      };
  static function withOpeningSealMargin(o:materia.tooling.casting.CastingMoldPlan.MoldOpening,
      sealMargin:Float):materia.tooling.casting.CastingMoldPlan.MoldOpening {
    var prot = o.protection;
    if (prot == null) return o;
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
        sealMargin: sealMargin,
        sealingFace: prot.sealingFace,
        plug: prot.plug
      }
    };
  }
  static function withOpContour(o:materia.tooling.panel.PanelPlan.PanelOperation,
      contour:Array<materia.casting.CastingProfile.CastingSegment>):materia.tooling.panel.PanelPlan
    .PanelOperation return {
      id: o.id,
      kind: o.kind,
      contour: contour,
      side: o.side,
      setupId: o.setupId,
      depth: o.depth,
      through: o.through,
      toolDiameter: o.toolDiameter,
      reliefToolDiameter: o.reliefToolDiameter,
      accessVia: o.accessVia
    };
  static function withPlacementPose(p:materia.tooling.panel.PanelAssemblyPlan.PanelPlacement,
      pose:materia.assembly.AssemblyRecord.AssemblyFrame):materia.tooling.panel.PanelAssemblyPlan
    .PanelPlacement return {
      panel: p.panel,
      pose: pose,
      withdrawal: p.withdrawal
    };
  static function withFeatureIdx(features:Array<materia.casting.CastingFeature>,
      pred:materia.casting.CastingFeature->Bool):Int {
    for (i in 0...features.length) if (pred(features[i])) return i;
    throw "Feature not found";
  }

  public static function run(d:ToolingDocument):Void {
    d = ToolingCodec.copy(d);
    d = withDoc(d, null, null, withRecipe(d.recipe, null, null, null, null, null, 2));
    var insertSize = InsertBodies.box(d.input.inserts[0].body, "seat");
    var newBody = materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(insertSize.width,
      insertSize.depth,
      15));
    var hole = TestInsertHoles.through(5, InsertBodies.height(newBody))[0];
    hole = withHole(hole, null, null, null,
      {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      }, true,
      5, true,
      hole.depth, true,
      6.6,
      null, false,
      {
        policyId: "steel-threaded-hole-v1",
        threaded: {minEngagement: 6, minTipGap: 1},
        minBack: 1.5,
        minWall: 3,
        minClearance: 0.6,
        overrides: []
      });
    d.input.inserts[0] = withInsert(d.input.inserts[0], newBody, [hole], null, null,
      withFrame(d.input.inserts[0].pose, null, null, 85));
    var recessIdx = withFeatureIdx(d.input.features, f -> f.kind == "insert-recess");
    var recess = d.input.features[recessIdx];
    d.input.features[recessIdx] = withFeature(recess, {
      solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(d.input.inserts[0].body),
      pose: withFrame(recess.geometry.pose, null, null, 85)
    });
    d = withDoc(d, null, withSetup(d.setup, ToolingCodec.inputFingerprint(d.input)));
    var withDatums = ToolingCodec.copy(d);
    withDatums = withDoc(withDatums, withInput(withDatums.input, {
      id: "fixture-datums",
      foundationId: d.input.id,
      primary: {
        id: "primary",
        reference: materia.casting.FoundationDatumScheme.DatumReference.BodyFace("body.z-max"),
        frame: F.translation(0, 0, 100)
      },
      secondary: {
        id: "secondary",
        reference: materia.casting.FoundationDatumScheme.DatumReference.BodyFace("body.x-min"),
        frame: F.fromRotationMatrix(-100, 0, 50, [0, 0, -1, 0, 1, 0, 1, 0, 0])
      },
      tertiary: {
        id: "tertiary",
        reference: materia.casting.FoundationDatumScheme.DatumReference.BodyFace("body.y-min"),
        frame: F.fromRotationMatrix(0, -90, 50, [1, 0, 0, 0, 0, -1, 0, 1, 0])
      }
    }, true));
    withDatums = withDoc(withDatums, null,
      withSetup(withDatums.setup, ToolingCodec.inputFingerprint(withDatums.input)));
    var datumPlan = CastingMoldPlanner.planSinglePocket(withDatums);
    check(datumPlan.validation.filter(v -> v.rule == "tooling.datum.contacts." + d.input.id
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending).length == 1,
      "box planner preserves datum contact qualification gate");
    var carrierPlan = CastingMoldPlanner.planSinglePocket(d), carrierBody = carrierPlan.cavity;
    var sourceBefore = ToolingCodec.encode(carrierPlan.document), carrierFace = F.translation(0, 70, 102);
    var carrier = CoreSupports.insertCarrier(carrierPlan,
      "dry-fixture",
      carrierFace,
      {x: -20, y: 60, z: 90, width: 40, depth: 20, height: 12});
    check(carrier.panel.contactFace == materia.tooling.ToolingEnums.ContactFace.NegativeZ,
      "Upward source face contacts the dry carrier underside");
    check(materia.tooling.casting.DatumFixtures.panelOnFace([carrier], carrierFace) == carrier,
      "Dry carrier uses the same source-plane receiver selection");
    var pads = carrierPlan.formers.filter(former -> former.volume.id.indexOf("fixture-carrier-dry-fixture-") == 0);
    check(pads.length == 2, "Dry carrier has one physical support pad per side wall");
    for (pad in pads) {
      check(pad.volume.pieces.length == 1 && pad.volume.pieces[0].height == 2,
        "Pad height comes from the source contact plane and actual wall top");
      var piece = pad.volume.pieces[0];
      check(piece.x + piece.width <= carrierBody.x + 1e-7 || piece.x >= carrierBody.x + carrierBody.width - 1e-7,
        "Dry pads rest on wall tops outside the resin footprint");
    }
    check(sourceBefore == ToolingCodec.encode(carrierPlan.document),
      "Carrier construction never changes casting source geometry");
    check(carrierPlan.validation.filter(row -> row.rule == "loads-handling" && row.status == "pending").length == 1,
      "Carrier construction preserves the existing load and handling qualification gate");
    rejects(() -> CoreSupports.insertCarrier(carrierPlan,
      "low",
      F.translation(0, 70, 101),
      {x: -20, y: 60, z: 90, width: 40, depth: 20, height: 11}),
      "Carrier below dry clearance is rejected");
    var blockedContact = "";
    try CoreSupports.insertCarrier(carrierPlan,
      "blocked-contact",
      F.translation(0, 0, 102),
      {x: -20, y: -10, z: 90, width: 40, depth: 20, height: 12}) catch (error:Exception) blockedContact =
      '$error';
    check(blockedContact.indexOf("crosses the source insert contact plane") >= 0,
      "An existing core support cannot be cut through the insert contact face");
    var crossing = materia.tooling.panel.PanelJoints.blank("cross-beam",
      80,
      40,
      d.recipe.panel,
      d.recipe.routerDiameter,
      2);
    carrierPlan.supportPanels.push({panel: crossing,
      pose: F.translation(-40, 50, 118), withdrawal: {x: 0, y: 0, z: 1}});
    carrierPlan.cores[0] = withCore(carrierPlan.cores[0],
      withSupport(carrierPlan.cores[0].support, Bridge, null, false, [crossing.id]));
    var cross = CoreSupports.insertCarrier(carrierPlan,
      "dry-cross",
      carrierFace,
      {x: -20, y: 60, z: 90, width: 40, depth: 20, height: 12});
    var clearances = cross.panel.operations.filter(operation -> operation.id == "clear-cross-beam");
    check(clearances.length == 1 && clearances[0].kind == materia.tooling.panel.PanelPlan.PanelOperationKind.Rebate,
      "Crossed dry carrier receives an explicit open rebate for the core bridge");
    check(Math.abs(clearances[0].depth - (d.recipe.panel.measuredThickness - 16 + d.recipe.jointClearance)) < 1e-7,
      "Carrier rebate depth follows actual support height plus the declared clearance");
    check(cross.panel.contactFace == materia.tooling.ToolingEnums.ContactFace.NegativeZ,
      "Crossing relief preserves the source insert contact face");
    crossing.operations[0] = withOpContour(crossing.operations[0],
      materia.tooling.panel.PanelContours.circle(40, 20, 20));
    var nonRectangle = "";
    try CoreSupports.insertCarrier(carrierPlan,
      "round-cross",
      carrierFace,
      {x: -20, y: 60, z: 90, width: 40, depth: 20, height: 12}) catch (error:Exception) nonRectangle = '$error';
    check(nonRectangle.indexOf("exact non-rectangular support intersection") >= 0,
      "A curved support is never cleared with its bounding rectangle");
    var sidePlan = CastingMoldPlanner.planSinglePocket(d);
    var arm = CoreSupports.insertCarrier(sidePlan,
      "right-arm",
      F.translation(60, 70, 102),
      {x: 40, y: 60, z: 90, width: 40, depth: 20, height: 12});
    check(arm.pose.x == 40 - d.recipe.minimumLigament,
      "A source footprint wholly on one side gets a carrier arm to its adjacent wall");
    var armPads = sidePlan.formers.filter(former -> former.volume.id.indexOf("fixture-carrier-right-arm-") == 0);
    check(armPads.length == 1 && armPads[0].volume.pieces[0].x == sidePlan.cavity.x + sidePlan.cavity.width,
      "A carrier arm has one real wall-top pad, with no floating opposite support");
    var pattern = ToolingCodec.copy(d);
    var firstHole = pattern.input.inserts[0].holes[0];
    pattern.input.inserts[0].holes[0] = withHole(firstHole, null, withFrame(firstHole.frame, -8));
    var second = withHole(materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0],
      "second", withFrame(hole.frame, 8));
    pattern.input.inserts[0].holes.push(second);
    TestInsertHoles.beforeCasting(pattern.input.inserts[0]);
    pattern = withDoc(pattern, null, withSetup(pattern.setup, ToolingCodec.inputFingerprint(pattern.input)));
    var patterned = CastingMoldPlanner.planSinglePocket(pattern);
    check(patterned.fixtures[0].fixings.length == 2, "both source threads produce independent fixings");
    var shallowBase = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    var shallow = withHole(shallowBase, null, null,
      materia.casting.InsertHole.InsertHoleCodec.threadLimits(shallowBase).minEngagement + materia.casting
      .InsertHole.InsertHoleCodec.threadLimits(shallowBase).minTipGap + pattern.recipe.hardware.plugDepth - 0.1);
    check(materia.tooling.casting.InsertFixturePlanner.select(shallow,
      F.compose(pattern.setup.sourceToMold, pattern.input.inserts[0].pose),
      patterned.fixtures[0].mountingFace,
      pattern.recipe.hardware) == null,
      "screw and far-end plug cannot consume the same depth");
    check(MoldOpenings.records(patterned).filter(p -> p.insertId == "seat" && p.sourceHoleId != null).length == 2,
      "each insert penetration traces to its source hole");
    patterned.fixtures[0].fixings[0] = withFixing(patterned.fixtures[0].fixings[0], 0.001);
    rejects(() -> CastingMoldPlanner.validate(patterned), "engagement must match the numeric source policy");
    var counterbored = ToolingCodec.copy(d);
    counterbored.input.inserts[0].holes[0] = withHole(counterbored.input.inserts[0].holes[0],
      null, null, null, null, false, null, false, null, false, null, {diameter: 9, depth: 2}, true);
    counterbored = withDoc(counterbored, null,
      withSetup(counterbored.setup, ToolingCodec.inputFingerprint(counterbored.input)));
    var counterboredPlan = CastingMoldPlanner.planSinglePocket(counterbored);
    var selected = materia.tooling.casting.InsertFixturePlanner.select(counterbored.input.inserts[0].holes[0],
      F.compose(counterbored.setup.sourceToMold, counterbored.input.inserts[0].pose),
      counterboredPlan.fixtures[0].mountingFace,
      counterbored.recipe.hardware);
    check(selected != null && selected.engagement == 6 && selected.insertion == 8,
      "source fixing selection separates full-thread engagement from insertion through a counterbore");
    var noThread = ToolingCodec.copy(d);
    var noThreadHole = noThread.input.inserts[0].holes[0];
    noThread.input.inserts[0].holes[0] = withHole(noThreadHole,
      null, null, null, null, true, null, true, null, true, null, null, false,
      withLimits(noThreadHole.limits, null));
    noThread = withDoc(noThread, null, withSetup(noThread.setup, ToolingCodec.inputFingerprint(noThread.input)));
    var blocked = CastingMoldPlanner.planSinglePocket(noThread);
    check(blocked.fixtures[0].fixings.length == 0
      && blocked.changeRequests.filter(r -> r.kind == "insert-fixture-hole").length == 1 && !blocked.fabrication.ready,
      "plain bore never becomes an invented thread");
    var late = ToolingCodec.copy(d);
    switch late.input.inserts[0].origin {
      case Fabricated(manufacturing):
        var routes = manufacturing.holeRoutes.copy();
        routes[0] = {
          holeId: routes[0].holeId,
          route: materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting
        };
        late.input.inserts[0] = withInsert(late.input.inserts[0], null, null,
          Fabricated(withManufacturing(manufacturing, routes)));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    }
    late = withDoc(late, null, withSetup(late.setup, ToolingCodec.inputFingerprint(late.input)));
    var latePlan = CastingMoldPlanner.planSinglePocket(late);
    check(latePlan.fixtures[0].fixings.length == 0 && latePlan.fixtures[0].boreMasks.length == 0,
      "post-cast thread supplies neither a pour-time fixing nor a fictitious bore mask");
    check(latePlan.changeRequests.filter(r -> r.kind == "insert-fixture-hole").length == 1,
      "a fixture needs a usable pre-cast source hole when its only service thread is late");
    var forgedSeal = CastingMoldPlanner.planSinglePocket(d);
    var sourcePenetration = MoldOpenings.records(forgedSeal).filter(pen -> pen.sourceHoleId
      == d.input.inserts[0].holes[0].id)[0];
    switch forgedSeal.document.input.inserts[0].origin {
      case Fabricated(manufacturing):
        var routes = manufacturing.holeRoutes.copy();
        routes[0] = {
          holeId: routes[0].holeId,
          route: materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting
        };
        forgedSeal.document.input.inserts[0] = withInsert(forgedSeal.document.input.inserts[0], null, null,
          Fabricated(withManufacturing(manufacturing, routes)));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    }
    var stageSealError = "";
    try materia.tooling.casting.DatumFixtures.validatePanelSeal(forgedSeal,
      sourcePenetration) catch (error:Exception) stageSealError = '$error';
    check(stageSealError.indexOf("Insert penetration has no unique source hole") >= 0,
      "a service-only thread cannot qualify a pre-cast insert-sealed penetration");
    var undecided = ToolingCodec.copy(d);
    switch undecided.input.inserts[0].origin {
      case Fabricated(manufacturing):
        undecided.input.inserts[0] = withInsert(undecided.input.inserts[0], null, null,
          Fabricated(withManufacturing(manufacturing, [])));
      case Catalogue(_):
        throw "Fabricated fixture expected";
    }
    undecided = withDoc(undecided, null, withSetup(undecided.setup, ToolingCodec.inputFingerprint(undecided.input)));
    var undecidedPlan = CastingMoldPlanner.planSinglePocket(undecided);
    check(undecidedPlan.fixtures[0].fixings.length == 0 && undecidedPlan.fixtures[0].boreMasks.length == 0
      && undecidedPlan.validation.filter(v -> v.rule == "tooling.fixture.hole-stage." + d.input.inserts[0].id
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending).length == 1,
      "undecided manufacturing stage cannot become an existing fixture thread");
    check(undecidedPlan.changeRequests.filter(r -> r.kind == "insert-fixture-hole").length == 0,
      "an undecided source hole route requests manufacturing planning rather than a casting change");
    var p = CastingMoldPlanner.planSinglePocket(d), initialFingerprint = CastingMoldPlanner.fingerprint(p);
    var staleManufacturing = CastingMoldPlanner.planSinglePocket(d);
    var staleRule = "fabrication.insert.inspection." + d.input.inserts[0].id;
    for (i in 0...staleManufacturing.validation.length) {
      if (staleManufacturing.validation[i].rule == staleRule)
        staleManufacturing.validation[i] = withValidationStatus(staleManufacturing.validation[i],
          materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass);
    }
    var manufacturingError = "";
    try CastingMoldPlanner.validate(staleManufacturing) catch (error:Exception) manufacturingError = '$error';
    check(manufacturingError.indexOf("Insert manufacturing validation differs from source") >= 0,
      "a planned inspection cannot be forged into physical inspection evidence");
    var stockRule = "tooling.precision.allowance." + d.input.inserts[0].id;
    check(p.validation.filter(v -> v.rule == stockRule
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending).length == 1
      && p.changeRequests.filter(r -> r.id == "allowance-" + d.input.inserts[0].id).length == 1,
      "single-pocket mold keeps an undeclared source finishing layer pending");
    var stocked = ToolingCodec.copy(d);
    var stockedHole = stocked.input.inserts[0].holes[0];
    stocked.input.inserts[0] = withInsert(stocked.input.inserts[0], null,
      [withHole(stockedHole, null, withFrame(stockedHole.frame, null, null, 14), 14,
      null, false, null, false, 14, true)],
      null,
      [{
        id: "ground-top",
        geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 14)),
        route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
        allowanceMm: 1,
        finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
        permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
        positionToleranceMm: 0.01,
        datumReference: "primary",
        relationshipIds: []
      }]);
    stocked = withDoc(stocked, null, withSetup(stocked.setup, ToolingCodec.inputFingerprint(stocked.input)));
    var reserved = CastingMoldPlanner.planSinglePocket(stocked);
    check(reserved.validation.filter(v -> v.rule == stockRule
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 1
      && reserved.changeRequests.filter(r -> r.id == "allowance-" + stocked.input.inserts[0].id).length == 0,
      "single-pocket mold uses the same source finishing-geometry decision");
    var fixing = p.fixtures[0].fixings[0];
    var screws = p.hardware.filter(item -> item.id == fixing.hardwareId);
    check(screws.length == 1 && screws[0].kind == materia.tooling.casting.CoreSupport.SupportHardwareKind.FixtureScrew,
      "The shared receiver emits exactly one physical source-thread screw");
    var badLength = CastingMoldPlanner.planSinglePocket(d);
    for (i in 0...badLength.hardware.length) {
      if (badLength.hardware[i].id == fixing.hardwareId)
        badLength.hardware[i] = withHardwareLength(badLength.hardware[i], badLength.hardware[i].length + 1);
    }
    rejects(() -> CastingMoldPlanner.validate(badLength), "A forged fixture screw stack is rejected");
    var missingCap = CastingMoldPlanner.planSinglePocket(d);
    missingCap = withPlan(missingCap, missingCap.hardware.filter(item -> item.kind
      != materia.tooling.casting.CoreSupport.SupportHardwareKind.BorePlug));
    rejects(() -> CastingMoldPlanner.validate(missingCap), "A missing far-end source-thread plug is rejected");
    check(p.fixtures[0].location.report.rank == 3, "direct bed contact leaves three insert freedoms");
    check(p.validation.filter(check -> check.rule == "tooling.fixture.location." + p.fixtures[0].insertId
      && check.status == "pending" && check.message.indexOf("translation-x") >= 0).length == 1,
      "box fixture names its unconstrained lateral direction");
    var forged = CastingMoldPlanner.planSinglePocket(d), locationError = "";
    forged.fixtures[0] = withFixtureRank(forged.fixtures[0], 6);
    try CastingMoldPlanner.validate(forged) catch (error:Exception) locationError = '$error';
    check(locationError.indexOf("Panel fixture location differs from source geometry") >= 0,
      "a forged fully constrained box fixture is rejected");
    check(p.panels.members.length == 5 && p.openings.length == 9, "all sockets/lands and fixing hole classified");
    check(p.sourceFingerprint == ToolingCodec.documentFingerprint(d), "mold provenance");
    var forgedSolid = CastingMoldPlanner.planSinglePocket(d), solidError = "";
    forgedSolid.cores[0].layers[0] = withCutting(forgedSolid.cores[0].layers[0],
      materia.tooling.casting.MoldRegions.box({
        x: 0,
        y: 0,
        z: 0,
        width: 1,
        depth: 1,
        height: 1
      }));
    try CastingMoldPlanner.validate(forgedSolid) catch (error:Exception) solidError = '$error';
    check(solidError.indexOf("Invalid ruled core cutting definition") >= 0,
      "finished cutting solid cannot change behind its source foam geometry");
    var missingSolid = CastingMoldPlanner.planSinglePocket(d);
    runtime.DynamicAccess.setField(missingSolid.cores[0].layers[0], "solid", null);
    rejects(() -> CastingMoldPlanner.validate(missingSolid), "Invalid ruled core cutting definition");
    p.cores[0].layers[0] = withCutting(p.cores[0].layers[0], null, {x: 1, y: 1, z: 0});
    rejects(() -> CastingMoldPlanner.validate(p), "unsupported wire direction rejected");
    p = CastingMoldPlanner.planSinglePocket(d);
    p.openings.pop();
    rejects(() -> CastingMoldPlanner.validate(p), "missing penetration classification");
    var panelEncoded = PanelCodec.encode(p.panels.members[0].panel);
    var panel = CastingRecordCodec.withField(CastingRecordCodec.parseJsonValue(panelEncoded), "version", 1);
    rejects(() -> PanelCodec.decode(CanonicalJson.write(panel)), "old panel encoding rejected");
    var panelRoot = CastingRecordCodec.parseJsonValue(panelEncoded);
    var panelInner = CastingRecordCodec.withField(CastingRecordCodec.field(panelRoot, "panel"), "contactOpenings",
      null);
    panel = CastingRecordCodec.withField(panelRoot, "panel", panelInner);
    rejects(() -> PanelCodec.decode(CanonicalJson.write(panel)), "null opening list rejected");
    d = withDoc(d, null, null, withRecipe(d.recipe, withPanelStock(d.recipe.panel, 18.2)));
    check(CastingMoldPlanner.fingerprint(CastingMoldPlanner.planSinglePocket(d)) != initialFingerprint,
      "stock changes invalidate package");
    var bridge = CastingMoldPlanner.planSinglePocket(d);
    check(bridge.cores[0].support.kind == CoreSupportKind.Bridge && bridge.supportPanels.length == 4,
      "suspended core receives carrier and pinned bridge");
    var wrongBed = CastingMoldPlanner.planSinglePocket(d);
    wrongBed.cores[0] = withCore(wrongBed.cores[0],
      withSupport(wrongBed.cores[0].support, CoreSupportKind.RoutedSocket));
    rejects(() -> CastingMoldPlanner.validate(wrongBed), "bed socket cannot alter a solid casting floor");
    var bedDoc = ToolingCodec.copy(d);
    var bedFeatIdx = withFeatureIdx(bedDoc.input.features, f -> f.kind != "insert-recess");
    var bedFeat = bedDoc.input.features[bedFeatIdx];
    bedDoc.input.features[bedFeatIdx] = withFeature(bedFeat,
      {solid: bedFeat.geometry.solid, pose: withFrame(bedFeat.geometry.pose, null, null, 40)},
      [materia.casting.CastingPatterns.face("body.z-max")]);
    bedDoc = withDoc(bedDoc, null, withSetup(bedDoc.setup, ToolingCodec.inputFingerprint(bedDoc.input)));
    var bed = CastingMoldPlanner.planSinglePocket(bedDoc), core = bed.cores[0];
    check(core.support.kind == CoreSupportKind.RoutedSocket && bed.supportPanels.length == 0,
      "bed opening selects routed socket");
    check(bed.openings.length == 10 && core.support.foot != null, "bed socket classified and separate foot defined");
    var foot = core.support.foot;
    if (foot == null) throw "Missing foot";
    check(Math.abs(MoldCores.singleBox(core.foamEnvelope, core.id).z - bed.cavity.z) < 1e-7
      && foot.foam.z < bed.cavity.z,
      "main core height preserved and foot buried");
    var effort = materia.tooling.export.ToolingFabrication.effort(bed, SpecFixtures.fabrication());
    var mainBlank = core.layers[0].block, footBlank = foot.cutting.block;
    check(Math.abs(effort.sacrificialEPSVolumeMm3 - mainBlank.width
      * mainBlank.depth * mainBlank.height - footBlank.width * footBlank.depth * footBlank.height) < 1e-7,
      "EPS stock effort includes the separately cut locating foot");
    var wrongBridge = CastingMoldPlanner.planSinglePocket(bedDoc);
    wrongBridge.cores[0] = withCore(wrongBridge.cores[0],
      withSupport(wrongBridge.cores[0].support, CoreSupportKind.Bridge));
    rejects(() -> CastingMoldPlanner.validate(wrongBridge), "bridge cannot pass a closed top");
    var escaped = CastingMoldPlanner.planSinglePocket(bedDoc);
    var wide = withRecipe(ToolingCodec.copy(bedDoc).recipe, null, 30);
    rejects(() -> CoreSupports.build(escaped.cores[0], escaped.cavity, wide, escaped.panels.members[0], [], []),
      "socket clearance cannot escape core sealing land");
    var noAdhesive = ToolingCodec.copy(bedDoc);
    noAdhesive = withDoc(noAdhesive, null, null, withRecipe(noAdhesive.recipe, null, null, null, null, 0));
    rejects(() -> CastingMoldPlanner.planSinglePocket(noAdhesive), "zero adhesive thickness rejected");
    bed.cores[0] = withCore(bed.cores[0], withSupport(bed.cores[0].support, null,
      {foam: foot.foam, cutting: withCutting(foot.cutting, null, {x: 1, y: 0, z: 0})}, true));
    rejects(() -> CastingMoldPlanner.validate(bed), "foot cutting direction validated");
    var constrained = ToolingCodec.copy(d);
    constrained = withDoc(constrained, null, null, withRecipe(constrained.recipe, null, 0.1));
    rejects(() -> ToolingCodec.copy(constrained), "clearance must include stock variation and allowances");
    var sealPlan = CastingMoldPlanner.planSinglePocket(d);
    for (i in 0...sealPlan.openings.length) {
      if (sealPlan.openings[i].operationId == "insert-fixing-fixing" && sealPlan.openings[i].protection != null)
        sealPlan.openings[i] = withOpeningSealMargin(sealPlan.openings[i], 100);
    }
    rejects(() -> CastingMoldPlanner.validate(sealPlan), "seal margin rejected before native CAD");
    for (axis in [
      materia.tooling.ToolingRecipe.CoreWireAxis.X,
      materia.tooling.ToolingRecipe.CoreWireAxis.Y,
      materia.tooling.ToolingRecipe.CoreWireAxis.Z
    ]) {
      var direction = ToolingCodec.copy(d);
      direction = withDoc(direction, null, null, withRecipe(direction.recipe, null, null, null, axis));
      var cut = CastingMoldPlanner.planSinglePocket(direction).cores[0].layers[0];
      check(cut.wireDirection.x * cut.wireDirection.x
        + cut.wireDirection.y * cut.wireDirection.y + cut.wireDirection.z * cut.wireDirection.z == 1,
        "declared wire axis and faces");
    }
    var circular = materia.casting.CastingProfiles.circle(7, -3, 8);
    var prism = CoreSupports.prismCutting(circular,
      20,
      F.translation(3, 4, 5),
      materia.tooling.ToolingRecipe.CoreWireAxis.X);
    check(prism.block.width == 20 && prism.block.depth == 16 && prism.block.height == 16 && prism.wireDirection.x == 1,
      "a curved prism aligns its extrusion with the declared stock wire axis");
    check(materia.tooling.casting.MoldRegions.boxes(prism.solid) == null,
      "the rectangular blank never substitutes for curved foam material");
    var before = ToolingCodec.canonical(prism);
    circular[0] = {
      kind: circular[0].kind,
      start: {x: circular[0].start.x + 1, y: circular[0].start.y},
      end: circular[0].end,
      center: circular[0].center,
      sweep: circular[0].sweep
    };
    check(ToolingCodec.canonical(prism) == before, "cutting records own their finished profiles");
    var depthError = "";
    try CoreSupports.prismCutting(materia.casting.CastingProfiles.circle(0, 0, 8),
      0,
      F.identity(),
      materia.tooling.ToolingRecipe.CoreWireAxis.Z) catch (error:Exception) depthError = '$error';
    check(depthError.indexOf("Invalid core cutting depth") >= 0, "zero-depth prism stock is rejected before CAD");
    check(!p.fabrication.ready && p.validation.length > 0, "readiness separate from successful planning");
    check(p.changeRequests.filter(x -> x.kind == "lifting-points").length == 1,
      "inverted box handling requires lifting points");
    var longId = "";
    for (_ in 0...128) longId += "a";
    var derived = materia.tooling.ToolingIds.derive("core-", longId, "-socket");
    materia.tooling.panel.PanelCodec.identifier(derived);
    check(derived.length <= 128, "derived source IDs always satisfy shared vocabulary");
    var oversized = ToolingCodec.copy(d);
    oversized = withDoc(oversized, null, null,
      withRecipe(oversized.recipe, null, null, withHardware(oversized.recipe.hardware, 4)));
    rejects(() -> CastingMoldPlanner.planSinglePocket(oversized), "support obround must fit the selected router");
    var padPlan = CastingMoldPlanner.planSinglePocket(d);
    var padIdx = -1;
    for (i in 0...padPlan.supportPanels.length) {
      if (padPlan.supportPanels[i].panel.id.endsWith("-north-pad")) padIdx = i;
    }
    var pad = padPlan.supportPanels[padIdx];
    padPlan.supportPanels[padIdx] = withPlacementPose(pad, withFrame(pad.pose, null,
      MoldCores.singleBox(padPlan.cores[0].foamEnvelope, padPlan.cores[0].id).y));
    rejects(() -> CastingMoldPlanner.validate(padPlan), "carrier pad overlap rejected by neutral planner");
    println('BoxPlannerTests: $assertions assertions passed');
  }
}
