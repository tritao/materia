import SinglePocketSetup;
import materia.machine.testing.SupplierCadAvailability;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.casting.CastingPatterns;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingEnums.ToolingLengthUnit;
import materia.tooling.ToolingEnums.CoatedFace;
import materia.tooling.ToolingEnums.StockDirection;
import materia.casting.InsertSpec.InsertRole;
import materia.casting.InsertSpec.InsertFinish;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.casting.CastingSetup.CoreStrategy;

/** Rebuild source CAD from neutral snapshots, without teaching ManufacturingKit about CAD. */
class FoundationToolingTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) <= 1e-5, '$label: $a vs $b');

  static function rejectsCavity(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function curvedCastingCavities():Void {
    function withFeature(base:materia.casting.CastingFeature,
        ?solid:materia.casting.CastingFeature.CastingGeometrySolid,
        ?pose:AssemblyFrame,
        ?openings:Array<materia.casting.CastingFeature.CastingOpening>):materia.casting.CastingFeature return {
          id: base.id,
          kind: base.kind,
          geometry: {
            solid: solid ?? base.geometry.solid,
            pose: pose ?? base.geometry.pose
          },
          openings: openings ?? base.openings,
          draft: base.draft,
          cornerRadius: base.cornerRadius,
          owner: base.owner,
          adjustable: base.adjustable
        };
    var feature = withFeature(CastingPatterns.box("round-port",
      materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
      [CastingPatterns.face("body.z-max")],
      1,
      1,
      1, {
        z: 80
      }),
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Cylinder(8, 40)));
    final values = ComponentValues().setNumber("width", 100).setNumber("depth", 80).setNumber("height", 100);
    var companions:Array<materia.casting.CastingFeature> = [];
    function source():materia.machine.structural.MineralCasting return materia.machine
      .structural.MineralCasting(values.copy()
      .setToken("features",
      CastingPatterns.encode(companions.concat([feature]))));
    final casting = source();
    final shape = casting.geometry();
    {
      defer shape.close();
      near(shape.volume(),
        100 * 80 * 100 - Math.PI * 4 * 4 * 20,
        "cylindrical cut is intersected with the body exactly");
    }
    check(casting.collisionHullQualification.status
      == materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus.Unsupported,
      "round cavity never receives a box collision hull");
    feature = withFeature(feature, null, null,
      [CastingPatterns.face("body.z-max"), CastingPatterns.face("body.z-min")]);
    rejectsCavity(() -> {
      final p = source().geometry();
      p.close();
    }, "Unreached declared opening: round-port body.z-min");
    feature = withFeature(feature, null, null, []);
    rejectsCavity(() -> {
      final p = source().geometry();
      p.close();
    }, "Undeclared casting breakout: round-port body.z-max");
    final fp = feature.geometry.pose;
    feature = withFeature(feature, null,
      AssemblyFrame(fp.x, fp.y, 110, fp.qx, fp.qy, fp.qz, fp.qw),
      [CastingPatterns.face("body.z-max")]);
    rejectsCavity(() -> {
      final p = source().geometry();
      p.close();
    }, "Casting feature does not reach body: round-port");
    feature = withFeature(feature, null,
      AssemblyFrame(fp.x, fp.y, 80, fp.qx, fp.qy, fp.qz, fp.qw),
      [CastingPatterns.feature("passage")]);
    companions = [CastingPatterns.box("passage",
      materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
      [CastingPatterns.face("body.z-max")],
      20,
      20,
      60, {
        z: 40
      })];
    final viaPassage = source().geometry();
    {
      defer viaPassage.close();
      near(viaPassage.volume(),
        100 * 80 * 100 - 20 * 20 * 60,
        "round port may open through a declared existing cavity");
    }
    final cp = companions[0].geometry.pose;
    companions[0] = withFeature(companions[0], null,
      AssemblyFrame(30, cp.y, cp.z, cp.qx, cp.qy, cp.qz, cp.qw));
    rejectsCavity(() -> {
      final p = source().geometry();
      p.close();
    }, "Unreached declared feature opening: round-port passage");
    companions = [];

  }

  static function roundFoundation():Void {
    final insert = CastInsert(ComponentValues().setToken("role", InsertRole.ThreadedAnchor).setToken("body",
      materia.casting.InsertSpec.InsertBodyCodec
      .encode(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Cylinder(8,
      40)))));
    final foundation = MineralFoundation(ComponentValues().setNumber("width", 100).setNumber("depth",
      80).setNumber("height", 100),
      [{
        id: "round",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: insert,
        pose: F.translation(0, 0, 60),
        openings: [CastingPatterns.face("body.z-max")]
      }]);
    final input = FoundationToolingAdapter.snapshot(foundation, "round-foundation", 1);
    check(switch materia.casting.InsertSpec.InsertBodyCodec.mouth(input.inserts[0].body) {
      case Cylinder(diameter, height):
        diameter == 8 && height == 40;
      default:
        false;
    }, "adapter preserves a source round insert without rectangular dimensions");
    check(!materia.machine.structural.FoundationIntegrity.check(foundation).hasErrors(),
      "round insert participates in foundation plane checks");
    final shape = foundation.body.geometry();
    {
      defer shape.close();
      near(shape.volume(),
        100 * 80 * 100 - Math.PI * 4 * 4 * 40,
        "foundation recess uses the exact source cylinder");
    }
    final support = materia.tooling.casting.CastingBoxSupport.check(input, "round-box-support");
    check(support.length == 1 && support[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
      && support[0].affectedIds[0] == "insert-round",
      "box consumers report the actual non-box source feature");
  }

  static function sourcedSocket():Void {
    final socket = materia.machine.structural.FixingSockets.pfeiferStudy({
      outsideDiameter: 8,
      reliefDiameter: 6.2,
      tailWidth: 11,
      tailThickness: 2.2,
      tailWave: 1.4,
      tailBlend: 0.5
    },
      0.5);
    final type = socket.componentType();
    check(type != null && type.id == CastInsert.recipeType().id,
      "purchased socket uses the shared insert component family");
    check(socket.materialId == "stainless-sheet"
      && socket.insertMaterial().grade == materia.casting.InsertMaterial.Stainless14571,
      "socket preserves its declared stainless grade rather than becoming C45");
    final spec = socket.insertSpec();
    final hole = spec.holes[0];
    check(hole.extent == Blind
      && hole.depth == 25 && hole.threadDepth == 6 && hole.relief != null && hole.relief.diameter == 6.2,
      "catalogue thread and study clearance bore remain distinct");
    check(hole.limits.policyId == materia.machine.structural.FixingSockets.POLICY
      && hole.limits.threaded != null && hole.limits.threaded.minEngagement == 6,
      "catalogue engagement uses its explicit product policy");
    check(switch spec.origin {
      case Catalogue(product):
        product.geometryBasis == materia.casting.InsertOrigin.InsertGeometryBasis.NominalStudy;
      default:
        false;
    }, "unverified product geometry is declared in source provenance");
    final solid = socket.geometry();
    {
      defer solid.close();
      check(solid.valid() && solid.solidCount() == 1, "nominal purchased socket remains one valid steel solid");
      final cap = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(6.2 / 2,
        40 - 25 - hole.limits.minBack,
        40 - 25));
      defer cap.close();
      final missing = cap.subtractAll([solid]);
      defer missing.close();
      near(missing.volume(),
        0, "closed socket end satisfies its declared geometric cap budget");
    }
    final rebuilt = cast(CastInsert.recipeType().create(socket.values()), CastInsert);
    check(CastInsert.recipeType().key(rebuilt.values()) == CastInsert.recipeType().key(socket.values()),
      "socket roundtrips through the shared component recipe");
    final foundation = MineralFoundation(ComponentValues().setNumber("width", 100).setNumber("depth",
      80).setNumber("height", 100),
      [{
        id: "socket",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: socket,
        pose: F.translation(0, 0, 60),
        openings: [CastingPatterns.face("body.z-max")]
      }]);
    final input = FoundationToolingAdapter.snapshot(foundation, "socket-source", 1);
    final qualification = materia.tooling.casting.InsertQualifications.check(input.inserts);
    check(ToolingCodec.canonical(input.inserts[0].origin)
      == ToolingCodec.canonical(spec.origin),
      "adapter preserves catalogue geometry provenance exactly");
    final geometryChecks = qualification.filter(record -> record.rule == "tooling.insert.geometry.socket");
    check(geometryChecks.length == 1
      && geometryChecks[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending,
      "nominal product geometry survives the adapter and blocks readiness");
    final capacityChecks = qualification.filter(record -> record.rule == "tooling.insert.anchorage.socket.capacity");
    check(capacityChecks.length == 1
      && capacityChecks[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending,
      "catalogue retention capacity remains independently pending");
    final sourceToMold = F.fromRotationMatrix(0, 0, 100, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final selected = materia.tooling.casting.InsertFixturePlanner.select(input.inserts[0].holes[0],
      F.compose(sourceToMold, input.inserts[0].pose),
      F.compose(F.compose(sourceToMold, input.inserts[0].pose),
      F.translation(0, 0, materia.casting.InsertSpec.InsertBodyCodec.height(input.inserts[0].body))),
      SinglePocketSetup.document().recipe.hardware);
    check(selected != null && selected.engagement == 6 && selected.clearanceDiameter == 6.6 && selected.plug == null,
      "shared source-hole selection fixes the socket through a clearance hole without a resin-side plug");
    final baseDoc = SinglePocketSetup.document();
    final bs = baseDoc.setup;
    final br = baseDoc.recipe;
    final bh = br.hardware;
    // Explicit nominal mouth land study: this is not physical seal evidence.
    final document:ToolingDocument = {
      input: input,
      setup: {
        id: bs.id,
        revision: bs.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        sourceToMold: sourceToMold,
        fillHeightMm: bs.fillHeightMm,
        freeboardMm: bs.freeboardMm
      },
      recipe: {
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
          fixtureReceiver: bh.fixtureReceiver,
          plugDepth: bh.plugDepth,
          plugMaterial: bh.plugMaterial,
          sealMargin: 0.5,
          sealMaterial: bh.sealMaterial,
          minimumBridgeWidth: bh.minimumBridgeWidth,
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
      }
    };
    final plate = materia.tooling.casting.InsertFixturePlanner.plate(document,
      {
        id: "socket-carrier",
        insertIds: ["socket"],
        contactZ: 0,
        edgeMargin: 50,
        locatorEndInset: 40,
        locatorSideInset: 20,
        screwStock: [{
          thread: hole.thread ?? throw Exception("Missing thread"),
          lengths: [25, 30, 35],
          threadedLength: materia.machine.standard.SocketHeadCapScrew
            .catalog().get(materia.machine.structural.InsertHoles.threadSpec(hole.thread
            ?? throw Exception("Missing thread")).designation).threadLength,
          washerThickness: 1.6,
          driverDiameter: 14,
          driverToolDiameter: 6
        }]
      });
    check(plate.sites.length == 1 && plate.sites[0].screwLength == 30 && plate.masks.length == 0,
      "shared plate uses the catalogue source hole and no mask on its fixing screw");
    check(plate.validation.count(row -> row.rule == "tooling.insert.geometry.socket") == 1,
      "shared plate retains nominal supplier exterior qualification");
    final carrier = materia.machine.tooling.InsertFixtureCad.assembly(plate, true);
    check(carrier.validate().length == 0, "shared insert carrier has a complete assembly reference frame");
    final copiedCarrier = materia.machine.assembly.MachineAssembly.decode(carrier.encode(),
      materia.machine.tooling.ToolingComponents.registry());
    check(copiedCarrier.components().length == carrier.components().length,
      "shared carrier source and hardware recipes roundtrip");
    final fixtureReview = materia.machine.tooling.InsertFixtureCad.check(plate);
    check(fixtureReview.removal.removalOrder.length == carrier.components().length - 2
      && fixtureReview.releaseBeforeTranslation.contains(plate.sites[0].id),
      "shared carrier checks its complete tooling graph against stationary socket and casting after thread release");
    final detached = materia.machine.tooling.ToolingSourceCasting.fromInput(input).geometry();
    {
      defer detached.close();
      final sourceBody = foundation.body.geometry();
      defer sourceBody.close();
      final missing = sourceBody.subtract(detached);
      final added = detached.subtract(sourceBody);
      defer {
        missing.close();
        added.close();
      }
      near(missing.volume() + added.volume(),
        0,
        "detached neutral casting exactly reconstructs source socket cavities");
    }
    final removal = materia.machine.tooling.PanelKit.check(plate.assembly);
    check(removal.removalOrder.length == 2, "carrier plate removal order derives from exact native blocking checks");
    rejectsCavity(() -> materia.machine.design.ThreadedHolePolicy
      .resolve(materia.machine.standard.FastenerThreads.coarse(6).mating(),
      materia.casting.InsertMaterial.Stainless14571),
      "C45 threaded hole policy requires C45 stock");
  }

  static function insertBodyGeometry():Void {
    final box = materia.machine.structural.CastingSolids.part(materia.casting.CastingSolid.Box(20, 30, 40));
    final cylinder = materia.machine.structural.CastingSolids.part(materia.casting.CastingSolid.Cylinder(8, 40));
    defer {
      box.close();
      cylinder.close();
    }
    near(box.volume(), 20 * 30 * 40, "neutral box body CAD volume");
    near(cylinder.volume(), Math.PI * 4 * 4 * 40, "neutral cylinder body CAD volume");
    final corner = materia.machine.component.PartRecordings.evaluate(b -> b.translate(b.block(1, 1, 10), 3.5, 3.5, 10));
    defer corner.close();
    final common = Part(cylinder.shape.common(corner.shape));
    defer common.close();
    near(common.volume(), 0, "cylindrical insert does not fill bounding-box corners");
  }

  static function relievedHoleGeometry():Void {
    final pattern = materia.machine.structural.InsertHoles.tappedBlind(materia.machine.structural.InsertHoles
      .metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating()),
      40);
    final baseHoles = materia.machine.structural.InsertHoles.records(pattern);
    final h0 = baseHoles[0];
    final threaded = h0.limits.threaded;
    if (threaded == null) throw "Missing threaded limits";
    final hole:materia.casting.InsertHole = {
      id: h0.id,
      frame: h0.frame,
      diameter: h0.diameter,
      depth: 25,
      extent: h0.extent,
      thread: h0.thread,
      tapDrill: h0.tapDrill,
      threadDepth: 6,
      clearanceDiameter: h0.clearanceDiameter,
      counterbore: h0.counterbore,
      relief: {diameter: 6.2, start: 6},
      limits: {
        policyId: h0.limits.policyId,
        threaded: {minEngagement: 6, minTipGap: threaded.minTipGap},
        minBack: h0.limits.minBack,
        minWall: h0.limits.minWall,
        minClearance: h0.limits.minClearance,
        overrides: h0.limits.overrides.concat([{name: "minEngagement", value: 6}])
      }
    };
    final holes = [hole].concat(baseHoles.slice(1));
    final insert = CastInsert(CastInsert.boxValues(30, 30, 40).setToken("role",
      InsertRole.GenericMount).setToken("holes",
      materia.machine.structural.InsertHoles.fromNeutral(holes)));
    final part = insert.geometry();
    {
      defer part.close();
      near(part.volume(),
        30 * 30 * 40 - Math.PI * (2.5 * 2.5 * 6 + 3.1 * 3.1 * 19),
        "source hole CAD distinguishes thread bore from enlarged relief");
      final analytic = materia.casting.InsertHoleGeometry.massProperties(30, 30, 40, holes);
      near(analytic.volume, part.volume(), "relieved insert mass geometry agrees with CAD");
      near(analytic.center.z, part.massProperties().centerOfMass.z, "relieved insert centroid agrees with CAD");
    }
    final copied = insert.insertSpec().holes[0];
    check(copied.threadDepth == 6 && copied.relief != null && copied.relief.start == 6 && copied.relief.diameter == 6.2,
      "authoritative design interfaces preserve the relieved thread geometry");
    final diagnostics = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.blindFastener(diagnostics, "relieved test thread", {
      length: 30,
      grip: 20,
      threadDepth: 6,
      cylindricalDrillDepth: 25,
      drillTip: 0,
      thickness: 40,
      minEngagement: 6,
      minTipGap: 1,
      minBack: 1.5,
      reliefStart: 6
    });
    check(!diagnostics.hasErrors(), "screw may extend beyond short thread into a declared relief");
    final tooLittleThread = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.blindFastener(tooLittleThread, "relieved test thread", {
      length: 30,
      grip: 20,
      threadDepth: 6,
      cylindricalDrillDepth: 25,
      drillTip: 0,
      thickness: 40,
      minEngagement: 7,
      minTipGap: 1,
      minBack: 1.5,
      reliefStart: 6
    });
    check(tooLittleThread.hasErrors(), "clearance bore is never counted as usable thread");
    final bottomed = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.blindFastener(bottomed, "relieved test thread", {
      length: 45,
      grip: 20,
      threadDepth: 6,
      cylindricalDrillDepth: 25,
      drillTip: 0,
      thickness: 40,
      minEngagement: 6,
      minTipGap: 1,
      minBack: 1.5,
      reliefStart: 6
    });
    check(bottomed.hasErrors(), "relieved thread still rejects a screw at the blind bottom");
  }

  static function formedSocketGeometry():Void {
    final neutral = materia.casting.InsertSpec.InsertBody.CrimpedSocket(materia.casting.CastingSolid.Cylinder(8, 25),
      {length: 15, width: 11, thickness: 2.2, wave: 1.4, blend: 0.5});
    final exterior = materia.machine.structural.InsertBodies.part(neutral);
    final folder = materia.machine.catalog.RepositoryRoot.path("manufacturing/machine/tests/tooling/fixtures/socket");
    final reference =
      materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(folder + "/reference.json").unwrap());
    final result = std.process.Command("gzip").args(["-dc", folder + "/nominal-crimped-exterior.step.gz"])
      .output().unwrap();
    final text = result.stdoutText();
    check(result.succeeded() && reference.int("version") == 1
      && std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex() == reference.string("stepSha256")
      && std.bytes.Bytes.ofString(text).length == reference.number("stepBytes"),
      "frozen nominal exterior fingerprint");
    var moved:Part;
    try moved = Part(materia.cad.Shape.importStepText(text)) catch (error:Exception) {
      exterior.close();
      throw error;
    }

    defer {
      moved.close();
      exterior.close();
    }
    final missing = moved.subtractAll([exterior]);
    {
      defer missing.close();
      near(missing.volume(), 0, "neutral socket exterior has no missing crimp geometry");
    }
    final excess = exterior.subtractAll([moved]);
    defer excess.close();
    near(excess.volume(), 0, "neutral socket exterior has no added bounding cylinder");
  }

  static function rebuild(input:CastingToolingInput):Part // Exercise the production neutral reader, including embedded anchor
    // displacement; cavity-only reconstruction omits part of the source.
    return materia.machine.tooling.ToolingSourceCasting.fromInput(input).geometry();

  static function equivalent(foundation:MineralFoundation, label:String):CastingToolingInput {
    var input = FoundationToolingAdapter.snapshot(foundation, label, 1);
    // Exercise the complete public JSON boundary, including source/setup binding.
    final stock:materia.tooling.panel.PanelStockSpec = {
      materialSpec: "test board",
      nominalThickness: 18,
      measuredThickness: 18,
      thicknessVariation: 0,
      width: 2440,
      height: 1220,
      coatedFace: CoatedFace.Both,
      allowedRotations: [0, 90],
      directionConstraint: StockDirection.Free
    };
    final formerStocks = [stock];
    if (stock.measuredThickness < 25) {
      final bt = ToolingCodec.stockSnapshot(materia.project.CanonicalJson.toJsonValue(stock));
      final thicker:materia.tooling.panel.PanelStockSpec = {
        materialSpec: bt.materialSpec,
        nominalThickness: 25,
        measuredThickness: 25,
        thicknessVariation: bt.thicknessVariation,
        width: bt.width,
        height: bt.height,
        coatedFace: bt.coatedFace,
        allowedRotations: bt.allowedRotations,
        directionConstraint: bt.directionConstraint
      };
      formerStocks.push(thicker);
    }
    final document:ToolingDocument = {
      input: input,
      setup: {
        id: "test-setup",
        revision: 1,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        fillHeightMm: 100,
        freeboardMm: 0,
        sourceToMold: F.identity()
      },
      recipe: {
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
        id: "test-only-recipe",
        revision: 1,
        panel: stock,
        core: {
          materialSpec: "test EPS",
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
          minimumBridgeWidth: 80,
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
        resinSpec: "unselected",
        releaseSystem: materia.tooling.ReleaseSystem.ReleaseSystems.unresolved(2,
          5,
          1,
          materia.tooling.ReleaseSystem.EPSCoveringKind.Tape),
        adhesiveSpec: "unselected",
        processEvidence: [],
        designReview: {
          minimumCornerRadiusMm: null,
          minimumInsertCoverMm: null,
          minimumInsertEdgeMm: null,
          minimumFixingAccessMm: null,
          minimumLiftingPoints: null,
          removalClearanceMm: null
        }
      }
    };
    input = ToolingCodec.decode(ToolingCodec.encode(document)).input;
    final original = foundation.body.asCastGeometry();
    final reconstructed = rebuild(input);
    {
      defer {
        original.close();
        reconstructed.close();
      }
      check(reconstructed.valid(), '$label rebuilt shape is valid');
      near(original.volume(), reconstructed.volume(), '$label volume');
      final missing = original.subtractAll([reconstructed]);
      {
        defer missing.close();
        near(missing.volume(), 0, '$label no missing material');
      }
      final excess = reconstructed.subtractAll([original]);
      defer excess.close();
      near(excess.volume(), 0, '$label no excess material');
    }
    check(input.inserts.length == foundation.insertLocations().length, '$label insert count');
    check(input.features.count(f -> f.kind == "insert-recess") == input.inserts.length,
      '$label insert recesses classified separately');
    return input;
  }

  static function declareFixtureOpenings(values:ComponentValues,
      declarations:Map<String, Array<String>>):ComponentValues {
    final features = [for (feature in CastingPatterns.decode(values.token("features"))) {
      if (!declarations.exists(feature.id)) throw "Fixture needs explicit opening declarations: " + feature.id;
      {
        id: feature.id,
        kind: feature.kind,
        geometry: feature.geometry,
        openings: [for (id in declarations.get(feature.id)) CastingPatterns.face(id)],
        draft: feature.draft,
        cornerRadius: feature.cornerRadius,
        owner: feature.owner,
        adjustable: feature.adjustable
      };
    }];
    return values.copy().setToken("features", CastingPatterns.encode(features));
  }
  public static function main():Void {
    FoundationRelationshipTests.run();
    FoundationContextTests.run();
    InsertStageTests.run();
    ToolingFastenerFitTests.run();
    ReplicationContactTests.run();
    FoundationJointDesignTests.run();
    InsertAnchorTests.run();
    ProposalReplanTests.run();
    if (std.process.Environment.arguments().contains("socket-carrier")) {
      sourcedSocket();
      println('SocketCarrierChecks: $assertions assertions passed');
      return;
    }
    curvedCastingCavities();
    roundFoundation();
    sourcedSocket();
    insertBodyGeometry();
    relievedHoleGeometry();
    formedSocketGeometry();
    final values = ComponentValues().setNumber("width",
      240).setNumber("depth", 200).setNumber("height", 180).setToken("features",
      CastingPatterns.encode([
        CastingPatterns.box("underside",
          materia.casting.CastingFeature.CastingFeatureKind.Lightening,
          [CastingPatterns.face("body.z-min")],
          100,
          80,
          61, {
            z: -1
          }),
        CastingPatterns.box("side-opening",
          materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening,
          [CastingPatterns.face("body.x-min")],
          30,
          60,
          40, {
            x: -110,
            z: 90
          })
      ]));
    final seat = CastInsert(CastInsert.boxValues(40, 30, 20).setToken("role", "generic-mount").setToken("holes",
      materia.machine.structural.InsertHoles.through(8, 20)));
    final specification = seat.insertSpec();
    check(switch materia.casting.InsertSpec.InsertBodyCodec.mouth(specification.body) {
      case Box(w, d, h):
        w == 40 && d == 30 && h == 20;
      default:
        false;
    }, "source insert publishes its exact neutral exterior");
    check(specification.holes.length == 1 && specification.holes[0].diameter == 8,
      "source insert publishes the authoritative interface holes");
    final placements:Array<CastInsertPlacement> = [
      {
        id: "topSeat",
        purpose: materia.casting.InsertSpec.InsertRole.GuideSeat,
        part: seat,
        openings: [CastingPatterns.face("body.z-max")],
        pose: F.translation(80, 0, 170)
      },
      {
        id: "sideSeat",
        purpose: materia.casting.InsertSpec.InsertRole.GuideSeat,
        openings: [CastingPatterns.face("body.y-min")],
        part: seat,
        pose: F.fromRotationMatrix(0, -90, 80, [1, 0, 0, 0, 0, -1, 0, 1, 0])
      }
    ];
    final foundation = MineralFoundation(values, placements);
    var input = equivalent(foundation, "box-foundation");
    check(input.features.length == 4, "ordinary voids and insert recesses all retained");
    check(input.features.filter(f -> f.id == "underside")[0].geometry.pose.z == -1, "external cut extension retained");
    final side = input.inserts.filter(i -> i.id == "sideSeat")[0];
    check(side.holes[0].diameter == 8 && side.positionTolerance == 0.01, "bore and precision tolerance retained");
    final normal = F.transformVector(side.pose, 0, 0, 1);
    near(normal.y, -1, "side insert mounting normal retained");
    final before = ToolingCodec.inputFingerprint(input);
    final e0 = input.envelope[0];
    final ep0 = e0.profile[0];
    final f0 = input.features[0];
    final f0p = f0.geometry.pose;
    final i0 = input.inserts[0];
    final i0p = i0.pose;
    input = {
      id: input.id,
      revision: input.revision,
      lengthUnit: input.lengthUnit,
      datumScheme: input.datumScheme,
      interfaceContext: input.interfaceContext,
      interfaces: input.interfaces,
      envelope: [{
        id: e0.id,
        profile: [{x: -999.0, y: ep0.y}].concat(e0.profile.slice(1)),
        height: e0.height,
        pose: e0.pose
      }].concat(input.envelope.slice(1)),
      features: [{
        id: f0.id,
        kind: f0.kind,
        geometry: {
          solid: f0.geometry.solid,
          pose: AssemblyFrame(-999.0, f0p.y, f0p.z, f0p.qx, f0p.qy, f0p.qz, f0p.qw)
        },
        openings: f0.openings,
        draft: f0.draft,
        cornerRadius: f0.cornerRadius,
        owner: f0.owner,
        adjustable: f0.adjustable
      }].concat(input.features.slice(1)),
      postCureInserts: input.postCureInserts,
      inserts: [{
        id: i0.id,
        body: materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(999, 30, 20)),
        holes: i0.holes,
        origin: i0.origin,
        anchorage: i0.anchorage,
        interfaces: i0.interfaces,
        material: i0.material,
        pose: AssemblyFrame(i0p.x, i0p.y, -999.0, i0p.qx, i0p.qy, i0p.qz, i0p.qw),
        role: i0.role,
        label: i0.label,
        positionTolerance: i0.positionTolerance,
        finish: i0.finish
      }].concat(input.inserts.slice(1)),
      liftingPoints: input.liftingPoints
    };
    check(ToolingCodec.inputFingerprint(FoundationToolingAdapter.snapshot(foundation, "box-foundation", 1)) == before,
      "mutating exported nested data cannot mutate source components");
    final second = FoundationToolingAdapter.snapshot(foundation, "box-foundation", 2);
    check(ToolingCodec.inputFingerprint(second) != before, "source revision participates in fingerprint");
    equivalent(MineralFoundation(values, placements, "sideSeat"), "side-root-foundation");

    final chamfered = values.copy();
    chamfered.setNumber("cornerChamfer", 12);
    final chamferedInput = equivalent(MineralFoundation(declareFixtureOpenings(chamfered, [
      "underside" => ["body.z-min"],
      "side-opening" => ["body.x-min"]
    ]),
      placements),
      "chamfered-foundation");
    check(chamferedInput.envelope[0].profile.length == 8, "chamfer represented by actual profile");

    final hasHobberCad = SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"],
      "FoundationToolingTests (hobber foundations)");
    if (hasHobberCad) {
      // Existing independent machine family exercises the same adapter unchanged.
      final hobberBed = FoundationToolingAdapter.snapshot(hobber.MineralCastBed(hobber.HobberSkeleton.reference()),
        "typed-hobber", 1);
      check(hobberBed.inserts.filter(i -> i.id == "tablePlate")[0].role
        == materia.casting.InsertSpec.InsertRole.TableMount,
        "hobber table plate role explicit");
      check(!hobberBed.inserts.any(i -> i.id == "columnPlate"),
        "moving-column hobber has no static bed column plate");
      for (id in ["railLeft", "railRight"]) {
        final seats = hobberBed.inserts.filter(i -> i.id == id);
        check(seats.length == 1, "hobber bed declares column carriage guide " + id);
        check(seats[0].role == materia.casting.InsertSpec.InsertRole.GuideSeat, "column carriage guide role explicit");
      }
      final skeleton = hobber.HobberSkeleton.reference();
      final column = FoundationToolingAdapter.snapshot(hobber.MineralCastColumn(skeleton), "typed-hobber-column", 1);
      final pads = [for (pad in skeleton.columnSolePads()) pad.id];
      final sole = column.inserts.filter(i -> pads.contains(i.id));
      check(pads.length > 0 && sole.length == pads.length, "hobber moving column declares each carriage sole pad");
      check(!sole.any(i -> i.role != materia.casting.InsertSpec.InsertRole.ColumnMount),
        "hobber carriage sole pads are column mounts");
    }
    var missingRole = false;
    try CastInsert() catch (error:Exception) missingRole = '$error'.contains("Missing component parameter");
    check(missingRole, "CastInsert requires an explicit role with no guide-seat fallback");
    final requiredSchema = CastInsert.parameters().filter(v -> v.name == "role")[0];
    check((switch (requiredSchema.defaultValue) {
      case materia.machine.component.ComponentValue.Unset: true;
      default: false;
    }), "role choice has no default value");
    var rejectedRole = false;
    try CastInsert(ComponentValues().setToken("role", "unknown role")) catch (_:Exception) rejectedRole = true;
    check(rejectedRole, "unknown source roles fail at the typed source parameter");
    if (hasHobberCad) {
      equivalent(hobber.MineralCastBed(hobber.HobberSkeleton.reference()), "hobber-bed");
      equivalent(hobber.MineralCastColumn(hobber.HobberSkeleton.reference()), "hobber-column");
    }
    final finished = CastInsert(ComponentValues().setToken("role", "generic-mount").setToken("finish",
      "replicated-after-casting"));
    final finishFoundation = MineralFoundation(values,
      [{
        id: "finished",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: finished,
        openings: [
          CastingPatterns.face("body.z-min"),
          CastingPatterns.face("body.y-min"),
          CastingPatterns.face("body.y-max")
        ],
        pose: F.identity()
      }]);
    check(FoundationToolingAdapter.snapshot(finishFoundation,
      "finish-contract", 1).inserts[0].finish == materia.casting.InsertSpec.InsertFinish.ReplicatedAfterCasting,
      "typed source finishing route survives adapter");
    println('FoundationToolingTests: $assertions assertions passed');
    PanelNativeTests.run();
    BoxMoldTests.run();
    ProcessNativeTests.run();
  }
}
