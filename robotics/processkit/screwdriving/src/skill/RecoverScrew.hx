package processkit.screwdriving.skill;

import processkit.screwdriving.ScrewdriverFrames;
import processkit.screwdriving.ScrewdrivingRunner;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import robotkit.spatial.SpatialOps;
import spatialkit.Transform3;

/** Unwinds the measured failed cycle and releases its actual held body at the declared reject bin. */
class RecoverScrew implements Skill {
  final runner:ScrewdrivingRunner;
  final localization:Localization;
  final reject:() -> Transform3;
  final frames:ScrewdriverFrames;
  final lifecycle = new SkillLifecycle();
  public function new(runner:ScrewdrivingRunner, localization:Localization, reject:() -> Transform3, sensor:String) {
    if (runner == null || localization == null
      || reject == null) {
      throw "Screw recovery needs its failed runner, localization and reject pose";
    }
    this.runner = runner;
    this.localization = localization;
    this.reject = reject;
    frames = new ScrewdriverFrames(sensor);
  }
  public function start():Void {
    lifecycle.begin();
    frames.reset();
    try {
      var state = localization.state();
      if (state == null) throw "Screw recovery has no robot pose";
      runner.recover(SpatialOps.fromPose2(state.pose).inverse().compose(reject()));
    } catch (error:Exception) fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      var reading = frames.read(snapshot, durationSeconds);
      if (reading != null) {
        runner.update(durationSeconds, reading);
        var failure = runner.failure();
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
