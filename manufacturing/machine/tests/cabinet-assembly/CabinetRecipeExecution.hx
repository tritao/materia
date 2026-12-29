import CabinetControllerSequence.CabinetCompletedFastening;
import materia.machine.process.assembly.AssemblyRecipe;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import materia.machine.process.assembly.PlanningFasteningEvidence;
import materia.machine.process.assembly.PlanningFasteningEvidence.PlanningFasteningReceipt;
import materia.process.screwdriving.ScrewdrivingArtifact;

/** Recipe bookkeeping from the executed planning scene and shared driver.
 * Prepared fixture/supports and seated controller are explicit reference inputs.
 * This adapter cannot supply physical clamp/withdrawal qualification.
 */
class CabinetRecipeExecution {
  public final run:AssemblyRun;
  final receipts:Map<String, PlanningFasteningReceipt> = [];
  var receiptsGeneration = 0;
  public function new(final product:CabinetProduct, final owner:CabinetToolExchange) {
    final missions = owner.assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Planning recipe needs its authored mission";
    final recipe = product.recipe();
    final seen:Map<String, Bool> = [];
    for (step in missions[0].steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (job == null) throw "Planning recipe needs actual screw jobs";
      final screw = productId(job.screw);
      final member = productId(job.frame);
      final module = productId(job.clamped);
      if (seen.exists(screw)) throw "Planning recipe needs distinct fasteners";
      seen.set(screw, true);
      final checks = recipe.operation('fasten-$module').checks;
      var checkIndex = -1;
      for (i in 0...checks.length) {
        if (checks[i].subject == screw) {
          checkIndex = i;
          break;
        }
      }
      if (checkIndex < 0) throw "Executed fastening does not belong to its product operation";
      final check = checks[checkIndex];
      // Reference cycle budget, not supplier qualification. Every supplied
      // module/panel job is bound; recipe precedence gates its execution.
      checks[checkIndex] = {
        id: check.id,
        kind: check.kind,
        subject: check.subject,
        positionToleranceMm: check.positionToleranceMm,
        angleToleranceRad: check.angleToleranceRad,
        fasteningPolicy: check.fasteningPolicy,
        fasteningTorqueSource: check.fasteningTorqueSource,
        fasteningScope: check.fasteningScope,
        fasteningRetention: check.fasteningRetention,
        fasteningLeadInM: check.fasteningLeadInM,
        planningFastening: {
          fastening: job.fastening,
          member: member,
          program: materia.process.screwdriving.SceneScrewDefinition.copyProgram(job.program),
          maximumSeconds: 120
        }
      };
    }
    recipe.validate();
    run = AssemblyRun(recipe, "planning");
    if (owner.cell.parent("work/backplate") != "fixture")
      throw "Prepared backplate needs its executed fixture attachment";
    run.complete("fixture-backplate", "planning", [{checkId: "fixture-clamped", passed: true}]);
    for (id in product.modules) {
      for (i in 1...3) {
        if (owner.cell.parent('work/$id-support$i') != "work/backplate")
          throw "Prepared supports need their actual backplate owner";
      }
      run.complete('supports-$id', "planning", [for (i in 1...3) {checkId: '$id-support$i-secured', passed: true}]);
    }
    placed("controller");
  }
  static function productId(member:String):String {
    if (!(member).startsWith("work/")) throw "Cabinet recipe needs a product occurrence";
    return member.removePrefix("work/");
  }
  public function requireReady(operation:String):Void {
    if ([for (op in run.ready()) if (op.id == operation) op].length != 1)
      throw 'Cabinet recipe operation $operation is not ready';
  }
  public function requireJob(job:materia.process.screwdriving.SceneScrewDefinition.SceneScrew, generation:Int):Void {
    final module = productId(job.clamped);
    final screw = productId(job.screw);
    requireReady('fasten-$module');
    owner.requireSeatedModule(job.clamped);
    final check = [for (c in run.recipe.operation('fasten-$module').checks) if (c.subject == screw) c][0];
    if (check == null || check.planningFastening == null) throw "Executed job has no bound planning policy";
    final policy = check.planningFastening;
    if (generation != run.generation || policy.fastening != job.fastening || policy.member != productId(job.frame)
      || PlanningFasteningEvidence.programHash(policy.program) != PlanningFasteningEvidence.programHash(job.program)
      || owner.cell.parent(job.screw) != null) {
      throw "Planning job changed its bound program/member, generation or initial attachment";
    }
  }
  public function placed(id:String):Void {
    final operation = id == "backplate" ? "install-backplate" : 'place-$id';
    requireReady(operation);
    owner.requireSeatedModule('work/$id');
    final actual = owner.cell.pose('work/$id').compose(owner.metricConnector('work/$id', "mount"));
    final parent = (id == "backplate" || id == "cover") ? "work/enclosure" : "work/backplate";
    final target = owner.cell.pose(parent).compose(owner.metricConnector(parent, id));
    run.complete(operation, "planning", [{
      checkId: '$id-seated',
      passed: true,
      positionErrorMm: actual.translation().sub(target.translation()).norm() * 1000,
      angleErrorRad: actual.rotation().angularDistance(target.rotation())
    }]);
  }
  public function fastened(completion:CabinetCompletedFastening, generation:Int):Void {
    final job = completion.job;
    final module = productId(job.clamped);
    final screw = productId(job.screw);
    requireReady('fasten-$module');
    owner.requireSeatedModule(job.clamped);
    if (generation != run.generation) throw "Fastening completion belongs to a stale recipe generation";
    if (receiptsGeneration != generation) {
      receipts.clear();
      receiptsGeneration = generation;
    }
    if (owner.cell.parent(job.screw) != job.frame) throw "Process result needs the executed named screw attachment";
    final receipt:PlanningFasteningReceipt = {
      fastener: screw,
      programSha256: PlanningFasteningEvidence.programHash(job.program),
      result: completion.result,
      startedAt: completion.startedAt,
      finishedAt: completion.finishedAt,
      socketReleased: completion.socketReleased,
      attachedTo: productId(job.frame),
      generation: generation
    };
    final operation = run.recipe.operation('fasten-$module');
    final check = [for (c in operation.checks) if (c.subject == screw) c][0];
    if (check == null || check.planningFastening == null
      || receipts.exists(screw)) {
      throw "Missing or repeated planning fastening policy";
    }
    PlanningFasteningEvidence.validate(screw, check.planningFastening, receipt, run.generation);
    receipts.set(screw, PlanningFasteningEvidence.copy(receipt));
    for (item in operation.checks) {
      if (!receipts.exists(item.subject)) return;
    }
    run.complete(operation.id, "planning", [for (item in operation.checks)
      {checkId: item.id, passed: true, planningFastening: receipts.get(item.subject)}]);
  }
  /** Retained route and both actual mating frames, after the operator process.
   * This is planning connection evidence, not continuity or latch-force data.
   */
  public function connected(id:String, generation:Int):Void {
    requireReady('connect-$id');
    if (generation != run.generation) throw "Harness result belongs to a stale recipe generation";
    final c = CabinetHarnessPlan(product).connection(id);
    final member = "work/" + c.harness;
    if (owner.cell.parent(member) != "work/backplate")
      throw "Harness completion needs the retained backplate attachment";
    var position = 0.0;
    var angle = 0.0;
    for (end in ["from", "to"]) {
      final named = end == "from" ? c.from : c.to;
      owner.requireSeatedModule("work/" + named.part);
      final actual = owner.worldPose(member)
        .compose(CabinetToolExchange.metric(product.member(c.harness).component.connector(end).frame));
      final expected = owner.worldPose("work/" + named.part)
        .compose(CabinetToolExchange.metric(product.member(named.part).component.connector(named.connector).frame));
      position = Math.max(position, actual.translation().sub(expected.translation()).norm());
      angle = Math.max(angle, actual.rotation().angularDistance(expected.rotation()));
    }
    if (!Math.isFinite(position) || !Math.isFinite(angle) || position > 0.0005 || angle > 0.02)
      throw "Retained harness endpoint poses exceed their reference window";
    run.complete('connect-$id', "planning", [{
      checkId: id + "-connected",
      passed: true,
      positionErrorMm: position * 1000,
      angleErrorRad: angle
    }]);
  }
}
