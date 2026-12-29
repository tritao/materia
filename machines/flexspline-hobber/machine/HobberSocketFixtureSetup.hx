import hobber.HobberSkeleton;
import materia.machine.component.ComponentValues;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingPatterns;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingRecipe;
import materia.tooling.casting.InsertFixturePlanner;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;
import materia.tooling.casting.InsertFixturePlanner.InsertPlateOptions;

/** Declared coupon/setup choices. The library derives the carrier from this source. */
class HobberSocketFixtureSetup {
  public static function document(skeleton:HobberSkeleton, panelThicknessDelta:Float = 0.0,
      recipeRevision:Int = 1):ToolingDocument {
    final placements:Array<CastInsertPlacement> = [for (i in 0...2) {
      id: "socket" + i, purpose: materia.casting.InsertSpec.InsertRole.TrayClampMount,
      part: skeleton.traySocket(),
      pose: F.translation(i == 0 ? -80 : 80, 0, 30), openings: [CastingPatterns.face("body.z-max")]
    }];
    final foundation = MineralFoundation(ComponentValues().setNumber("width", 400).setNumber("depth",
      240).setNumber("height", 70),
      placements);
    final input = FoundationToolingAdapter.snapshot(foundation, "socket-coupon", 1);
    final baseStock = materia.tooling.panel.PanelJoints.stock(18);
    final stock:materia.tooling.panel.PanelStockSpec = {
      materialSpec: "melamine-faced particleboard; supplier and sealing qualification pending",
      nominalThickness: baseStock.nominalThickness,
      measuredThickness: baseStock.measuredThickness + panelThicknessDelta,
      thicknessVariation: 0.1,
      width: baseStock.width,
      height: baseStock.height,
      coatedFace: baseStock.coatedFace,
      allowedRotations: baseStock.allowedRotations,
      directionConstraint: baseStock.directionConstraint
    };
    final formerStocks = [stock];
    if (stock.measuredThickness < 25) {
      final thickerBase = ToolingCodec.stockSnapshot(materia.project.CanonicalJson.toJsonValue(stock));
      final thicker:materia.tooling.panel.PanelStockSpec = {
        materialSpec: thickerBase.materialSpec,
        nominalThickness: 25,
        measuredThickness: 25,
        thicknessVariation: thickerBase.thicknessVariation,
        width: thickerBase.width,
        height: thickerBase.height,
        coatedFace: thickerBase.coatedFace,
        allowedRotations: thickerBase.allowedRotations,
        directionConstraint: thickerBase.directionConstraint
      };
      formerStocks.push(thicker);
    }
    return {
      input: input,
      setup: {
        id: "mouths-on-carrier",
        revision: 1,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        fillHeightMm: 106,
        freeboardMm: 0,
        sourceToMold: F.fromRotationMatrix(250, 170, 106, [1, 0, 0, 0, -1, 0, 0, 0, -1])
      },
      recipe: {
        id: "socket-coupon-study",
        revision: recipeRevision,
        former: {
          pocketScrew: {
            diameterMm: 4,
            lengthMm: 30,
            jigAngleDegrees: 15,
            edgeDistanceMm: 20,
            maximumPitchMm: 100
          },
          stocks: formerStocks,
          finishingStockMm: 0.5,
          toleranceMm: 0.1,
          cutters: [
            {id: "former-straight-6", tipDiameterMm: 6, taperDegrees: 0, fluteLengthMm: 30, stickOutMm: 35},
            {
              id: "former-taper-3deg-6",
              tipDiameterMm: 6,
              taperDegrees: 3,
              fluteLengthMm: 30,
              stickOutMm: 35
            }
          ]
        },
        featureRules: materia.tooling.casting.CastingStrategies.standardRules(),
        panel: stock,
        core: {
          materialSpec: "no EPS in this coupon",
          width: 1000,
          depth: 500,
          height: 100,
          densityKgM3: null,
          compressionStrengthPa: null,
          compressionStrainFraction: null,
          maximumTemperatureC: null,
          evidence: []
        },
        jointClearance: 0.3,
        jointLiningAllowance: 0,
        jointMachiningAllowance: 0.05,
        hardware: {
          plugDepth: 5,
          plugMaterial: "steel",
          sealMargin: 0.5,
          sealMaterial: "mouth seal/release selection pending",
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
          fixturePinDiameter: 6,
          fixturePinEmbed: 3,
          fixtureReceiver: materia.tooling.ToolingRecipe.FixtureReceiver.IndependentDatums,
          fixturePinSpacing: 80,
          fixtureSlotToolDiameter: 6
        },
        coreWireAxis: Y,
        adhesiveLineThickness: 0.2,
        mixDensityKgM3: 2400,
        steelDensityKgM3: 7850,
        handlingLoadFactor: 1.5,
        linerThickness: 0,
        routerDiameter: 6,
        minimumLigament: 6,
        resinSpec: "binder selection pending",
        releaseSystem: materia.tooling.ReleaseSystem.ReleaseSystems.unresolved(2,
          5,
          1,
          materia.tooling.ReleaseSystem.EPSCoveringKind.Tape),
        adhesiveSpec: "no EPS adhesive in coupon",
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
  }

  public static function options(document:ToolingDocument, lengths:Array<Float>):InsertPlateOptions {
    final hole = document.input.inserts[0].holes[0];
    if (hole.thread == null) throw "Socket coupon requires its declared source thread";
    final thread = hole.thread;
    return {
      id: "socket-fixture",
      insertIds: [for (insert in document.input.inserts) insert.id],
      contactZ: 36,
      edgeMargin: 50,
      locatorEndInset: 80,
      locatorSideInset: 20,
      screwStock: [{
        thread: thread,
        lengths: lengths,
        threadedLength: materia.machine.standard.SocketHeadCapScrew.catalog().get(thread.designation).threadLength,
        washerThickness: materia.machine.standard.FlatWasher.metric(thread.designation).thickness,
        driverDiameter: 14,
        driverToolDiameter: 6
      }]
    };
  }

  public static function plan(skeleton:HobberSkeleton):InsertPlatePlan {
    final source = document(skeleton);
    return InsertFixturePlanner.plate(source, options(source, [25, 30, 35]));
  }
}
