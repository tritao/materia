import materia.assembly.AssemblyFrames as F;
import materia.machine.structural.MineralFoundation;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingRecipe.CoreWireAxis;
import materia.tooling.ToolingRecipe.FixtureReceiver;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingStrategies.WithdrawalAxis;
import materia.tooling.casting.CastingToolingInput;

enum HobberMoldCasting:String {
  Plinth = "plinth";
  Column = "column";
}

/** Hobber geometry and orientation only; workshop choices are shared. */
class HobberMoldSetup {
  public static function document(foundation:MineralFoundation,
      casting:HobberMoldCasting = HobberMoldCasting.Plinth):ToolingDocument {
    final sourceId = "hobber-" + casting.rawValue;
    final input = FoundationToolingAdapter.snapshot(foundation, sourceId, 1);
    final column = casting == HobberMoldCasting.Column;
    final height = foundation.body.parameterNumber("height");
    final depth = foundation.body.parameterNumber("depth");
    // The rail faces lie on source +Y in the column; the underside core openings run along
    // mold Y in that orientation rather than along the plinth's mold Z.
    final serviceOpeningAxis:Null<WithdrawalAxis> = column ? WithdrawalAxis.Y : null;
    final recipe = CastingShopRecipe.tooling(
      sourceId + "-panel-eps-review",
      // Pour mounting faces toward the bed: the existing source threads are
      // reached through dry datum posts, rather than submerged cross-carriers.
      coreWireAxis: CoreWireAxis.Z,
      // The catalogue sockets have a small circular sealing land, qualified in
      // the existing hobber socket fixture coupon rather than a mill plate land.
      sealMarginMm: 0.5,
      // The small catalogue sockets use the bed as their shared source-thread
      // carrier. Raised faces still receive the normal separate datum supports.
      fixtureReceiver: FixtureReceiver.PanelWhenCoplanar,
      serviceOpeningAxis:
    );
    return {
      input: input,
      recipe: recipe,
      setup: {
        id: column ? "column-rail-faces-down" : "plinth-mounting-faces-down",
        revision: 1,
        sourceFingerprint: ToolingCodec.inputFingerprint(input),
        fillHeightMm: column ? depth : height,
        freeboardMm: 0,
        sourceToMold: column ? F.fromRotationMatrix(0,
          0,
          depth / 2,
          [1, 0, 0, 0, 0, 1, 0, -1, 0]) : F.fromRotationMatrix(0, 0, height, [
            1,
            0,
            0,
            0,
            -1,
            0,
            0,
            0,
            -1
          ])
      }
    };
  }

  public static function options(input:CastingToolingInput):CastingMoldOptions return {
    foundationJointProcesses: [],
    replicationJigs: [],
    precision: [for (insert in input.inserts) {
      insertId: insert.id, jigReference: null,
      masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null,
      evidence: []
    }],
    compaction: CastingShopRecipe.compaction(),
    serviceOrientation: F.identity(),
    overlapRule: ReservedThenPriority,
    liftingEvidence: []
  };
}
