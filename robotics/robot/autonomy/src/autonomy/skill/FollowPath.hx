package materia.robot.autonomy.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.NavigationStatus;
import materia.robot.navigation.Path;
import materia.robot.navigation.PathSpeedLimit;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import std.collections.ReadonlyArray;

/** Tracks a caller-supplied path without planning or replanning it. */
class FollowPath implements Skill {
  public final goal:Null<NavigationGoal>;
  final speedLimits:Null<ReadonlyArray<PathSpeedLimit>>;
  final lifecycle:SkillLifecycle = SkillLifecycle();

  public function new(public final navigation:Navigation, public final path:Path, ?goal:NavigationGoal,
      ?speedLimits:ReadonlyArray<PathSpeedLimit>) {
    if (navigation == null || path == null) throw "FollowPath requires navigation and a path";
    this.goal = goal;
    this.speedLimits = speedLimits?.copy();
  }

  public function start():Void {
    lifecycle.begin();
    try navigation.follow(path, goal, speedLimits) catch (error:Exception) lifecycle.fail('$error');
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try sync(navigation.updateObservation(snapshot,
      durationSeconds)) catch (error:Exception) lifecycle.fail('$error');
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    navigation.cancel();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();

  function sync(value:NavigationStatus):Void switch value {
    case Following:
    case Succeeded:
      lifecycle.succeed("path completed");
    case Cancelled:
      lifecycle.cancel();
    case Failed(message):
      lifecycle.fail(message);
    case Idle:
      lifecycle.fail("navigation returned to idle");
  }
}
