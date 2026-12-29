import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingPatterns;
import materia.casting.InsertSpec.InsertFinish;
import materia.casting.InsertSpec.InsertRole;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus as Status;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.DesignChangeKind;
import materia.tooling.process.CastabilityAnalysis;
import materia.tooling.process.CastabilityAnalysis.CastabilityAction;

/** Explicit source authoring accepts a review location; no automatic insert edit. */
class ProposalReplanTests {
  static var assertions = 0;
  static inline final INSERT_HEIGHT = 20.0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function foundation(placements:Array<CastInsertPlacement>):MineralFoundation return MineralFoundation(ComponentValues()
    .setNumber("width",
    240).setNumber("depth",
    180).setNumber("height",
    100), placements, null, null, [for (row in placements) {
      id: row.id, insertId: row.id, holeId: "fixing"
    }]);

  static function document(source:MineralFoundation, revision:Int):ToolingDocument {
    final base = SinglePocketSetup.document();
    final snapshot = FoundationToolingAdapter.snapshot(source, "proposal-lifting-fixture", revision);
    final bs = base.setup;
    final br = base.recipe;
    final bd = br.designReview;
    final result:ToolingDocument = {
      input: snapshot,
      setup: {
        id: bs.id,
        revision: revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(snapshot),
        sourceToMold: bs.sourceToMold,
        fillHeightMm: bs.fillHeightMm,
        freeboardMm: bs.freeboardMm
      },
      recipe: {
        former: br.former,
        featureRules: br.featureRules,
        designReview: {
          minimumCornerRadiusMm: bd.minimumCornerRadiusMm,
          minimumInsertCoverMm: bd.minimumInsertCoverMm,
          minimumInsertEdgeMm: bd.minimumInsertEdgeMm,
          minimumFixingAccessMm: bd.minimumFixingAccessMm,
          minimumLiftingPoints: 4,
          removalClearanceMm: bd.removalClearanceMm
        },
        id: br.id,
        revision: br.revision,
        panel: br.panel,
        core: br.core,
        jointClearance: br.jointClearance,
        jointLiningAllowance: br.jointLiningAllowance,
        jointMachiningAllowance: br.jointMachiningAllowance,
        hardware: br.hardware,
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
    return ToolingCodec.copy(result);
  }

  static function options(source:ToolingDocument):CastingMoldOptions {
    final base = RegionCorePlannerTests.options(source);
    return {
      foundationJointProcesses: base.foundationJointProcesses,
      replicationJigs: base.replicationJigs,
      precision: [for (insert in source.input.inserts) {
        insertId: insert.id, jigReference: null,
        masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null, evidence: []
      }],
      compaction: base.compaction,
      serviceOrientation: F.identity(),
      overlapRule: base.overlapRule,
      liftingEvidence: base.liftingEvidence
    };
  }

  public static function main():Void run();
  public static function run():Void {
    final initial = document(foundation([]), 1);
    final before = ToolingCodec.canonical(initial);
    final first = CastingMoldCad.plan(initial, options(initial));
    check(first.handling.requiresFlip, "the fixture genuinely requires source lifting connections");
    check(first.changeRequests.count(row -> row.kind == DesignChangeKind.LiftingPoints) == 1,
      "the unmodified casting has a lifting design request");
    final candidates = CastabilityAnalysis.sourceReview(initial).proposals.filter(row -> row.action
      == CastabilityAction.DeclareLiftingPoint);
    check(candidates.length == 4, "the accepted locations come from the actual CoM-based proposal");
    final placements:Array<CastInsertPlacement> = [];
    final sourceFromMold = F.inverse(initial.setup.sourceToMold);
    for (index in 0...candidates.length) {
      final candidate = candidates[index];
      final point = candidate.point;
      if (point == null) throw "Missing lifting proposal location";
      final position = F.transformPoint(sourceFromMold, point.x, point.y, point.z);
      final thread = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating());
      final values = CastInsert.precastHoles(CastInsert.boxValues(40, 40, INSERT_HEIGHT),
        InsertHoles.tappedBlind(thread, INSERT_HEIGHT));
      values.setToken("role", InsertRole.LiftingMount).setToken("finish", InsertFinish.AsSupplied).setToken("label",
        "accepted lifting connection");
      final insert = CastInsert(values);
      placements.push({
        id: "lift-" + index,
        purpose: InsertRole.LiftingMount,
        part: insert,
        pose: F.translation(position.x, position.y, position.z - INSERT_HEIGHT),
        openings: [CastingPatterns.face("body.z-max")]
      });
      final returned = F.transformPoint(initial.setup.sourceToMold, position.x, position.y, position.z);
      check(Math.abs(returned.x - point.x) + Math.abs(returned.y - point.y) + Math.abs(returned.z - point.z) < 1e-7,
        "source authoring preserves the proposed mounting point through the setup frame");
      final holes = materia.machine.design.DesignInterfaces.of(insert);
      check(holes != null && holes.holes.length == 1,
        "each accepted connection declares a real policy-derived source HoleInterface");
    }
    final accepted = document(foundation(placements), initial.input.revision + 1);
    check(accepted.input.liftingPoints.length == candidates.length,
      "Accepted authoring declares each source insert/thread lifting attachment");
    check(accepted.input.revision == 2 && accepted.setup.revision == 2,
      "accepted source authoring creates a new casting and setup revision");
    check(ToolingCodec.inputFingerprint(accepted.input) != ToolingCodec.inputFingerprint(initial.input),
      "new lifting geometry changes the source fingerprint");
    final revised = CastingMoldCad.plan(accepted, options(accepted));
    check(!revised.changeRequests.any(row -> row.kind == DesignChangeKind.LiftingPoints),
      "accepting the actual proposed lifting locations clears the request on replan");
    check(revised.fixtures.length == 4 && revised.fixtures.count(row -> row.fixings.length > 0) == 4,
      "all proposed source threads have actual mold fixing plans");
    check(revised.validation.count(row -> row.rule == "tooling.handling.flip" && row.status == Status.Pending)
      == 1,
      "source acceptance never qualifies equipment capacity or the flip procedure");
    final review = CastingMoldCad.review(revised);
    check(review.symmetricDifferenceMm3 < 1e-5, "the revised mold reconstructs the source casting");
    for (name in ["coverage", "assembly-graph", "demolding-graph"]) {
      check(review.validation.count(row -> row.rule == "tooling.cad." + name && row.status == Status.Pass) == 1,
        "the accepted source revision passes complete " + name);
    }
    final removed = document(foundation(placements.slice(0, 3)), accepted.input.revision + 1);
    final missing = CastingMoldCad.plan(removed, options(removed));
    check(missing.changeRequests.count(row -> row.kind == DesignChangeKind.LiftingPoints) == 1,
      "removing an accepted lifting connection restores the design request");
    check(ToolingCodec.canonical(initial) == before,
      "review and explicit acceptance leave the original revision intact");
    println("ProposalReplanTests: " + assertions + " assertions passed");
  }
}
