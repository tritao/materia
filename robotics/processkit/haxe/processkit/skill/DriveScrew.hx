package processkit.skill;

import processkit.screwdriving.ScrewPlan;
import processkit.screwdriving.ScrewdriverFrames;
import processkit.screwdriving.ScrewdrivingRunner;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import robotkit.spatial.SpatialOps;

/** Drives one CAD fastening, reading the same tool sensor in simulation and on a controller. */
class DriveScrew implements robotkit.skill.ResumableSkill {
  public final runner:ScrewdrivingRunner;
  final localization:Localization;
  final plan:Void->ScrewPlan;
  final lifecycle = new SkillLifecycle();
  final frames:ScrewdriverFrames;
  final prepare:Null<robotkit.skill.Skill>;
  var prepared = false;

  public function new(runner:ScrewdrivingRunner,
      localization:Localization,
      plan:Void->ScrewPlan,
      sensor:String,
      ?prepare:robotkit.skill.Skill) {
    if (runner == null || localization == null || plan == null || sensor == null
      || sensor.length == 0) throw "DriveScrew needs a runner, localization, fastening plan and screwdriver sensor";
    this.runner = runner;
    this.localization = localization;
    this.plan = plan;
    this.prepare = prepare;
    frames = new ScrewdriverFrames(sensor);
  }
  public function canResume():Bool return (switch lifecycle.status() {
    case Cancelled:
      true;
    case _:
      false;
  }) && prepared && runner.canResume();
  public function start():Void {
    if (canResume()) {
      lifecycle.begin();
      frames.reset();
      try runner.resume() catch (error:Exception) fail('$error');
      return;
    }
    lifecycle.begin();
    frames.reset();
    prepared = prepare == null;
    try {
      if (prepare != null) {
        prepare.start();
        return;
      }
      startRunner();
    } catch (error:Exception) fail('$error');
  }
  function startRunner():Void {
    try {
      var state = localization.state();
      if (state == null) throw "DriveScrew has no robot pose";
      runner.run(plan().transformed(SpatialOps.fromPose2(state.pose).inverse()));
    } catch (error:Exception) fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      if (!prepared && prepare != null) {
        switch prepare.update(snapshot, durationSeconds) {
          case Succeeded:
            prepared = true;
            frames.reset();
            startRunner();
          case Failed(message):
            fail(message);
          case Cancelled:
            lifecycle.cancel();
          case _:
            {}
        }
        return lifecycle.status();
      }
      var reading = frames.read(snapshot, durationSeconds);
      if (reading != null) {
        runner.update(durationSeconds, reading);
        var failure = runner.failure();
        if (failure != null) fail(failure);
        else if (runner.completed()) lifecycle.succeed("screw tightened and tool retracted");
      }
    } catch (error:Exception) fail('$error');
    return lifecycle.status();
  }
  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    if (!prepared && prepare != null) prepare.cancel();
    if (runner.running()) runner.abort();
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
  function fail(message:String):Void {
    try {
      if (!prepared && prepare != null) prepare.cancel();
    } catch (_:Exception) {
      // Best-effort cleanup so lifecycle.fail records the original failure message.
    }
    try {
      if (runner.running()) runner.abort();
    } catch (_:Exception) {
      // Best-effort cleanup so lifecycle.fail records the original failure message.
    }
    lifecycle.fail(message);
  }
}
