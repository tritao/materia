package robotkit.autonomy.skill;

import robotkit.core.RobotSnapshot;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.NavigationStatus;
import robotkit.navigation.Path;
import robotkit.navigation.PathSpeedLimit;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import std.collections.ReadonlyArray;

/** Tracks a caller-supplied path without planning or replanning it. */
class FollowPath implements Skill {
  public final navigation:Navigation;
  public final path:Path;
  public final goal:Null<NavigationGoal>;
  final speedLimits:Null<ReadonlyArray<PathSpeedLimit>>;
  final lifecycle:SkillLifecycle = new SkillLifecycle();

  public function new(navigation:Navigation, path:Path, ?goal:NavigationGoal,
      ?speedLimits:ReadonlyArray<PathSpeedLimit>) {
    if (navigation == null || path == null) throw "FollowPath requires navigation and a path";
    this.navigation = navigation;
    this.path = path;
    this.goal = goal;
    this.speedLimits = speedLimits == null ? null : speedLimits.copy();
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
