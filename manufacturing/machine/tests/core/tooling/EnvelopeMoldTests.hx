import materia.assembly.AssemblyFrames as F;
import materia.machine.component.ComponentValues;
import materia.machine.structural.MineralFoundation;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.ToolingVolume;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlanner;

/** The shell bounds size stock; exact source body and filler regions size resin. */
@:access(materia.tooling.casting.CastingMoldPlanner) class EnvelopeMoldTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function options():CastingMoldOptions return {
    replicationJigs: [],
    foundationJointProcesses: [],
    precision: [],
    compaction: {
      method: Undeclared,
      bedInterfaceReference: null,
      frequencyHz: null,
      amplitudeMm: null,
      durationSeconds: null,
      evidence: []
    },
    serviceOrientation: F.identity(),
    overlapRule: ReservedThenPriority,
    liftingEvidence: []
  };

  static function fixture():Void {
    final values = ComponentValues().setNumber("width", 100).setNumber("depth", 80).setNumber("height", 120);
    values.setNumber("cornerChamfer", 12);
    final foundation = MineralFoundation(values, []);
    final baseDoc = SinglePocketSetup.document();
    final snapshot = materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation, "chamfered-shell", 1);
    final s = baseDoc.setup;
    final document:materia.tooling.ToolingDocument = {
      input: snapshot,
      setup: {
        id: s.id,
        revision: s.revision,
        sourceFingerprint: ToolingCodec.inputFingerprint(snapshot),
        sourceToMold: F.identity(),
        fillHeightMm: 120,
        freeboardMm: s.freeboardMm
      },
      recipe: baseDoc.recipe
    };
    final boxes = materia.tooling.casting.CastingSourceRegions.derive(document);
    check(boxes.regions == null && boxes.validation.count(row -> row.status == "unsupported"
      && row.affectedIds.contains(document.input.id)) == 1,
      "Box-only consumers retain an explicit source-envelope Unsupported result");
    final plan = CastingMoldCad.plan(document, options());
    check(plan.formers.length == 4, "Each envelope complement island is an independent former");
    check(plan.document.input.envelope.length == document.input.envelope.length,
      "Shell planning preserves source envelope pieces");
    check(plan.validation.count(row -> row.rule == "tooling.feature.box-geometry" && row.status == "pass") == 1,
      "Native regions qualify envelope tooling without claiming box-only source support");
    final source = foundation.body.geometry();
    final resin = CastingMoldCad.reconstructed(plan);
    final missing = source.subtractAll([resin]);
    final excess = resin.subtractAll([source]);
    check(missing.volume() + excess.volume() < 1e-5, "Shell and exact fillers reproduce actual foundation CAD");
    missing.close();
    excess.close();
    check(Math.abs(plan.handling.castingMassKg - source.volume() * document.recipe.mixDensityKgM3 * 1e-9) < 1e-7,
      "Handling uses actual envelope mass rather than shell bounds");
    check(source.volume() < CastingMoldPlanner.volume(plan.cavity),
      "Fixture distinguishes actual resin from shell bounding stock");
    source.close();
    resin.close();
    for (former in plan.formers) {
      final shape = ToolingVolume.geometryOf(former.volume);
      check(shape.solidCount() == 1, "Each filler is one physical connected body");
      shape.close();
    }
    final drawings = materia.machine.tooling.ToolingSectionReview.build(plan);
    check(drawings.records.length == plan.formers.length
      && !drawings.validation.any(row -> row.status != "pass"),
      "Every exact envelope filler has line/arc section drawing evidence");
    final review = CastingMoldCad.review(plan);
    check(review.symmetricDifferenceMm3 < 1e-5, "Full review proves exact envelope reconstruction");
    for (name in ["reconstruction", "coverage", "assembly-graph", "demolding-graph"]) {
      check(review.validation.count(row -> row.rule == "tooling.cad." + name && row.status == "pass") == 1,
        "Envelope mold retains native " + name + " proof");
    }
    check(review.demolding.removalOrder.length > plan.formers.length,
      "Complete graph contains walls, fillers and cured casting");
    plan.formers.pop();
    var message = "";
    try CastingMoldCad.review(plan) catch (error:Exception) message = '$error';
    check(message.contains("Casting reconstruction differs by"),
      "Missing envelope filler fails exact reconstruction: " + message);
  }

  public static function main():Void {
    fixture();
    println('EnvelopeMoldTests: $assertions assertions passed');
  }
}
