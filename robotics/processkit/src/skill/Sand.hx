package processkit.skill;

import processkit.skill.FinishSurface.FinishPlatform;
import processkit.skill.FinishSurface.FinishTarget;
import processkit.work.CoverageMap;
import robotkit.core.RobotSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.Sander;

/**
 * `FinishSurface` bound to a `Sander`: `setProcessOn` commands the
 * configured pad speed and a contact-force setpoint while sanding and zeroes
 * both when off, per the plan's "Sand adds a contact-force setpoint on the
 * simulated sander".
 */
class Sand implements Skill {
  public final finish:FinishSurface;

  public function new(platform:FinishPlatform,
      target:FinishTarget,
      sander:Sander,
      speedRpm:Float,
      contactForceNewtons:Float) {
    if (sander == null) throw "Sand requires a sander";
    final adapter = ChannelToolAdapter();
    adapter.bind("surface.process", event -> {
      final on = switch event.value {
        case Digital(value):
          value;
        case Analog(value):
          value > 0.0;
        case Process(_, _):
          throw "Sand process channel needs a digital or analog value";
      };
      sander.setSpeed(on ? speedRpm : 0.0, event.scheduledTimeNs);
      sander.setContactForce(on ? contactForceNewtons : 0.0, event.scheduledTimeNs);
    });
    finish = FinishSurface(platform, target, adapter, "surface.process");
  }

  public function coverage():Null<CoverageMap> return finish.coverage;

  public function start():Void finish.start();
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return finish.update(snapshot,
    durationSeconds);
  public function cancel():Void finish.cancel();
  public function hold():Void finish.hold();
  public function resume():Void finish.resume();
  public function status():SkillStatus return finish.status();
  public function result():Null<SkillResult> return finish.result();
}
