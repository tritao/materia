package materia.process.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;

/** Run each pass to completion, with cooling between passes and the arc off during that cooling. */
class WeldPasses implements Skill {
  final passes:Array<() -> Skill>;
  final dwells:Array<Float>;
  final lifecycle = SkillLifecycle();
  var index:Int = 0;
  var active:Null<Skill> = null;
  var waiting:Bool = false;
  var remaining:Float = 0;

  public function new(passes:Array<() -> Skill>, dwells:Array<Float>) {
    if (passes == null || passes.length == 0
      || dwells == null || dwells.length != passes.length) {
      throw "WeldPasses needs passes and their interpass dwells";
    }
    for (pass in passes) {
      if (pass == null) throw "WeldPasses has an empty pass";
    }
    for (dwell in dwells) {
      if (!(dwell >= 0 && dwell <= 10)) throw "Invalid interpass dwell";
    }
    this.passes = passes.copy();
    this.dwells = dwells.copy();
  }

  public function start():Void {
    lifecycle.begin();
    index = 0;
    waiting = false;
    remaining = 0;
    active = null;
    beginPass();
  }

  function beginPass():Void {
    try {
      final pass = passes[index]();
      if (pass == null) throw "Pass factory produced no skill";
      active = pass;
      pass.start();
    } catch (error:Exception) {
      final pass = active;
      if (pass != null) {
        try pass.cancel() catch (_:Exception) {}
      }
      lifecycle.fail('$error');
    }
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    if (waiting) {
      remaining -= durationSeconds;
      if (remaining > 0) return lifecycle.status();
      waiting = false;
      beginPass();
      return lifecycle.status();
    }
    try {
      final pass = active;
      if (pass == null) throw "No active weld pass";
      final outcome = pass.update(snapshot, durationSeconds);
      switch outcome {
        case Succeeded:
          active = null;
          index++;
          if (index == passes.length) {
            lifecycle.succeed('welded ${passes.length} passes');
          }
          else {
            remaining = dwells[index];
            waiting = true;
          }
        case Failed(message):
          lifecycle.fail('pass ${index + 1}: $message');
        case Cancelled:
          lifecycle.cancel();
        case _:
          {}
      }
    } catch (error:Exception) {
      final pass = active;
      if (pass != null) {
        try pass.cancel() catch (_:Exception) {}
      }
      lifecycle.fail('$error');
    }
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    final pass = active;
    pass?.cancel();
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
