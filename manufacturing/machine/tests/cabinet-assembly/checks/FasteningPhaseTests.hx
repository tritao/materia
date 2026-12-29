import materia.process.screwdriving.ScrewdrivingArtifact;

/** Full closure input, executing controller screws in two phases while later
 * modules/panels remain unseated. Uses the actual shared pickup/entry/process
 * runner. The optional observed relocation isolates canonical fixture following;
 * this does not claim actual panel carrying or whole-recipe completion.
 */
class FasteningPhaseTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:() -> Void):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, "Invalid phase must refuse");
  }
  public static function main():Void run(false);
  public static function run(relocate:Bool):Void {
    final assets = CabinetToolExchange.prepare(CabinetClosureCell.scene(), CabinetToolSet.cabinetTools());
    final assembly = CabinetBackplateAssembly(assets);
    final owner = assembly.owner;
    var sequence:Null<CabinetControllerSequence> = null;
    try {
      owner.select("driver");
      owner.approachFastening();
      final missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Fixture lost its mission";
      final jobs = [for (step in missions[0].steps)
        materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps)];
      final controller = [for (job in jobs) if (job != null && job.clamped == "work/controller") job];
      final cover = [for (job in jobs) if (job != null && job.clamped == "work/cover") job];
      check(jobs.length == 20 && controller.length == 2 && cover.length == 4,
        "Fixture must retain all twenty actual jobs");
      final generation = assembly.recipe.run.generation;
      final seq = CabinetControllerSequence(owner, null,
        completion -> assembly.recipe.fastened(completion, generation), [controller[0].screw]);
      sequence = seq;
      var clock = owner.cell.timeSeconds;
      refuses(() -> seq.runJobs([]));
      refuses(() -> seq.runJobs([controller[0].screw, "unknown"]));
      refuses(() -> seq.runJobs([controller[0].screw, controller[0].screw]));
      refuses(() -> seq.runJobs([controller[0].screw, cover[0].screw]));
      refuses(() -> seq.runJobs([controller[0].screw, controller[1].screw], job -> {
        if (job.screw == controller[1].screw) throw "Reference recipe guard refusal";
      }));
      check(owner.cell.timeSeconds == clock && seq.results.length == 0 && owner.cell.parent(controller[0].screw)
        == null, "Whole-phase preflight refusals must preserve the clock and every attachment");
      seq.runJobs([controller[0].screw], job -> assembly.recipe.requireJob(job, generation));
      check(seq.results.length == 1 && seq.attached(controller[0])
        && !assembly.recipe.run.completed().contains("fasten-controller"),
        "First phase must retain its screw while the two-screw recipe operation stays incomplete");
      clock = owner.cell.timeSeconds;
      refuses(() -> seq.runJobs([controller[1].screw, controller[0].screw]));
      refuses(() -> seq.runJobs([controller[0].screw]));
      check(owner.cell.timeSeconds == clock && owner.cell.parent(controller[1].screw) == null,
        "Repeated accepted jobs must refuse the entire phase before the next screw moves");
      if (relocate) {
        final relative = owner.worldPose(controller[0].frame).inverse().compose(owner.worldPose(controller[0].screw));
        final start = owner.worldPose("work/backplate");
        final offset = materia.spatial.Transform3.from(materia.spatial.Vec3(0.004, 0.003, 0.002),
          materia.spatial.Quat(0, 0, Math.sin(0.0025), Math.cos(0.0025)));
        owner.cell.detach("work/backplate");
        owner.cell.observe("work/backplate", offset.compose(start));
        owner.planner.observationsChanged();
        final expected = owner.worldPose(controller[0].frame).compose(relative);
        final actual = owner.worldPose(controller[0].screw);
        check(owner.cell.timeSeconds == clock && sequence.attached(controller[0]) && actual.translation()
          .sub(expected.translation()).norm() < 1e-9 && actual.rotation().angularDistance(expected.rotation()) < 1e-7,
          "Retained screw must follow its moved support without another scene or clock");
        check(sequence.present(controller[1].screw), "The next loose screw stays in its presenter");
      }
      var phaseCompleted = false;
      sequence.runJobs([controller[1].screw], job -> assembly.recipe.requireJob(job, generation), completion -> {
        check(completion.job.screw == controller[1].screw, "Phase callback needs its bound screw");
        assembly.recipe.fastened(completion, generation);
        phaseCompleted = true;
      });
      check(phaseCompleted && sequence.planner == owner.planner && sequence.results.length == 2
        && assembly.recipe.run.completed().contains("fasten-controller"),
        "Later phase must reuse the runner owner and complete bound recipe receipts");
      for (job in controller) {
        final actual =
          owner.worldPose(job.screw).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.socket));
        final seat = owner.worldPose(job.frame).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.seat));
        check(sequence.attached(job) && owner.cell.parent(job.screw) == job.frame
          && actual.translation().sub(seat.translation()).norm() < 0.00005,
          "Both phase attachments must remain at their live support seats");
      }
      check(owner.cell.parent("work/cover") == null && owner.cell.parent("work/power") == null,
        "Future unseated panels and modules must remain untouched");
      println('Fastening phases${relocate ? " with observed fixture relocation" : ""}: twenty-job source, two actual controller phases, atomic preflight faults and retained recipe/canonical attachments passed at ${owner.cell.timeSeconds} planning seconds.');
      sequence.dispose();
      assembly.dispose();
    } catch (error:Exception) {
      sequence?.dispose();
      assembly.dispose();
      throw error;
    }
  }
}
