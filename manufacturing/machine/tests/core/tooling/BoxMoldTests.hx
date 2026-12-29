import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.tooling.BoxMoldCad;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.ToolingBlock;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.CoreSupports;
import materia.tooling.casting.MoldCores;

class BoxMoldTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function rejects(fn:() -> Void, label:String, ?expected:String):Void {
    var caught = false;
    var message = "";
    try fn() catch (e:Exception) {
      caught = true;
      message = '$e';
      println("Expected rejection: " + message);
    }
    check(caught && (expected == null || message.contains(expected)), label + "; got " + message);
  }

  public static function main():Void run();

  static function finishedCore():Void {
    final baseCutting = CoreSupports.cutting({x: -17, y: 12, z: 4, width: 40, depth: 30, height: 20},
      materia.tooling.ToolingRecipe.CoreWireAxis.Z);
    final cutting:materia.tooling.casting.CoreSupport.CoreCutting = {
      solid: materia.casting.CastingRegion.Placed({
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Cylinder(16, 20)),
        pose: F.translation(20, 15, 0)
      }),
      block: baseCutting.block,
      stockToMold: baseCutting.stockToMold,
      wireDirection: baseCutting.wireDirection,
      entryFace: baseCutting.entryFace,
      exitFace: baseCutting.exitFace
    };
    final scope = materia.cad.modeling.Scope();
    final cache = PosedParts();
    defer {
      scope.close();
      cache.close();
    }
    final world = scope.own(cache.posed(materia.machine.tooling.ToolingVolume.fromCoreCutting("circular-core", cutting),
      cutting.stockToMold));
    final expected = scope.own(materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(8, 4, 24, 3, 27)));
    final missing = scope.own(expected.subtractAll([world]));
    final excess = scope.own(world.subtractAll([expected]));
    check(missing.volume() + excess.volume() < 1e-7,
      "finished circular foam follows its stock frame and never becomes its rectangular cutting blank");
    final sourcePose = F.fromRotationMatrix(3, 27, 4, [0, 0, 1, 1, 0, 0, 0, 1, 0]);
    final posedCylinder =
      scope.own(materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinder(8, 20),
      sourcePose)));
    for (axis in [
      materia.tooling.ToolingRecipe.CoreWireAxis.X,
      materia.tooling.ToolingRecipe.CoreWireAxis.Y,
      materia.tooling.ToolingRecipe.CoreWireAxis.Z
    ]) {
      final record = CoreSupports.prismCutting(materia.casting.CastingProfiles.circle(0, 0, 8), 20, sourcePose, axis);
      final posed = scope.own(cache.posed(materia.machine.tooling.ToolingVolume.fromCoreCutting("posed-circular-core",
        record), record.stockToMold));
      final absent = scope.own(posedCylinder.subtractAll([posed]));
      final added = scope.own(posed.subtractAll([posedCylinder]));
      check(absent.volume() + added.volume() < 1e-7,
        "exact curved core geometry is invariant under stock wire-axis selection: " + axis);
    }
  }

  public static function run():Void {
    finishedCore();
    final hole = SinglePocketSetup.document().input.inserts[0].holes[0];
    final protection = materia.machine.tooling.ToolingPin.boreMask(hole, 5);
    check((protection is materia.machine.standard.SocketSetScrew),
      "tapped-hole protection is standard threaded hardware");
    final plug = cast(protection, materia.machine.standard.SocketSetScrew);
    final sourceThread = hole.thread ?? throw "The pocket setup needs a tapped source hole";
    check(plug.thread.majorDiameter == sourceThread.majorDiameter
      && plug.thread.pitch == sourceThread.pitch && !plug.thread.internal,
      "plug carries the mating source thread, rather than a smooth tap-drill pin");
    final shape = plug.geometry();
    check(shape.shape.threadedFaces().length == 1, "plug CAD retains its external thread attribute");
    // The flat point, at z = -length in the screw's frame (socket at the origin), must stay solid.
    final end = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(1, -plug.length,
      -plug.length + plug.thread.pitch / 2));
    final leak = end.subtract(shape);
    final leakVolume = leak.volume();
    leak.close();
    end.close();
    shape.close();
    check(leakVolume < 1e-7, "driving socket leaves a solid resin-sealing end");
    final foundationCache = PosedParts();
    defer foundationCache.close();
    for (t in [18.0, 17.8]) {
      for (rotated in [false, true]) {
        for (bed in [false, true]) {
          final d = SinglePocketSetup.document(t,
            rotated, bed);
          final p = CastingMoldPlanner.planSinglePocket(d);
          final report = CastingMoldCad.review(p);
          final original = foundationCache.posed(SinglePocketSetup.foundation(bed).body, d.setup.sourceToMold);
          final actual = CastingMoldCad.reconstructed(p);
          final missing = original.subtractAll([actual]);
          final excess = actual.subtractAll([original]);
          check(missing.volume() + excess.volume() < 1e-5, "actual foundation CAD matches mold reconstruction");
          missing.close();
          excess.close();
          original.close();
          actual.close();
          check(report.symmetricDifferenceMm3 < 1e-5, "casting symmetric difference");
          check(report.validation.count(row -> row.rule.startsWith("tooling.cad.") && row.status == "pass") == 4,
            "single-pocket case reports the same four actual CAD checks through the common API");
          check(p.panels.members.length == 5 && p.cores.length == 1 && p.fixtures.length == 1, "complete box kit");
          check(Math.abs(MoldCores.singleBox(p.cores[0].cavity, p.cores[0].id).height - 60) < 1e-6,
            "finished cavity derives from the declared cut and body");
          final c = p.cores[0];
          check(Math.abs(MoldCores.singleBox(c.foamEnvelope,
            c.id).width + 2 * c.coveringThickness - MoldCores.singleBox(c.cavity,
            c.id).width) < 1e-8,
            "covering is included in cavity size");
          check(c.layers[0].wireDirection.y == 1
            && c.layers[0].block.depth == MoldCores.singleBox(c.foamEnvelope, c.id).depth,
            "ruled block wire definition");
          check(p.panels.members[0].panel.stock.measuredThickness == t, "measured thickness preserved");
          check(Math.abs(p.cavity.width - (rotated ? 180 : 240)) < 1e-6, "setup rotates cavity and all tooling");
          check(report.assembly.assemblyOrder[0] == "bed", "bed installs before supported members");
          check(report.assembly.removalOrder.length == (bed ? 7 : 9)
            && report.demolding.removalOrder.length == (bed ? 7 : 10),
            "support geometry participates in graphs");
          check(p.cores[0].support.kind == (bed ? CoreSupportKind.RoutedSocket : CoreSupportKind.Bridge),
            "support selected from opening");
          check(p.supportPanels.length == (bed ? 0 : 4), "support templates realized");
          if (bed) {
            final foot = p.cores[0].support.foot;
            check(foot != null && foot.foam.z < p.cavity.z,
              "locating foot embedded below bed without extending cavity");
            check(report.demolding.removalOrder.indexOf("bed") < report.demolding.removalOrder.indexOf(p.cores[0].id),
              "bed released before foot withdrawal");
          } else {
            check(report.assemblyGroups.length == 1 && report.assemblyGroups[0].members.contains("core-pocket"),
              "prebonded hanging unit installed together");
            check(report.permanentGroups.length == 1
              && report.demolding.removalOrder.indexOf("core-pocket-bridge-carrier")
              < report.demolding.removalOrder.indexOf("core-pocket"),
              "bonded fixture removed as one unit before core");
            check(report.demolding.removalOrder.indexOf("core-pocket")
              < report.demolding.removalOrder.indexOf("cured-casting"),
              "suspended core removed before lifting casting");
          }
          final saved = CastingMoldCad.assembly(p).encode();
          final restored = MachineAssembly.decode(saved, materia.machine.tooling.ToolingComponents.registry());
          restored.validate();
          check(restored.encode() == saved, "saved recipes restore complete assembly");
          check(report.validation.length > 0 && !report.fabrication.ready, "physical qualification pending");
        }
      }
    }
    final baseMetric = SinglePocketSetup.document();
    // The M8 blind policy needs thicker stock than the M6 example.
    final mi0 = baseMetric.input.inserts[0];
    final insertSize = InsertBodies.box(mi0.body, mi0.id);
    final newBody = materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(insertSize.width,
      insertSize.depth,
      20));
    final newPoseZ = mi0.pose.z - (20 - insertSize.height);
    final threadChoice =
      materia.machine.structural.InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(8).mating());
    final blindPattern = materia.machine.structural.InsertHoles.tappedBlind(threadChoice,
      InsertBodies.height(newBody));
    final newInsert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: mi0.id,
      body: newBody,
      holes: materia.machine.structural.InsertHoles.records(blindPattern),
      origin: mi0.origin,
      anchorage: mi0.anchorage,
      interfaces: mi0.interfaces,
      material: mi0.material,
      pose: AssemblyFrame(mi0.pose.x, mi0.pose.y, newPoseZ, mi0.pose.qx, mi0.pose.qy, mi0.pose.qz, mi0.pose.qw),
      role: mi0.role,
      label: mi0.label,
      positionTolerance: mi0.positionTolerance,
      finish: mi0.finish
    };
    final newFeatures = [for (feature in baseMetric.input.features)
      if (feature.owner == mi0.id) {
        id: feature.id,
        kind: feature.kind,
        geometry: {
          solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(newBody),
          pose: AssemblyFrame(feature.geometry.pose.x, feature.geometry.pose.y, newPoseZ, feature.geometry.pose.qx,
            feature.geometry.pose.qy, feature.geometry.pose.qz, feature.geometry.pose.qw)
        },
        openings: feature.openings,
        draft: feature.draft,
        cornerRadius: feature.cornerRadius,
        owner: feature.owner,
        adjustable: feature.adjustable
      } else feature];
    final mIn = baseMetric.input;
    final mS = baseMetric.setup;
    final mR = baseMetric.recipe;
    final mH = mR.hardware;
    final metricInput:materia.tooling.casting.CastingToolingInput = {
      id: mIn.id,
      revision: mIn.revision,
      lengthUnit: mIn.lengthUnit,
      datumScheme: mIn.datumScheme,
      interfaceContext: mIn.interfaceContext,
      interfaces: mIn.interfaces,
      envelope: mIn.envelope,
      features: newFeatures,
      postCureInserts: mIn.postCureInserts,
      inserts: [newInsert].concat(mIn.inserts.slice(1)),
      liftingPoints: mIn.liftingPoints
    };
    final metric:materia.tooling.ToolingDocument = {
      input: metricInput,
      setup: {
        id: mS.id,
        revision: mS.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(metricInput),
        sourceToMold: mS.sourceToMold,
        fillHeightMm: mS.fillHeightMm,
        freeboardMm: mS.freeboardMm
      },
      recipe: {
        former: mR.former,
        featureRules: mR.featureRules,
        designReview: mR.designReview,
        id: mR.id,
        revision: mR.revision,
        panel: mR.panel,
        core: mR.core,
        jointClearance: mR.jointClearance,
        jointLiningAllowance: mR.jointLiningAllowance,
        jointMachiningAllowance: mR.jointMachiningAllowance,
        hardware: {
          fixtureReceiver: mH.fixtureReceiver,
          plugDepth: mH.plugDepth,
          plugMaterial: mH.plugMaterial,
          sealMargin: mH.sealMargin,
          sealMaterial: mH.sealMaterial,
          minimumBridgeWidth: mH.minimumBridgeWidth,
          locatingPinDiameter: mH.locatingPinDiameter,
          supportScrewDiameter: 8,
          supportClearanceDiameter: 9,
          secondaryPinTravel: mH.secondaryPinTravel,
          padDepth: mH.padDepth,
          labelOffset: mH.labelOffset,
          datumThickness: mH.datumThickness,
          datumPostWidth: mH.datumPostWidth,
          formerFlangeThickness: mH.formerFlangeThickness,
          formerFlangeMargin: mH.formerFlangeMargin,
          fixturePinDiameter: mH.fixturePinDiameter,
          fixturePinEmbed: mH.fixturePinEmbed,
          fixturePinSpacing: mH.fixturePinSpacing,
          fixtureSlotToolDiameter: mH.fixtureSlotToolDiameter
        },
        coreWireAxis: mR.coreWireAxis,
        adhesiveLineThickness: mR.adhesiveLineThickness,
        mixDensityKgM3: mR.mixDensityKgM3,
        steelDensityKgM3: mR.steelDensityKgM3,
        handlingLoadFactor: mR.handlingLoadFactor,
        linerThickness: mR.linerThickness,
        routerDiameter: mR.routerDiameter,
        minimumLigament: mR.minimumLigament,
        resinSpec: mR.resinSpec,
        releaseSystem: mR.releaseSystem,
        adhesiveSpec: mR.adhesiveSpec,
        processEvidence: mR.processEvidence
      }
    };
    final selected = CastingMoldPlanner.planSinglePocket(metric);
    final hardware = BoxMoldCad.assembly(selected);
    var screws = 0;
    for (row in hardware.components()) {
      if ((row.component is materia.machine.standard.SocketHeadCapScrew)) {
        final screw = cast(row.component, materia.machine.standard.SocketHeadCapScrew);
        check(screw.diameter == 8, "CAD hardware follows recipe M8 selection");
        screws++;
      }
    }
    check(screws == 3, "insert screw and both bridge screws use selected diameter");
    function withPlan(base:materia.tooling.casting.CastingMoldPlan,
        ?openings:Array<materia.tooling.casting.CastingMoldPlan.MoldOpening>,
        ?cores:Array<materia.tooling.casting.CastingMoldPlan.CastingMoldCore>,
        ?panels:materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord):materia.tooling
      .casting.CastingMoldPlan return {
        construction: base.construction,
        id: base.id,
        document: base.document,
        sourceFingerprint: base.sourceFingerprint,
        options: base.options,
        handling: base.handling,
        envelope: base.envelope,
        cavity: base.cavity,
        panels: panels ?? base.panels,
        supportPanels: base.supportPanels,
        cores: cores ?? base.cores,
        coreUnits: base.coreUnits,
        formers: base.formers,
        seals: base.seals,
        fixtures: base.fixtures,
        features: base.features,
        openings: openings ?? base.openings,
        hardware: base.hardware,
        changeRequests: base.changeRequests,
        validation: base.validation,
        fabrication: base.fabrication
      };
    function withCoreSupport(core:materia.tooling.casting.CastingMoldPlan.CastingMoldCore,
        support:materia.tooling.casting.CoreSupport):materia.tooling.casting.CastingMoldPlan.CastingMoldCore return {
          id: core.id,
          featureId: core.featureId,
          cavity: core.cavity,
          foamEnvelope: core.foamEnvelope,
          layers: core.layers,
          coveringThickness: core.coveringThickness,
          support: support
        };
    var p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document());
    p = withPlan(p, p.openings.filter(x -> x.operationId != "insert-fixing-fixing"));
    rejects(() -> BoxMoldCad.penetrations(p), "unclassified hole fails");
    p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document());
    final sealedOpenings = [for (open in p.openings)
      if (open.operationId == "insert-fixing-fixing" && open.protection != null) {
        final pr = open.protection;
        {
          panelId: open.panelId,
          operationId: open.operationId,
          kind: open.kind,
          sealingIds: open.sealingIds,
          sealSpec: open.sealSpec,
          protection: {
            kind: pr.kind,
            insertId: pr.insertId,
            sourceHoleId: pr.sourceHoleId,
            coreId: pr.coreId,
            sealMargin: 19,
            sealingFace: pr.sealingFace,
            plug: pr.plug
          }
        };
      } else open];
    p = withPlan(p, sealedOpenings);
    rejects(() -> BoxMoldCad.penetrations(p), "seal margin fails");
    p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document());
    p = withPlan(p, null, null, {
      id: p.panels.id,
      members: [for (m in p.panels.members)
        if (m.panel.id == "south") {panel: m.panel, pose: m.pose, withdrawal: {x: 0, y: 1, z: 0}}
        else if (m.panel.id == "north") {panel: m.panel, pose: m.pose, withdrawal: {x: 0, y: -1, z: 0}}
        else m],
      joints: p.panels.joints
    });
    rejects(() -> BoxMoldCad.review(p), "trapped opposite walls rejected");
    var d = SinglePocketSetup.document();
    var badBed = CastingMoldPlanner.planSinglePocket(d);
    final bb0 = badBed.cores[0];
    final bbs = bb0.support;
    badBed = withPlan(badBed, null, [withCoreSupport(bb0, {
      kind: CoreSupportKind.RoutedSocket,
      assemblyByLayer: bbs.assemblyByLayer,
      breakoutAfterLift: bbs.breakoutAfterLift,
      adhesiveSpec: bbs.adhesiveSpec,
      adhesiveThickness: bbs.adhesiveThickness,
      fitClearance: bbs.fitClearance,
      embedDepth: bbs.embedDepth,
      bondAreaMm2: bbs.bondAreaMm2,
      bridgeBondAreaMm2: bbs.bridgeBondAreaMm2,
      clampBearingAreaMm2: bbs.clampBearingAreaMm2,
      socketOperationId: bbs.socketOperationId,
      registrationProfiles: bbs.registrationProfiles,
      foot: bbs.foot,
      panelIds: bbs.panelIds,
      bondedPanelIds: bbs.bondedPanelIds,
      hardware: bbs.hardware,
      padClosure: bbs.padClosure
    })].concat(badBed.cores.slice(1)));
    rejects(() -> CastingMoldPlanner.validate(badBed),
      "bed support cannot bridge a solid casting floor",
      "Core support disagrees with opening");
    d = SinglePocketSetup.document(18, false, true);
    var badBridge = CastingMoldPlanner.planSinglePocket(d);
    final br0 = badBridge.cores[0];
    final brs = br0.support;
    badBridge = withPlan(badBridge, null, [withCoreSupport(br0, {
      kind: CoreSupportKind.Bridge,
      assemblyByLayer: brs.assemblyByLayer,
      breakoutAfterLift: brs.breakoutAfterLift,
      adhesiveSpec: brs.adhesiveSpec,
      adhesiveThickness: brs.adhesiveThickness,
      fitClearance: brs.fitClearance,
      embedDepth: brs.embedDepth,
      bondAreaMm2: brs.bondAreaMm2,
      bridgeBondAreaMm2: brs.bridgeBondAreaMm2,
      clampBearingAreaMm2: brs.clampBearingAreaMm2,
      socketOperationId: brs.socketOperationId,
      registrationProfiles: brs.registrationProfiles,
      foot: brs.foot,
      panelIds: brs.panelIds,
      bondedPanelIds: brs.bondedPanelIds,
      hardware: brs.hardware,
      padClosure: brs.padClosure
    })].concat(badBridge.cores.slice(1)));
    rejects(() -> CastingMoldPlanner.validate(badBridge),
      "bridge cannot pass through a closed casting top",
      "Core support disagrees with opening");
    var deepSocket = CastingMoldPlanner.planSinglePocket(d);
    final ds0 = deepSocket.cores[0];
    final dss = ds0.support;
    deepSocket = withPlan(deepSocket, null, [withCoreSupport(ds0, {
      kind: dss.kind,
      assemblyByLayer: dss.assemblyByLayer,
      breakoutAfterLift: dss.breakoutAfterLift,
      adhesiveSpec: dss.adhesiveSpec,
      adhesiveThickness: dss.adhesiveThickness,
      fitClearance: dss.fitClearance,
      embedDepth: 18,
      bondAreaMm2: dss.bondAreaMm2,
      bridgeBondAreaMm2: dss.bridgeBondAreaMm2,
      clampBearingAreaMm2: dss.clampBearingAreaMm2,
      socketOperationId: dss.socketOperationId,
      registrationProfiles: dss.registrationProfiles,
      foot: dss.foot,
      panelIds: dss.panelIds,
      bondedPanelIds: dss.bondedPanelIds,
      hardware: dss.hardware,
      padClosure: dss.padClosure
    })].concat(deepSocket.cores.slice(1)));
    rejects(() -> CastingMoldPlanner.validate(deepSocket),
      "socket cannot consume bed stock",
      "Locating foot does not match support");
    p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document());
    final missingCore = p.cores[0];
    final nc = MoldCores.singleBox(missingCore.cavity, missingCore.id);
    final nf = MoldCores.singleBox(missingCore.foamEnvelope, missingCore.id);
    final narrowedCavity:materia.tooling.casting.CastingMoldPlan.MoldBox = {
      x: nc.x, y: nc.y, z: nc.z, width: nc.width - 2, depth: nc.depth, height: nc.height
    };
    final narrowedFoam:materia.tooling.casting.CastingMoldPlan.MoldBox = {
      x: nf.x, y: nf.y, z: nf.z, width: nf.width - 2, depth: nf.depth, height: nf.height
    };
    final missingLayers = missingCore.layers.copy();
    missingLayers[0] = CoreSupports.cutting(narrowedFoam, p.document.recipe.coreWireAxis);
    p = withPlan(p, null, [{
      id: missingCore.id,
      featureId: missingCore.featureId,
      cavity: materia.tooling.casting.MoldRegions.box(narrowedCavity),
      foamEnvelope: materia.tooling.casting.MoldRegions.box(narrowedFoam),
      layers: missingLayers,
      coveringThickness: missingCore.coveringThickness,
      support: missingCore.support
    }].concat(p.cores.slice(1)));
    rejects(() -> BoxMoldCad.review(p), "missing core geometry rejected");
    p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document());
    final south = p.panels.members.filter(m -> m.panel.id == "south")[0];
    final southPose:AssemblyFrame = AssemblyFrame(south.pose.x, south.pose.y - 0.5,
      south.pose.z, south.pose.qx, south.pose.qy, south.pose.qz, south.pose.qw);
    final fixedFrame = F.compose(F.inverse(p.panels.members[0].pose), southPose);
    p = withPlan(p, null, null, {
      id: p.panels.id,
      members: [for (m in p.panels.members)
        m.panel.id == "south" ? {panel: m.panel, pose: southPose, withdrawal: m.withdrawal} : m],
      joints: [for (j in p.panels.joints)
        j.movingId == "south" ? {
          id: j.id,
          kind: j.kind,
          fixedId: j.fixedId,
          movingId: j.movingId,
          fixedFrame: fixedFrame,
          movingFrame: j.movingFrame,
          clearance: j.clearance,
          closure: j.closure,
          liningAllowance: j.liningAllowance,
          machiningAllowance: j.machiningAllowance,
          fits: j.fits,
          seat: j.seat,
          pins: j.pins
        } : j]
    });
    rejects(() -> BoxMoldCad.review(p), "open wall seam rejected by solid coverage");
    final block = ToolingBlock(ComponentValues().setNumber("width", 20).setNumber("depth", 30).setNumber("height",
      40).setToken("material",
      "EPS tooling"));
    final native = block.geometry();
    check(Math.abs(native.volume() - 24000) < 1e-6, "core block CAD volume");
    native.close();
    println('BoxMoldTests: $assertions assertions passed');
  }
}
