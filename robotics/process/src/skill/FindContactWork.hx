package materia.process.skill;

import materia.process.ContactRegistrationRunner;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;

/** Acquire an accepted work frame through executed, source-identified contact probes. */
class FindContactWork implements Skill {
  final lifecycle = SkillLifecycle();
  var runner:Null<ContactRegistrationRunner> = null;
  public function new(final make:() -> ContactRegistrationRunner, final accept:(ContactRegistrationRunner) -> Void) {
    if (make == null
      || accept == null) {
      throw "Finding work needs an executed registration factory and evidence consumer";
    }
  }
  public function start():Void {
    lifecycle.begin();
    try {
      final created = make();
      runner = created;
      created.start();
    } catch (error:Exception) lifecycle.fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      final active = runner;
      if (active == null) {
        lifecycle.fail("Contact registration skill has no active runner");
        return lifecycle.status();
      }
      active.update(durationSeconds);
      final activeFailure = active.failure;
      if (activeFailure != null) lifecycle.fail(activeFailure);
      else if (active.completed()) {
        accept(active);
        lifecycle.succeed("work frame measured from contacts");
      }
    } catch (error:Exception) {
      final active = runner;
      active?.cancel();
      lifecycle.fail('$error');
    }
    return lifecycle.status();
  }
  public function cancel():Void {
    final active = runner;
    active?.cancel();
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
