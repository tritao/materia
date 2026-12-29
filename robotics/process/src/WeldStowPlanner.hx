package materia.process;

import materia.motion.MotionOptions;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ProgramCompiler;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.JointRoute;
import materia.robot.manipulation.Manipulator;
import std.Int64;

/** Compile a live collision-checked return to the arm's CAD ready configuration. */
class WeldStowPlanner {
  /**
   * Plan a stow from the observed joint state to the zero-relative CAD ready posture.
   * The caller supplies clearance built from the current cell poses, including deposited beads.
   */
  public static function plan(arm:Manipulator,
      compiler:ProgramCompiler,
      clearance:ClearanceWorld,
      from:Array<Float>,
      to:Array<Float>):MotionProgram {
    if (arm == null || compiler == null || clearance == null || from == null || to == null
      || compiler.solver.jointCount() != arm.group.count() || from.length != arm.group.count() || to.length
      != from.length) {
      throw "Weld stow needs matching arm, compiler, live clearance and endpoint configurations";
    }
    final lower = [for (joint in 0...arm.group.count()) arm.group.limitsOf(joint).lower];
    final upper = [for (joint in 0...arm.group.count()) arm.group.limitsOf(joint).upper];

    function clearMove(start:Array<Float>, end:Array<Float>):Bool {
      if (clearance.violation(start) != null) return false;
      final program = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(end),
        MotionOptions(), Blend.ExactStop)]);
      var compiled:Null<materia.motion.robot.CompiledProgram> = null;
      try {
        compiled = compiler.compile(program, start, Int64.ofInt(1));
        for (block in compiled.blocks) {
          for (trajectory in block.plans) {
            final proof = materia.motion.robot.TrajectoryClearanceProof.run(clearance, trajectory, compiler.maxVelocity,
              false);
            if (!proof.closed
              || proof.failure != null) {
              throw "Weld stow trajectory has no continuous clearance certificate";
            }
          }
        }
        compiled.dispose();
        return true;
      } catch (_:Exception) {
        compiled?.dispose();
        return false;
      }
    }

    final route = JointRoute.plan(from, to, lower, upper, clearMove);
    return MotionProgram([for (index in 1...route.length) MotionOp.MoveJ(MoveTarget.JointTarget(route[index]),
      MotionOptions(),
      Blend.ExactStop)]);
  }
}
