package materia.machine.tooling;

import materia.machine.structural.MineralFoundation;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingEnums.ToolingLengthUnit;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;

/** Detached copy of source design records and the authoritative hole facet. */
class FoundationToolingAdapter {
  public static function snapshot(foundation:MineralFoundation,
      id:String,
      revision:Int,
      ?context:materia.casting.CastingInterfaceContext):CastingToolingInput {
    foundation.body.finishedCavities();
    final expected:Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors> = [];
    for (row in foundation.insertLocations()) {
      final spec = row.part.insertSpec();
      if (spec.anchorage is Bolted(_, _)) {
        expected.push({owner: row.id, pose: row.pose, spec: spec});
      }
    }
    if (ToolingCodec.canonical(materia.casting.InsertAnchorage.EmbeddedAnchors.records(expected))
      != ToolingCodec.canonical(materia.casting.InsertAnchorage.EmbeddedAnchors.records(foundation.body
      .embeddedAnchors()))) {
      throw "Foundation embedded anchor occupancy differs from source inserts";
    }
    return ToolingCodec.copyInput({
      id: id,
      revision: revision,
      lengthUnit: ToolingLengthUnit.Millimetres,
      datumScheme: foundation.body.foundationDatumScheme(),
      liftingPoints: foundation.liftingPoints(),
      interfaceContext: context,
      interfaces: foundation.body.precisionRequirements(),
      envelope: foundation.body.castingEnvelope(),
      features: foundation.body.castingFeatures(),
      postCureInserts: [for (row in foundation.postCureLocations()) {
        insert: insert(row), bond: foundation.body.postCureBonds().filter(bond -> bond.insertId == row.id)[0]
      }],
      inserts: [for (row in foundation.insertLocations()) insert({
        id: row.id,
        purpose: row.purpose,
        part: row.part,
        pose: row.pose
      })]
    });
  }

  static function insert(row:materia.machine
    .structural.MineralFoundation.PostCureInsertPlacement):CastingToolingInsert {
    if (row.part.buildStage() != materia.casting.InsertStages.InsertStage.Service)
      throw "Foundation design requires a service-stage insert: " + row.id;
    final source = row.part.insertSpec();
    return {
      id: row.id,
      body: source.body,
      material: row.part.insertMaterial(),
      holes: source.holes,
      origin: source.origin,
      anchorage: source.anchorage,
      interfaces: source.interfaces,
      pose: row.pose,
      role: materia.casting.InsertSpec.InsertRoles.read(row.part.parameterToken("role")),
      label: row.part.parameterToken("label"),
      positionTolerance: row.part.parameterNumber("positionTolerance"),
      finish: materia.casting.InsertSpec.InsertFinishes.read(row.part.parameterToken("finish"))
    };
  }

  /** Source-bound level-1 casting checks enter the same design Diagnostics.
   * Capture context independently from the owning assembly, not the document.
   * Standalone foundations can omit it.
   */
  public static function castingReview(foundation:MineralFoundation,
      document:materia.tooling.ToolingDocument,
      ?context:materia.casting.CastingInterfaceContext):{
        diagnostics:materia.machine.assembly.Diagnostics,
        metrics:materia.tooling.process.CastabilityAnalysis.CastingDesignMetrics,
        validation:Array<materia.tooling.ToolingValidation>,
        proposals:Array<materia.tooling.process.CastabilityAnalysis.CastabilityProposal>,
        failures:Int,
        pending:Int,
        unsupported:Int
      } {
    final input = snapshot(foundation, document.input.id, document.input.revision, context);
    if (ToolingCodec.inputFingerprint(input) != ToolingCodec.inputFingerprint(document.input))
      throw "Foundation casting review source differs from document";
    final review = materia.tooling.process.CastabilityAnalysis.sourceReview(document);
    final validation = review.validation.concat(InsertAnchorReview.review(input));
    if (foundation.body.collisionHullQualification.status
      == Unsupported) {
      validation.push(materia.tooling.process.FillAnalysis.check("casting.collision-hull.unsupported." + input.id,
        [input.id],
        materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
        foundation.body.collisionHullQualification.describe(),
        []));
    }
    return {
      metrics: review.metrics,
      diagnostics: ToolingDiagnostics.fromValidation(validation),
      validation: validation,
      proposals: review.proposals,
      failures: validation.count(v -> v.status == "fail"),
      pending: validation.count(v -> v.status == "pending"),
      unsupported: validation.count(v -> v.status == "unsupported")
    };
  }
}
