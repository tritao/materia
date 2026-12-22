/** Exercise a later module's missing fastener against the complete prepared
 * twelve-job scene; preceding accepted attachments must survive the refusal.
 */
class BackplateFasteningFaultTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var product = new CabinetProduct();
    var scene = CabinetScrewdrivingCell.scene(false, true, product.modules, false, true);
    var missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    var steps = missions[0].steps;
    var jobs = [for (step in steps) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, steps);
      if (job == null) throw "Backplate lost a declared fastener";
      job;
    }];
    check(jobs.length == 12 && jobs[2].clamped != jobs[0].clamped, "Fault must cross an actual module boundary");
    var owner = new CabinetToolExchange(CabinetToolExchange.prepare(scene));
    owner.run();
    owner.approachFastening();
    var sequence = new CabinetControllerSequence(owner, jobs[2].screw);
    try {
      var failure:Null<String> = null;
      try sequence.run() catch (error:Exception) failure = '${error}';
      check(failure != null && failure.indexOf("no screw") >= 0, 'Missing later-module screw must refuse: $failure');
      check(sequence.results.length == 2 && sequence.modeledSeconds > 0,
        "Only the preceding two actual fasteners may complete");
      for (i in 0...2) {
        check(sequence.results[i].fastening == jobs[i].fastening && sequence.attached(jobs[i]),
          "Missing later screw must preserve every preceding identified attachment");
      }
      check(!sequence.present(jobs[2].screw), "Absent screw must remain absent");
      for (job in jobs.slice(2)) check(!sequence.attached(job),
        "Neither missing nor downstream screws may be attached");
      println('Backplate missing-third-screw refusal preserved two attachments at ${sequence.planner.timeSeconds} planning seconds.');
      sequence.dispose();
      owner.dispose();
    } catch (error:Exception) {
      sequence.dispose();
      owner.dispose();
      throw error;
    }
  }
}
