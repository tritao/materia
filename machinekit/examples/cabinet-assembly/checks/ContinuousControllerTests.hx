/** Continuous seated boundary -> actual tool exchange -> shared two-screw runner. */
class ContinuousControllerTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void run(false);
  public static function run(missingSecond:Bool):Void {
    var began = std.time.Clock.unixTime();
    var scene = CabinetScrewdrivingCell.scene(false, true, null, false, true);
    var prepared = std.time.Clock.unixTime();
    var assets = CabinetToolExchange.prepare(scene);
    var exported = std.time.Clock.unixTime();
    var exchange = new CabinetToolExchange(assets);
    println('Cabinet setup: scene=${prepared-began}s, tools=${exported-prepared}s, owner=${std.time.Clock.unixTime()-exported}s.');
    var sequence:Null<CabinetControllerSequence> = null;
    try {
      var controller = exchange.cell.pose("work/controller");
      exchange.run();
      exchange.approachFastening();
      println("Actual dock exchange and presenter approach completed.");
      var time = exchange.cell.timeSeconds, q = exchange.planner.coordinates();
      var driver = exchange.cell.pose("arm/tool/tool/half"), gripper = exchange.cell.pose("gripper/half");
      var missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Missing controller mission";
      var first = materia.project.SceneScrewInvocation.job(missions[0].steps[0].screw, missions[0].steps);
      var second = materia.project.SceneScrewInvocation.job(missions[0].steps[1].screw, missions[0].steps);
      if (first == null || second == null) throw "Missing actual screw jobs";
      sequence = new CabinetControllerSequence(exchange, missingSecond ? second.screw : null);
      check(sequence.planner == exchange.planner && sequence.planner.timeSeconds == time,
        "Continuation must reuse the accepted planner and clock");
      for (i in 0...6) check(sequence.planner.coordinates()[i] == q[i],
        "Contact owner creation must preserve arm coordinates");
      check(exchange.cell.pose("arm/tool/tool/half").translation().sub(driver.translation()).norm() < 1e-12,
        "Handoff must preserve the picked driver pose");
      var failure:Null<String> = null;
      try sequence.run() catch (error:Exception) failure = '${error}';
      if (missingSecond) {
        check(failure != null && failure.indexOf("no screw") >= 0,
          'Missing screw must refuse through the shared runner: $failure');
        check(sequence.results.length == 1 && exchange.cell.parent(first.screw) == first.frame
          && sequence.attached(first), "Fault must preserve the completed first attachment");
        check(exchange.cell.parent(second.screw) == null && !sequence.present(second.screw),
          "Missing second screw must never acquire a success attachment");
      } else if (failure != null) throw failure;
      check(sequence.results.length == (missingSecond ? 1 : 2) && sequence.modeledSeconds > 0,
        "Both actual screws must complete the shared runner/process");
      for (step in missions[0].steps.slice(0, missingSecond ? 1 : 2)) {
        var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
        if (job == null) throw "Missing declared screw job";
        check(exchange.cell.parent(job.screw) == job.frame && sequence.attached(job),
          "Accepted screws must retain their canonical support");
        var pose = exchange.cell.pose(job.screw);

        var seat = exchange.cell.pose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
        var socket = pose.compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
        check(socket.translation().sub(seat.translation()).norm() < 0.0005,
          "Accepted screws must occupy the declared CAD seats");
      }
      check(exchange.cell.pose("gripper/half").translation().sub(gripper.translation()).norm() < 1e-12
        && exchange.cell.parent("gripper/half") == "dock/gripper",
        "Parked gripper must remain parked throughout fastening");
      check(exchange.cell.pose("work/controller").translation().sub(controller.translation()).norm() < 1e-12,
        "Seated controller must remain in place");
      check(exchange.cell.timeSeconds == sequence.planner.timeSeconds && exchange.cell.timeSeconds > time,
        "One continuous planning clock must cover exchange and fastening");
      println('Continuous seated controller/tool exchange ${missingSecond ? "missing-second-screw refusal" : "both screws"} passed: ${exchange.cell.timeSeconds} planning seconds.');
      sequence.dispose();
      exchange.dispose();
    } catch (error:Exception) {
      if (sequence != null) sequence.dispose();
      exchange.dispose();
      throw error;
    }
  }
}
