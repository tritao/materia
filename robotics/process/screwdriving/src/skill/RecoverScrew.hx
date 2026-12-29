package materia.process.screwdriving.skill;

import materia.process.screwdriving.ScrewdriverFrames;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Transform3;

/** Unwinds the measured failed cycle and releases its actual held body at the declared reject bin. */
class RecoverScrew implements Skill {
  final frames:ScrewdriverFrames;
  final lifecycle = SkillLifecycle();
  public function new(final runner:ScrewdrivingRunner, final localization:Localization, final reject:() -> Transform3,
      sensor:String) {
    if (runner == null || localization == null
      || reject == null) {
      throw "Screw recovery needs its failed runner, localization and reject pose";
    }
    frames = ScrewdriverFrames(sensor);
  }
  public function start():Void {
    lifecycle.begin();
    frames.reset();
    try {
      final state = localization.state();
      if (state == null) throw "Screw recovery has no robot pose";
      runner.recover(SpatialOps.fromPose2(state.pose).inverse().compose(reject()));
    } catch (error:Exception) fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      final reading = frames.read(snapshot, durationSeconds);
      if (reading != null) {
        runner.update(durationSeconds, reading);
        final failure = runner.failure();
        if (failure != null) fail(failure);
        else if (runner.recoveryCompleted()) lifecycle.succeed("failed screw recovered and tool retracted");
      }
    } catch (error:Exception) fail('$error');
    return lifecycle.status();
  }
  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    runner.abort();
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
  function fail(message:String):Void {
    try {
      if (runner.running()) runner.abort();
    } catch (_:Exception) {
      // Best-effort abort so lifecycle.fail records the original failure message.
    }
    lifecycle.fail(message);
  }
}
