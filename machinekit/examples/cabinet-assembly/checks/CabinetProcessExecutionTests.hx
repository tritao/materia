import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Isolated process-stage input: declared seated modules and shared-model
 * retained screws, followed by actual harness process execution. No pickup or
 * continuous module-assembly qualification is claimed here.
 */
class CabinetProcessExecutionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:Void->Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Invalid acceptance stage must refuse");
  }
  public static function main():Void {
    var product = new CabinetProduct(),
      assets = CabinetToolExchange.prepare(CabinetScrewdrivingCell.scene(false, true, product.modules, false, true),
        CabinetToolSet.backplateTools());
    var assembly = new CabinetBackplateAssembly(assets), owner = assembly.owner;
    var program = new CabinetProcessProgram(product, "reference-process-unit"),
      process = new CabinetProcessExecution(assembly, program);
    try {
      var clock = owner.cell.timeSeconds;
      refuses(() -> process.execute("test-backplate", program.reference("test-backplate", clock, 0)));
      check(owner.cell.timeSeconds == clock, "Premature electrical testing must preserve the clock");
      HarnessExecutionTests.prepare(assembly);
      owner.moveTool(Transform3.from(new Vec3(-0.25, -0.15, 0.5), new Quat(1, 0, 0, 0)));
      assembly.installHarnesses(assembly.harnesses.plan.referenceKit);
      clock = owner.cell.timeSeconds;
      process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 0));
      var bad = program.reference("test-backplate", owner.cell.timeSeconds, 0);
      for (value in bad.values) if (value.id == "continuity/power-controller") value.value = 4;
      clock = owner.cell.timeSeconds;
      refuses(() -> process.execute("test-backplate", bad));
      check(owner.cell.timeSeconds == clock + 10 && assembly.recipe.run.completed().indexOf("test-backplate") < 0,
        "Failed continuity consumes the modeled test and leaves electrical acceptance pending");
      refuses(() -> process.execute("release-fixture",
        program.reference("release-fixture", owner.cell.timeSeconds, 0)));
      clock = owner.cell.timeSeconds;
      refuses(() -> process.execute("test-backplate", bad));
      check(owner.cell.timeSeconds == clock, "Replay of a previous process window must refuse before consuming time");
      process.execute("test-backplate", program.reference("test-backplate", owner.cell.timeSeconds, 0));
      var clamped = program.reference("release-fixture", owner.cell.timeSeconds, 0);
      clamped.values[0].value = 0;
      clock = owner.cell.timeSeconds;
      refuses(() -> process.execute("release-fixture", clamped));
      check(owner.cell.timeSeconds == clock + 0.5 && owner.cell.parent("work/backplate") == "fixture"
        && assembly.recipe.run.completed().indexOf("release-fixture") < 0,
        "Uncleared clamps must preserve fixture ownership and block release");
      process.execute("release-fixture", program.reference("release-fixture", owner.cell.timeSeconds, 0));
      var connection = product.connections[2];
      assembly.harnesses.remove(connection.id);
      check(assembly.recipe.run.generation == 1 && assembly.recipe.run.completed().indexOf("test-backplate") < 0
        && assembly.recipe.run.completed().indexOf("release-fixture") < 0,
        "Connection rework must revoke testing and release");
      assembly.harnesses.install(connection.id, assembly.harnesses.plan.referenceKit(connection.id));
      clock = owner.cell.timeSeconds;
      refuses(() -> process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 0)));
      check(owner.cell.timeSeconds == clock, "Stale generation must not complete renewed inspection");
      var missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Missing backplate mission";
      var job = materia.project.SceneScrewInvocation.job(missions[0].steps[0].screw, missions[0].steps);
      if (job == null) throw "Missing retained fixture screw";
      var retained = owner.worldPose(job.screw);
      owner.cell.detach(job.screw);
      refuses(() -> process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 1)));
      check(owner.cell.timeSeconds == clock,
        "Nominal process feedback cannot hide a missing canonical screw attachment");
      owner.cell.attach(job.screw, job.frame, Transform3.identity(),
        owner.worldPose(job.frame).inverse().compose(retained), 0.00005, 0.0001);
      owner.planner.observationsChanged();
      process.execute("inspect-backplate", program.reference("inspect-backplate", clock, 1));
      process.execute("test-backplate", program.reference("test-backplate", owner.cell.timeSeconds, 1));
      var results = process.results(), failed = results.filter(r -> r.failed.length > 0);
      check(failed.length == 2 && failed[0].failed[0] == "continuity/power-controller"
        && failed[1].failed[0] == "clamps-clear",
        "Process results must retain the numerical failure channels and consumed clock windows");
      check(results.filter(r -> r.unit != "reference-process-unit").length == 0,
        "Every result must retain its bound unit identity");
      results[0].unit = "mutated-unit";
      results[0].values[0].value = 0;
      check(process.results()[0].values[0].value == 1 && process.results()[0].unit == "reference-process-unit",
        "Editing an exported result must not change the accepted process record");
      check(owner.cell.timeSeconds == owner.planner.timeSeconds && !assembly.recipe.run.finished(),
        "Recovered bench acceptance must use the same clock and leave closure incomplete");
      println("Cabinet process execution: precedence, timed continuity/clamp failures, stale replay/generation, retained geometry and rework acceptance passed.");
      assembly.dispose();
    } catch (error:Exception) {
      assembly.dispose();
      throw error;
    }
  }
}
