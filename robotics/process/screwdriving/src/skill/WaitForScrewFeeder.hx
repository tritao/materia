package materia.process.screwdriving.skill;

import materia.process.screwdriving.feeding.ScrewFeederDevice;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import std.Int64;
/** Wait for actual receipt before the robot starts its unchanged pickup skill. */
class WaitForScrewFeeder implements Skill {
  final lifecycle = SkillLifecycle();
  var elapsed = 0.0;
  var silent = 0.0;
  var previous:Null<Int64> = null;
  var requested = false;
  public function new(final feeder:ScrewFeederDevice, final timeout:Float, final receiptLabel:String = "pickup nest") {
    if (feeder == null
      || !Math.isFinite(timeout) || timeout <= 0) {
      throw "Feeder wait needs a device and explicit timeout";
    }
  }
  public function start():Void {
    lifecycle.begin();
    elapsed = 0;
    silent = 0;
    previous = null;
    requested = false;
    try feeder.enable(true) catch (error:Exception) fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      if (!Math.isFinite(durationSeconds) || durationSeconds <= 0) throw "Feeder wait needs positive time";
      elapsed += durationSeconds;
      final fault = feeder.faultDetail();
      if (fault != null) throw fault;
      final value = feeder.reading();
      if (value == null) {
        silent += durationSeconds;
      }
      else {
        final prior = previous;
        if (prior != null && Int64.compare(value.sequence, prior) < 0) throw "Feeder source sequence regressed";
        if (prior == null || Int64.compare(value.sequence, prior) > 0) {
          silent = 0;
          previous = value.sequence;
        } else {
          silent += durationSeconds;
        }
        if (value.jammed == true) throw "Feeder jam prevents delivery";
        if (value.present) lifecycle.succeed("screw physically present at " + receiptLabel);
        else if (!requested && value.empty == true) throw "Feeder supply is empty";
        else if (!requested && value.ready) {
          feeder.request();
          requested = true;
        }
      }
      if (silent > timeout) throw "Feeder wait has no fresh acquisition";
      if (elapsed > timeout && lifecycle.isRunning()) throw "Feeder receipt timed out";
    } catch (error:Exception) fail('$error');
    return lifecycle.status();
  }
  public function cancel():Void {
    if (lifecycle.isRunning()) {
      feeder.safe();
      lifecycle.cancel();
    }
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
  function fail(message:String):Void {
    try feeder.safe() catch (_:Exception) {
      // Best-effort safe command so lifecycle.fail records the original failure message.
    }
    lifecycle.fail(message);
  }
}
