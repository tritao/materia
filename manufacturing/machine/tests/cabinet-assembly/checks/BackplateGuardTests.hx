import materia.process.screwdriving.ScrewdrivingArtifact;

class BackplateGuardTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:() -> Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Invalid assembly stage must refuse");
  }
  public static function main():Void {
    final assets = CabinetToolExchange.prepare(CabinetBackplateCell.scene(), CabinetToolSet.backplateTools());
    final assembly = CabinetBackplateAssembly(assets);
    try {
      final clock = assembly.owner.cell.timeSeconds;
      final before = assembly.owner.cell.pose("work/power");
      refuses(() -> assembly.owner.requireSeatedModule("work/power"));
      refuses(() -> assembly.place("terminals"));
      refuses(() -> assembly.place("power"));
      refuses(() -> assembly.owner.captureModule("work/power",
        CabinetToolExchange.metric(assembly.layout.graspFrame("power", materia.assembly.AssemblyFrames.identity()))));
      check(assembly.owner.cell.timeSeconds == clock && assembly.owner.cell.parent("work/power") == null
        && assembly.owner.cell.pose("work/power").translation().sub(before.translation()).norm() < 1e-12,
        "Failed placement/capture guards must preserve the kit, ownership and clock");
      var failed:Null<String> = null;
      try {
        final unexpected = CabinetControllerSequence(assembly.owner);
        unexpected.dispose();
      } catch (error:Exception) failed = '${error}';
      check(failed != null && failed.contains("not seated") && assembly.owner.cell.timeSeconds == clock,
        "An unseated module set must refuse before motion or attachment");
      final book = assembly.recipe.run;
      check(book.mode == "planning" && book.completed().length == 8 && !book.finished(),
        "Only the explicit prepared fixture/support/controller inputs may start complete");
      refuses(() -> book.complete("fasten-controller", "planning", [
        {checkId: "controller-screw1-secured", passed: true},
        {checkId: "controller-screw2-secured", passed: true}
      ]));
      final missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Missing backplate mission";
      final foundJob = materia.process.screwdriving.SceneScrewInvocation
        .job(ScrewdrivingArtifact.invocation(missions[0].steps[0]), missions[0].steps);
      if (foundJob == null) throw "Missing controller job";
      final job = foundJob;
      refuses(() -> assembly.recipe.fastened({
        job: job,
        result: {
          fastening: job.fastening,
          torqueNm: job.program.targetTorque,
          angle: 1,
          outcome: materia.robot.tool.ScrewdriverContract.OK
        },
        startedAt: 0,
        finishedAt: 1,
        socketReleased: true
      }, book.generation));
      check(book.completed().length == 8 && assembly.owner.cell.parent(job.screw) == null,
        "An OK result without the actual screw attachment must leave recipe completion pending");
      final alteredProgram:materia.process.screwdriving.SceneScrewDefinition.TighteningSettings = {
        runDownSpeed: job.program.runDownSpeed,
        finalSpeed: job.program.finalSpeed,
        targetTorque: job.program.targetTorque + 0.01,
        minimumAngle: job.program.minimumAngle,
        maximumAngle: job.program.maximumAngle,
        runDownTorqueLimit: job.program.runDownTorqueLimit,
        finalTorqueLimit: job.program.finalTorqueLimit,
        maximumRunDownAngle: job.program.maximumRunDownAngle,
        minimumStroke: job.program.minimumStroke,
        maximumStroke: job.program.maximumStroke,
        targetTorqueSource: job.program.targetTorqueSource
      };
      final alteredJob:materia.process.screwdriving.SceneScrewDefinition.SceneScrew = {
        fastening: job.fastening,
        screw: job.screw,
        frame: job.frame,
        threadFace: job.threadFace,
        presenter: job.presenter,
        presentSensor: job.presentSensor,
        socket: job.socket,
        pickup: job.pickup,
        entry: job.entry,
        seat: job.seat,
        hole: job.hole,
        leadMm: job.leadMm,
        hand: job.hand,
        slot: job.slot,
        program: alteredProgram,
        simulation: job.simulation,
        approach: job.approach,
        recovery: job.recovery,
        delivery: job.delivery,
        clamped: job.clamped
      };
      refuses(() -> assembly.recipe.requireJob(alteredJob, book.generation));
      assembly.recipe.requireJob(job, book.generation);
      book.invalidate("place-controller");
      refuses(() -> assembly.recipe.requireReady("fasten-controller"));
      check(book.generation == 1 && book.completed().contains("supports-power"),
        "Rework must revoke affected precedence while preserving unrelated prepared inputs");
      assembly.dispose();
      println("Backplate guards: unseated fastening, missing pose input, incompatible tool, unclosed capture, unattached OK result and recipe precedence refused.");
    } catch (error:Exception) {
      assembly.dispose();
      throw error;
    }
  }
}
