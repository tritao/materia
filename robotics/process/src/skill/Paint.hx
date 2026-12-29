package materia.process.skill;

import materia.process.skill.FinishSurface.FinishPlatform;
import materia.process.skill.FinishSurface.FinishTarget;
import materia.process.work.CoverageMap;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.tool.ChannelToolAdapter;
import materia.robot.tool.Sprayer;

/**
 * `FinishSurface` bound to a `Sprayer`: `setProcessOn` commands the
 * configured flow/pressure while spraying and zeroes both when off, per the
 * plan's "Paint ... as a thin FinishSpec variant".
 */
class Paint implements Skill {
  public final finish:FinishSurface;

  public function new(platform:FinishPlatform,
      target:FinishTarget,
      sprayer:Sprayer,
      litersPerMinute:Float,
      pressureBar:Float) {
    if (sprayer == null) throw "Paint requires a sprayer";
    final adapter = ChannelToolAdapter();
    adapter.bind("surface.process", event -> {
      final on = switch event.value {
        case Digital(value):
          value;
        case Analog(value):
          value > 0.0;
        case Process(_, _):
          throw "Paint process channel needs a digital or analog value";
      };
      sprayer.setFlow(on ? litersPerMinute : 0.0, event.scheduledTimeNs);
      sprayer.setPressure(on ? pressureBar : 0.0, event.scheduledTimeNs);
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
