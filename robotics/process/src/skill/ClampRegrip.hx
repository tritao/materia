package materia.process.skill;

import materia.motion.path.OrientationPolicy;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.HandlingPlanRunner;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Physical press-clamp ownership and tool-hold feedback for `ClampRegrip`. */
typedef ClampRegripFeedback = {
  clamped:() -> Bool,
  holding:() -> Bool
};

/** Old and new material grip targets and surface normals in the arm base frame for `ClampRegrip`. */
typedef ClampRegripGrips = {
  oldTarget:() -> Transform3,
  newTarget:() -> Transform3,
  oldAxis:() -> Vec3,
  newAxis:() -> Vec3
};

/** State callbacks and optional transfer move executed during `ClampRegrip`. */
typedef ClampRegripCallbacks = {
  released:() -> Void,
  picked:() -> Void,
  ?reposition:() -> Skill
};

/** Release before retreating from clamped stock, then seal at the measured new grip without lifting it. */
class ClampRegrip implements Skill {
  final clamped:() -> Bool;
  final holding:() -> Bool;
  final oldTarget:() -> Transform3;
  final newTarget:() -> Transform3;
  final oldAxis:() -> Vec3;
  final newAxis:() -> Vec3;
  final released:() -> Void;
  final picked:() -> Void;
  final reposition:Null<() -> Skill>;
  var transfer:Null<Skill> = null;
  final lifecycle:SkillLifecycle = SkillLifecycle();
  var releasing:Bool = true;
  var relieving:Bool = false;

  /** Targets and normals are in the arm base frame; clamp ownership must come from physical feedback. */
  public function new(final runner:HandlingPlanRunner,
      feedback:ClampRegripFeedback,
      grips:ClampRegripGrips,
      callbacks:ClampRegripCallbacks) {
    if (runner == null || feedback == null || feedback.clamped == null || feedback.holding == null
      || grips == null || grips.oldTarget == null || grips.newTarget == null
      || grips.oldAxis == null || grips.newAxis == null
      || callbacks == null || callbacks.released == null || callbacks.picked == null) {
      throw "Clamp regrip needs measured ownership, tool feedback and both material grips";
    }
    this.clamped = feedback.clamped;
    this.holding = feedback.holding;
    this.oldTarget = grips.oldTarget;
    this.newTarget = grips.newTarget;
    this.oldAxis = grips.oldAxis;
    this.newAxis = grips.newAxis;
    this.released = callbacks.released;
    this.picked = callbacks.picked;
    this.reposition = callbacks.reposition;
  }

  public function start():Void {
    lifecycle.begin();
    releasing = true;
    relieving = false;
    transfer = null;
    try {
      if (!clamped() || !holding()) throw "Clamp regrip requires confirmed press ownership and an initial tool hold";
      final target = oldTarget();
      runner.motion.run(runner.program(target.translation(), false, target.rotation(), oldAxis(), true));
    } catch (failure:Exception) fail('$failure');
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      if (!clamped()) throw "Clamp regrip lost confirmed press ownership";
      final moving = transfer;
      if (moving != null) {
        switch moving.update(snapshot, durationSeconds) {
          case Succeeded:
            transfer = null;
            runner.motion.reset();
            beginPickup();
          case Failed(reason):
            throw "clamped tool transfer: " + reason;
          case Cancelled:
            cancel();
          case _:
        }
        return lifecycle.status();
      }
      runner.update(durationSeconds);
      final failure = runner.failure();
      if (failure != null) throw failure;
      if (runner.completed()) {
        if (releasing) {
          if (holding()) throw "Clamp regrip release did not clear its grasp sensor";
          released();
          releasing = false;
          final make = reposition;
          if (make != null) {
            final child = make();
            transfer = child;
            child.start();
          } else {
            beginPickup();
          }
        } else {
          if (!holding()) throw "Clamp regrip pickup did not confirm its new seal";
          if (!relieving) {
            // The press cannot move away from cup compression as a free pickup does.
            // Relieve that compression to the ordinary holding-clearance target before following.
            final target = newTarget();
            relieving = true;
            runner.motion.run(MotionProgram([
              MotionOp.MoveL(target, HandlingPlanRunner.FRAME, runner.contactSpeed, Blend.ExactStop,
                OrientationPolicy.Fixed)
            ]));
          } else {
            picked();
            lifecycle.succeed("new material grip sealed while the press carries the same stock");
          }
        }
      }
    } catch (failure:Exception) fail('$failure');
    return lifecycle.status();
  }

  function beginPickup():Void {
    final target = newTarget();
    runner.motion.run(runner.program(target.translation(), true, target.rotation(), newAxis(), false, false));
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    final moving = transfer;
    transfer = null;
    moving?.cancel();
    runner.abort();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();

  public function result():Null<SkillResult> return lifecycle.result();

  function fail(reason:String):Void {
    final moving = transfer;
    transfer = null;
    if (moving != null) {
      try moving.cancel() catch (cleanup:Exception) reason += "; cancelling transfer: " + '$cleanup';
    }
    try runner.abort() catch (cleanup:Exception) reason += "; aborting regrip: " + '$cleanup';
    lifecycle.fail(reason);
  }
}
