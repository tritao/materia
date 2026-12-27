package processkit.skill;

import collisionkit.CollisionDescription;
import processkit.skill.FinishSurface.FinishSpec;
import processkit.work.CoverageMap;
import processkit.work.WorkSurface;
import robotkit.core.Robot;
import robotkit.core.RobotSnapshot;
import robotkit.manipulation.Manipulator;
import robotkit.manipulation.ToolPlanningContext;
import robotkit.navigation.Navigator;
import robotkit.perception.PerceptionSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.Sander;
import spatialkit.Transform3;

/**
 * `FinishSurface` bound to a `Sander`: `setProcessOn` commands the
 * configured pad speed and a contact-force setpoint while sanding and zeroes
 * both when off, per the plan's "Sand adds a contact-force setpoint on the
 * simulated sander".
 */
class Sand implements Skill {
  public final finish:FinishSurface;

  public function new(navigator:Navigator,
      manipulator:Manipulator,
      robot:Robot,
      map_T_surface:Transform3,
      surface:WorkSurface,
      spec:FinishSpec,
      observePerception:(RobotSnapshot) -> PerceptionSnapshot,
      sander:Sander,
      speedRpm:Float,
      contactForceNewtons:Float,
      seed:Array<Float>,
      runner:SurfacePlanRunner,
      ?obstacles:CollisionDescription,
      ?toolPlanning:ToolPlanningContext) {
    if (sander == null) throw "Sand requires a sander";
    var adapter = new ChannelToolAdapter();
    adapter.bind("surface.process", event -> {
      var on = switch event.value {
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
    finish = new FinishSurface(navigator,
      manipulator,
      robot,
      map_T_surface,
      surface,
      spec,
      observePerception,
      runner,
      adapter,
      "surface.process",
      seed,
      obstacles,
      toolPlanning);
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
