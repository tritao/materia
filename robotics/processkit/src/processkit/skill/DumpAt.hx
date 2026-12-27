package processkit.skill;

import processkit.path.Toolpath;
import processkit.path.ToolpathPoint;
import robotkit.core.Robot;
import robotkit.core.RobotSnapshot;
import robotkit.manipulation.Manipulator;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import spatialkit.Transform3;

/**
 * Moves the bucket to a target TCP `pose` (chain-base frame) and holds it
 * there -- a bounded joint move to a TCP IK target through a validated plan, the
 * same machinery `DigTrench`/`GradeRegion` use for their own dump legs,
 * exposed standalone for a caller that already holds a loaded bucket (e.g.
 * after a manual or externally-commanded dig) and just needs to relocate and
 * release. Unlike `DigTrench`/`GradeRegion`, `pose` is not required to lie
 * on the excavator chain's reachable orientation manifold (see
 * `DigCyclePlanner.poseAt`) -- a caller building one with that helper gets
 * an exact solve; an arbitrary pose gets the manipulator's ordinary
 * best-effort IK convergence.
 */
class DumpAt implements Skill {
  public final planRunner:ToolpathPlanRunner;

  final lifecycle:SkillLifecycle = SkillLifecycle();
  final seed:Array<Float>;

  public function new(public final manipulator:Manipulator,
      public final robot:Robot,
      public final frameId:String,
      public final pose:Transform3,
      seed:Array<Float>,
      public final feedRate:Float = 0.4,
      public final maxAcceleration:Float = 0.6,
      public final maxJointStep:Float = 3.0,
      public final positionTolerance:Float = 2e-3,
      public final orientationTolerance:Float = 5e-3,
      public final ikMaxIterations:Int = 300,
      public final ikDamping:Float = 0.03,
      ?planRunner:ToolpathPlanRunner) {
    if (manipulator == null || robot == null || frameId == null || frameId == ""
      || pose == null || seed == null) {
      throw "DumpAt requires a manipulator, robot, frame id, pose, and seed";
    }
    if (planRunner == null) throw "DumpAt needs a toolpath plan runner";
    this.planRunner = planRunner;
    this.seed = seed.copy();
  }

  public function start():Void {
    lifecycle.begin();
    try {
      final currentPose = manipulator.tcpPose(seed);
      final toolpath = Toolpath(frameId,
        [ToolpathPoint(currentPose, feedRate, false), ToolpathPoint(pose, feedRate, false)]);
      planRunner.run(toolpath, seed);
      if (!planRunner.running()) lifecycle.fail('DumpAt plan failed: ${planRunner.failure()}');
    } catch (error:Exception) {
      lifecycle.fail('$error');
    }
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    if (snapshot == null || !Math.isFinite(durationSeconds) || durationSeconds <= 0.0) {
      lifecycle.fail("DumpAt update requires a robot snapshot and positive finite duration");
      return lifecycle.status();
    }
    try planRunner.update(durationSeconds) catch (error:Exception) {
      lifecycle.fail('$error');
      return lifecycle.status();
    }
    if (planRunner.completed()) {
      lifecycle.succeed("dump complete");
      return lifecycle.status();
    }
    if (!planRunner.running()) lifecycle.fail('DumpAt plan failed: ${planRunner.failure()}');
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    try planRunner.abort() catch (_:Exception) {}
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();

}
