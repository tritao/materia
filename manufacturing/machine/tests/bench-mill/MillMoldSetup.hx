import materia.assembly.AssemblyFrames as F;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.panel.PanelJoints;

enum abstract MillMoldCasting(String) {
  var Base = "base";
  var Column = "column";
}

/** Tooling uses the complete frame instantiated by the mechanical preview. */
class MillMoldSetup {

  public static function input(frame:BenchMillFrame,
      casting:MillMoldCasting = MillMoldCasting.Base):CastingToolingInput {
    if (casting == MillMoldCasting.Column) {
      final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(frame,
        "column/casting", [for (insert in frame.column.insertLocations()) {
          id: insert.id, member: "column/" + insert.id
        }]);
      return FoundationToolingAdapter.snapshot(frame.column, "bench-mill-column", 1, context);
    }
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(frame,
      "base/casting", [for (insert in frame.base.insertLocations()) {
        id: insert.id, member: "base/" + insert.id
      }]);
    return FoundationToolingAdapter.snapshot(frame.base, "bench-mill-base", 1, context);
  }

  public static function document(frame:BenchMillFrame,
      thickness:Float = CastingShopRecipe.BOARD_THICKNESS_MM,
      casting:MillMoldCasting = MillMoldCasting.Base):ToolingDocument {
    if (casting == MillMoldCasting.Column) {
      final baseDocument = document(frame, thickness, MillMoldCasting.Base);
      final source = input(frame, MillMoldCasting.Column);
      final depth = frame.layout.columnDepth;
      final baseRecipe = baseDocument.recipe;
      return {
        input: source,
        setup: {
          id: "column-front-on-bed",
          revision: 1,
          sourceFingerprint: ToolingCodec.inputFingerprint(source),
          fillHeightMm: depth,
          freeboardMm: 0,
          sourceToMold: F.fromRotationMatrix(0, 0, depth / 2, [0, 0, 1, 1, 0, 0, 0, 1, 0])
        },
        recipe: {
          former: baseRecipe.former,
          featureRules: [for (rule in baseRecipe.featureRules) rule.kind
            == materia.casting.CastingFeature.CastingFeatureKind.ServiceOpening ? {
              kind: rule.kind,
              opening: rule.opening,
              strategy: rule.strategy,
              priority: rule.priority,
              preferredAxis: materia.tooling.casting.CastingStrategies.WithdrawalAxis.Y,
              useEPSAboveBoardThickness: rule.useEPSAboveBoardThickness
            } : rule],
          designReview: baseRecipe.designReview,
          id: "mill-column-panel-eps-review",
          revision: baseRecipe.revision,
          panel: baseRecipe.panel,
          core: baseRecipe.core,
          jointClearance: baseRecipe.jointClearance,
          jointLiningAllowance: baseRecipe.jointLiningAllowance,
          jointMachiningAllowance: baseRecipe.jointMachiningAllowance,
          hardware: baseRecipe.hardware,
          coreWireAxis: materia.tooling.ToolingRecipe.CoreWireAxis.Z,
          adhesiveLineThickness: baseRecipe.adhesiveLineThickness,
          mixDensityKgM3: baseRecipe.mixDensityKgM3,
          steelDensityKgM3: baseRecipe.steelDensityKgM3,
          handlingLoadFactor: baseRecipe.handlingLoadFactor,
          linerThickness: baseRecipe.linerThickness,
          routerDiameter: baseRecipe.routerDiameter,
          minimumLigament: baseRecipe.minimumLigament,
          resinSpec: baseRecipe.resinSpec,
          releaseSystem: baseRecipe.releaseSystem,
          adhesiveSpec: baseRecipe.adhesiveSpec,
          processEvidence: baseRecipe.processEvidence
        }
      };
    }
    final input = input(frame);
    final height = frame.layout.railPlane;
    final recipe = CastingShopRecipe.tooling("mill-base-panel-eps-review", thickness);
    return {
      input: input,
      setup: {
        id: "base-inverted",
        revision: 1,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        fillHeightMm: height,
        freeboardMm: 0,
        sourceToMold: F.fromRotationMatrix(0, 0, height, [1, 0, 0, 0, -1, 0, 0, 0, -1])
      },
      recipe: recipe
    };
  }

  public static function options(frame:BenchMillFrame,
      casting:MillMoldCasting = MillMoldCasting.Base):CastingMoldOptions {
    final input = input(frame, casting);
    return {
      replicationJigs: [],
      foundationJointProcesses: [],
      precision: [for (i in input.inserts) {
        insertId: i.id, jigReference: null,
        masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null, evidence: []
      }],
      compaction: CastingShopRecipe.compaction(),
      serviceOrientation: materia.assembly.AssemblyFrames.identity(),
      overlapRule: ReservedThenPriority,
      liftingEvidence: []
    };
  }
}
