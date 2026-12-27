import CabinetProcessProgram.CabinetProcessSample;
import CabinetProcessProgram.CabinetProcessValue;

typedef CabinetProcessReceipt = {
  unit:String, source:String, operation:String, generation:Int, startedAt:Float, finishedAt:Float,
  values:Array<CabinetProcessValue>, failed:Array<String>
};

/** Inspection, fixture release and electrical test process logic on the same
 * planning clock. Live geometry/ownership corroborates external process inputs.
 */
class CabinetProcessExecution {
  public final program:CabinetProcessProgram;
  final assembly:CabinetBackplateAssembly;
  final receipts:Array<CabinetProcessReceipt> = [];
  public function new(assembly:CabinetBackplateAssembly, program:CabinetProcessProgram) {
    if (assembly == null || program == null) throw "Process execution needs its live assembly and program";
    this.assembly = assembly;
    this.program = program;
  }
  /** Detached process results, including measured failures. They describe this
   * planning run and cannot qualify electrical behavior on hardware.
   */
  public function results():Array<CabinetProcessReceipt> return [for (r in receipts)
    {
      unit: r.unit,
      source: r.source,
      operation: r.operation,
      generation: r.generation,
      startedAt: r.startedAt,
      finishedAt: r.finishedAt,
      values: [for (v in r.values) {id: v.id, value: v.value}],
      failed: r.failed.copy()
    }];
  function retained(module:String):Void {
    var owner = assembly.owner;
    owner.requireSeatedModule("work/" + module);
    var missions = owner.assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Inspection needs its authored fastening mission";
    for (step in missions[0].steps) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
      if (job != null && job.clamped == "work/" + module && owner.cell.parent(job.screw) != job.frame)
        throw "Inspection needs every actual named screw attachment";
    }
  }
  public function execute(operation:String, sample:CabinetProcessSample):Void {
    var owner = assembly.owner, recipe = assembly.recipe;
    recipe.requireReady(operation);
    var result = program.evaluate(operation, sample, owner.cell.timeSeconds, recipe.run.generation);
    for (id in assembly.layout.product.modules) retained(id);
    // Plug access is a pre-closure operation. A closed cover intentionally
    // prevents access; final acceptance checks retained endpoints instead.
    if (operation != "accept-product") assembly.harnesses.requireInstalled();
    else for (c in assembly.layout.product.connections) {
      if (owner.cell.parent("work/" + c.harness) != "work/backplate") throw "Final test needs every retained harness";
      for (end in ["from", "to"]) {
        var named = end == "from" ? c.from : c.to;
        var actual = owner.worldPose("work/" + c.harness).compose(CabinetToolExchange.metric(assembly.layout.product
          .member(c.harness).component.connector(end).frame));
        var expected = owner.worldPose("work/" + named.part).compose(owner.metricConnector("work/" + named.part,
          named.connector));
        if (actual.translation().sub(expected.translation()).norm() > 0.0005
          || actual.rotation().angularDistance(expected.rotation()) > 0.02) {
          throw "Final test needs independently seated harness endpoints";
        }
      }
    }
    if (operation == "inspect-cabinet" || operation == "accept-product") retained("backplate");
    if (operation == "accept-product") retained("cover");
    if (operation == "release-fixture" && owner.cell.parent("work/backplate") != "fixture")
      throw "Fixture release needs its retained backplate";
    owner.planner.wait(result.seconds);
    receipts.push({
      unit: sample.unit,
      source: sample.source,
      operation: operation,
      generation: sample.generation,
      startedAt: sample.startedAt,
      finishedAt: owner.cell.timeSeconds,
      values: [for (v in sample.values) {id: v.id, value: v.value}],
      failed: result.failed.copy()
    });
    if (result.failed.length != 0) throw 'Cabinet process $operation failed: ${result.failed.join(", ")}';
    recipe.run.complete(operation, "planning", [for (check in recipe.run.recipe.operation(operation).checks) {
      checkId: check.id,
      passed: true
    }]);
    println('Completed $operation at ${owner.cell.timeSeconds} planning seconds.');
    _ = std.io.Stdio.stdout().flush();
  }
}
