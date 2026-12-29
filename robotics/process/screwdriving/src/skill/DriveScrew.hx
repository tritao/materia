package materia.process.screwdriving.skill;

import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewdriverFrames;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.spatial.SpatialOps;

/** Drives one CAD fastening, reading the same tool sensor in simulation and on a controller. */
class DriveScrew implements materia.robot.skill.ResumableSkill {
  final lifecycle = SkillLifecycle();
  final frames:ScrewdriverFrames;
  final prepare:Null<Skill>;
  var prepared = false;

  public function new(public final runner:ScrewdrivingRunner,
      final localization:Localization,
      final plan:() -> ScrewPlan,
      sensor:String,
      ?prepare:Skill) {
    if (runner == null || localization == null || plan == null || sensor == null
      || sensor == "") {
      throw "DriveScrew needs a runner, localization, fastening plan and screwdriver sensor";
    }
    this.prepare = prepare;
    frames = ScrewdriverFrames(sensor);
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
      final state = localization.state();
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
      final reading = frames.read(snapshot, durationSeconds);
      if (reading != null) {
        runner.update(durationSeconds, reading);
        final failure = runner.failure();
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
