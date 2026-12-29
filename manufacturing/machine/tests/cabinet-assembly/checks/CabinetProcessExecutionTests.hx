import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Isolated process-stage input: declared seated modules and shared-model
 * retained screws, followed by actual harness process execution. No pickup or
 * continuous module-assembly qualification is claimed here.
 */
class CabinetProcessExecutionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:() -> Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Invalid acceptance stage must refuse");
  }
  public static function main():Void {
    final product = CabinetProduct();
    final assets = CabinetToolExchange.prepare(CabinetScrewdrivingCell.scene(false, true, product.modules, false, true),
      CabinetToolSet.backplateTools());
    final assembly = CabinetBackplateAssembly(assets);
    final owner = assembly.owner;
    final program = CabinetProcessProgram(product, "reference-process-unit");
    final process = CabinetProcessExecution(assembly, program);
    defer assembly.dispose();
    var clock = owner.cell.timeSeconds;
    refuses(() -> process.execute("test-backplate", program.reference("test-backplate", clock, 0)));
    check(owner.cell.timeSeconds == clock, "Premature electrical testing must preserve the clock");
    HarnessExecutionTests.prepare(assembly);
    owner.moveTool(Transform3.from(Vec3(-0.25, -0.15, 0.5), Quat(1, 0, 0, 0)));
    assembly.installHarnesses(assembly.harnesses.plan.referenceKit);
    clock = owner.cell.timeSeconds;
    process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 0));
    final badBase = program.reference("test-backplate", owner.cell.timeSeconds, 0);
    final bad:CabinetProcessProgram.CabinetProcessSample = {
      unit: badBase.unit,
      source: badBase.source,
      clock: badBase.clock,
      operation: badBase.operation,
      generation: badBase.generation,
      startedAt: badBase.startedAt,
      seconds: badBase.seconds,
      values: [for (value in badBase.values) value.id == "continuity/power-controller" ? {id: value.id,
        value: 4} : value]
    };
    clock = owner.cell.timeSeconds;
    refuses(() -> process.execute("test-backplate", bad));
    check(owner.cell.timeSeconds == clock + 10 && !assembly.recipe.run.completed().contains("test-backplate"),
      "Failed continuity consumes the modeled test and leaves electrical acceptance pending");
    refuses(() -> process.execute("release-fixture",
      program.reference("release-fixture", owner.cell.timeSeconds, 0)));
    clock = owner.cell.timeSeconds;
    refuses(() -> process.execute("test-backplate", bad));
    check(owner.cell.timeSeconds == clock, "Replay of a previous process window must refuse before consuming time");
    process.execute("test-backplate", program.reference("test-backplate", owner.cell.timeSeconds, 0));
    final clampedBase = program.reference("release-fixture", owner.cell.timeSeconds, 0);
    final clampedValues = clampedBase.values.copy();
    clampedValues[0] = {id: clampedValues[0].id, value: 0};
    final clamped:CabinetProcessProgram.CabinetProcessSample = {
      unit: clampedBase.unit,
      source: clampedBase.source,
      clock: clampedBase.clock,
      operation: clampedBase.operation,
      generation: clampedBase.generation,
      startedAt: clampedBase.startedAt,
      seconds: clampedBase.seconds,
      values: clampedValues
    };
    clock = owner.cell.timeSeconds;
    refuses(() -> process.execute("release-fixture", clamped));
    check(owner.cell.timeSeconds == clock + 0.5 && owner.cell.parent("work/backplate") == "fixture"
      && !assembly.recipe.run.completed().contains("release-fixture"),
      "Uncleared clamps must preserve fixture ownership and block release");
    process.execute("release-fixture", program.reference("release-fixture", owner.cell.timeSeconds, 0));
    final connection = product.connections[2];
    assembly.harnesses.remove(connection.id);
    check(assembly.recipe.run.generation == 1 && !assembly.recipe.run.completed().contains("test-backplate")
      && !assembly.recipe.run.completed().contains("release-fixture"),
      "Connection rework must revoke testing and release");
    assembly.harnesses.install(connection.id, assembly.harnesses.plan.referenceKit(connection.id));
    clock = owner.cell.timeSeconds;
    refuses(() -> process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 0)));
    check(owner.cell.timeSeconds == clock, "Stale generation must not complete renewed inspection");
    final missions = assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    final job = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(missions[0].steps[0]), missions[0].steps);
    if (job == null) throw "Missing retained fixture screw";
    final retained = owner.worldPose(job.screw);
    owner.cell.detach(job.screw);
    refuses(() -> process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 1)));
    check(owner.cell.timeSeconds == clock,
      "Nominal process feedback cannot hide a missing canonical screw attachment");
    owner.cell.attach(job.screw, job.frame, Transform3.identity(),
      owner.worldPose(job.frame).inverse().compose(retained), 0.00005, 0.0001);
    owner.planner.observationsChanged();
    process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 1));
    process.execute("test-backplate", program.reference("test-backplate", owner.cell.timeSeconds, 1));
    final results = process.results();
    final failed = results.filter(r -> r.failed.length > 0);
    check(failed.length == 2 && failed[0].failed[0] == "continuity/power-controller"
      && failed[1].failed[0] == "clamps-clear",
      "Process results must retain the numerical failure channels and consumed clock windows");
    check(!results.any(r -> r.unit != "reference-process-unit"),
      "Every result must retain its bound unit identity");
    final r0 = results[0];
    final r0Values = r0.values.copy();
    r0Values[0] = {id: r0Values[0].id, value: 0};
    results[0] = {
      unit: "mutated-unit",
      source: r0.source,
      operation: r0.operation,
      generation: r0.generation,
      startedAt: r0.startedAt,
      finishedAt: r0.finishedAt,
      values: r0Values,
      failed: r0.failed
    };
    check(process.results()[0].values[0].value == 1 && process.results()[0].unit == "reference-process-unit",
      "Editing an exported result must not change the accepted process record");
    check(owner.cell.timeSeconds == owner.planner.timeSeconds && !assembly.recipe.run.finished(),
      "Recovered bench acceptance must use the same clock and leave closure incomplete");
    println("Cabinet process execution: precedence, timed continuity/clamp failures, stale replay/generation, retained geometry and rework acceptance passed.");
  }
}
