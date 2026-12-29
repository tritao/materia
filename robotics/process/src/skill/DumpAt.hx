package materia.process.skill;

import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.robot.core.Robot;
import materia.robot.core.RobotSnapshot;
import materia.robot.manipulation.Manipulator;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.spatial.Transform3;

/** Optional motion and IK tolerance settings for `DumpAt`. */
typedef DumpAtOptions = {
  ?feedRate:Float,
  ?maxAcceleration:Float,
  ?maxJointStep:Float,
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?ikMaxIterations:Int,
  ?ikDamping:Float
}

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
  public final feedRate:Float;
  public final maxAcceleration:Float;
  public final maxJointStep:Float;
  public final positionTolerance:Float;
  public final orientationTolerance:Float;
  public final ikMaxIterations:Int;
  public final ikDamping:Float;

  final lifecycle:SkillLifecycle = SkillLifecycle();
  final seed:Array<Float>;

  public function new(public final manipulator:Manipulator,
      public final robot:Robot,
      public final frameId:String,
      public final pose:Transform3,
      seed:Array<Float>,
      public final planRunner:ToolpathPlanRunner,
      ?options:DumpAtOptions) {
    if (manipulator == null || robot == null || frameId == null || frameId == ""
      || pose == null || seed == null) {
      throw "DumpAt requires a manipulator, robot, frame id, pose, and seed";
    }
    if (planRunner == null) throw "DumpAt needs a toolpath plan runner";
    this.seed = seed.copy();
    this.feedRate = options?.feedRate ?? 0.4;
    this.maxAcceleration = options?.maxAcceleration ?? 0.6;
    this.maxJointStep = options?.maxJointStep ?? 3.0;
    this.positionTolerance = options?.positionTolerance ?? 2e-3;
    this.orientationTolerance = options?.orientationTolerance ?? 5e-3;
    this.ikMaxIterations = options?.ikMaxIterations ?? 300;
    this.ikDamping = options?.ikDamping ?? 0.03;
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
