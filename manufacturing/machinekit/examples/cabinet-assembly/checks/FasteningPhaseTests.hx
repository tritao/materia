/** Full closure input, executing controller screws in two phases while later
 * modules/panels remain unseated. Uses the actual shared pickup/entry/process
 * runner. The optional observed relocation isolates canonical fixture following;
 * this does not claim actual panel carrying or whole-recipe completion.
 */
class FasteningPhaseTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:Void->Void):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, "Invalid phase must refuse");
  }
  public static function main():Void run(false);
  public static function run(relocate:Bool):Void {
    var assets = CabinetToolExchange.prepare(CabinetClosureCell.scene(), CabinetToolSet.cabinetTools());
    var assembly = new CabinetBackplateAssembly(assets), owner = assembly.owner;
    var sequence:Null<CabinetControllerSequence> = null;
    try {
      owner.select("driver");
      owner.approachFastening();
      var missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Fixture lost its mission";
      var jobs = [for (step in missions[0].steps) materia.project.SceneScrewInvocation.job(step.screw,
        missions[0].steps)];
      var controller = [for (job in jobs) if (job != null && job.clamped == "work/controller") job];
      var cover = [for (job in jobs) if (job != null && job.clamped == "work/cover") job];
      check(jobs.length == 20 && controller.length == 2 && cover.length == 4,
        "Fixture must retain all twenty actual jobs");
      var generation = assembly.recipe.run.generation;
      final seq = new CabinetControllerSequence(owner, null,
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
        && assembly.recipe.run.completed().indexOf("fasten-controller") < 0,
        "First phase must retain its screw while the two-screw recipe operation stays incomplete");
      clock = owner.cell.timeSeconds;
      refuses(() -> seq.runJobs([controller[1].screw, controller[0].screw]));
      refuses(() -> seq.runJobs([controller[0].screw]));
      check(owner.cell.timeSeconds == clock && owner.cell.parent(controller[1].screw) == null,
        "Repeated accepted jobs must refuse the entire phase before the next screw moves");
      if (relocate) {
        var relative = owner.worldPose(controller[0].frame).inverse().compose(owner.worldPose(controller[0].screw));
        var start = owner.worldPose("work/backplate");
        var offset = spatialkit.Transform3.from(new spatialkit.Vec3(0.004, 0.003, 0.002),
          new spatialkit.Quat(0, 0, Math.sin(0.0025), Math.cos(0.0025)));
        owner.cell.detach("work/backplate");
        owner.cell.observe("work/backplate", offset.compose(start));
        owner.planner.observationsChanged();
        var expected = owner.worldPose(controller[0].frame).compose(relative),
          actual = owner.worldPose(controller[0].screw);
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
        && assembly.recipe.run.completed().indexOf("fasten-controller") >= 0,
        "Later phase must reuse the runner owner and complete bound recipe receipts");
      for (job in controller) {
        var actual = owner.worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
        var seat = owner.worldPose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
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
      if (sequence != null) sequence.dispose();
      assembly.dispose();
      throw error;
    }
  }
}
