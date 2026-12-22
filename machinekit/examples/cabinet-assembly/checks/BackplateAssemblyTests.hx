class BackplateAssemblyTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var assets = CabinetToolExchange.prepare(CabinetBackplateCell.scene(), CabinetToolSet.backplateTools());
    println("Prepared actual full-backplate CAD and three tool configurations.");
    _ = std.io.Stdio.stdout().flush();
    var assembly = new CabinetBackplateAssembly(assets);
    assembly.observeWith(CabinetPoseInput.reference(assembly.owner.worldPose));
    try {
      var clock = assembly.owner.cell.timeSeconds, refused = false;
      try assembly.owner.requireSeatedModule("work/power") catch (_:Exception) refused = true;
      check(refused && assembly.owner.cell.timeSeconds == clock, "A kitted module must not qualify as seated");
      assembly.run();
      var sequence = assembly.fastening;
      if (sequence == null) throw "Backplate lost its fastening continuation";
      check(assembly.poseInput != null && assembly.poseInput.used().length == 10,
        "Each executed kit placement must consume both identified pose estimates");
      check(assembly.placed.length == 6 && sequence.results.length == 12,
        "All modules and every actual fastening must complete continuously");
      check(assembly.recipe.run.mode == "planning" && !assembly.recipe.run.finished(),
        "Backplate completion must remain an explicit partial planning recipe");
      for (id in assembly.layout.product.modules) {
        check(assembly.recipe.run.completed().indexOf('fasten-$id') >= 0,
          "Actual shared results must complete each module's recipe operation");
        assembly.owner.requireSeatedModule("work/" + id);
        check(assembly.owner.cell.parent("work/" + id) == "work/backplate",
          "Each module must remain attached to its actual backplate owner");
      }
      var missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Missing backplate mission";
      for (step in missions[0].steps) {
        var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
        if (job == null) throw "Lost declared fastener";
        check(assembly.owner.cell.parent(job.screw) == job.frame && sequence.attached(job),
          "Every screw must retain its accepted canonical attachment");
        var socket =
          assembly.owner.worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
        var seat = assembly.owner.worldPose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
        check(socket.translation().sub(seat.translation()).norm() < 0.00005,
          "Accepted screw must remain at its actual seat after withdrawal");
      }
      assembly.installHarnesses(assembly.harnesses.plan.referenceKit);
      check(assembly.layout.product.connections.filter(c -> assembly.recipe.run.completed().indexOf("connect-" + c.id)
        >= 0).length == 8,
        "Continuous scene must install every harness after actual module fastening");
      check(assembly.owner.cell.timeSeconds == assembly.owner.planner.timeSeconds,
        "All stages must share one continuous clock");
      println('Whole backplate passed: ${assembly.owner.cell.timeSeconds} planning seconds.');
      assembly.dispose();
    } catch (error:Exception) {
      assembly.dispose();
      throw error;
    }
  }
}
