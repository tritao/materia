import materia.process.screwdriving.ScrewdrivingArtifact;

class BackplateAssemblyTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    final assets = CabinetToolExchange.prepare(CabinetBackplateCell.scene(), CabinetToolSet.backplateTools());
    println("Prepared actual full-backplate CAD and three tool configurations.");
    _ = std.io.Stdio.stdout().flush();
    final assembly = CabinetBackplateAssembly(assets);
    assembly.observeWith(CabinetPoseInput.reference(assembly.owner.worldPose));
    defer assembly.dispose();
    final clock = assembly.owner.cell.timeSeconds;
    var refused = false;
    try assembly.owner.requireSeatedModule("work/power") catch (_:Exception) refused = true;
    check(refused && assembly.owner.cell.timeSeconds == clock, "A kitted module must not qualify as seated");
    assembly.run();
    final sequence = assembly.fastening;
    if (sequence == null) throw "Backplate lost its fastening continuation";
    check(assembly.poseInput != null && assembly.poseInput.used().length == 10,
      "Each executed kit placement must consume both identified pose estimates");
    check(assembly.placed.length == 6 && sequence.results.length == 12,
      "All modules and every actual fastening must complete continuously");
    check(assembly.recipe.run.mode == "planning" && !assembly.recipe.run.finished(),
      "Backplate completion must remain an explicit partial planning recipe");
    for (id in assembly.layout.product.modules) {
      check(assembly.recipe.run.completed().contains('fasten-$id'),
        "Actual shared results must complete each module's recipe operation");
      assembly.owner.requireSeatedModule("work/" + id);
      check(assembly.owner.cell.parent("work/" + id) == "work/backplate",
        "Each module must remain attached to its actual backplate owner");
    }
    final missions = assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    for (step in missions[0].steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (job == null) throw "Lost declared fastener";
      check(assembly.owner.cell.parent(job.screw) == job.frame && sequence.attached(job),
        "Every screw must retain its accepted canonical attachment");
      final socket =
        assembly.owner.worldPose(job.screw).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.socket));
      final seat =
        assembly.owner.worldPose(job.frame).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.seat));
      check(socket.translation().sub(seat.translation()).norm() < 0.00005,
        "Accepted screw must remain at its actual seat after withdrawal");
    }
    assembly.installHarnesses(assembly.harnesses.plan.referenceKit);
    check(assembly.layout.product.connections.count(c -> assembly.recipe.run.completed().contains("connect-" + c.id))
      == 8,
      "Continuous scene must install every harness after actual module fastening");
    check(assembly.owner.cell.timeSeconds == assembly.owner.planner.timeSeconds,
      "All stages must share one continuous clock");
    println('Whole backplate passed: ${assembly.owner.cell.timeSeconds} planning seconds.');
  }
}
