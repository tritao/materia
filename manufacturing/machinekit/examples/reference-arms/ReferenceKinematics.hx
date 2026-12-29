import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.EaikKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Existing EAIK and DLS backends, preserving imperfect vendor geometry.
 * Numerical fallback is local and unlabelled; it does not promise all IK branches.
 */
class ReferenceKinematics extends ManipulatorKinematics {
  public final exact:Null<EaikKinematics>;
  public final unsupportedDiagnostic:Null<String>;
  public private(set) var numericFallbacks:Int = 0;

  public function new(group:KinematicGroup) {
    super(group);
    var solver:Null<EaikKinematics> = null;
    var diagnostic:Null<String> = null;
    try solver = EaikKinematics(group) catch (error:Exception) {
      final message = '$error';
      if (!message.startsWith("EAIK has no supported decomposition")) throw error;
      diagnostic = message;
    }
    exact = solver;
    unsupportedDiagnostic = diagnostic;
  }

  override public function fork():KinematicsSolver return ReferenceKinematics(manipulator);

  override public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    if (exact != null) {
      final solution = exact.solvePose(target, seed, tolerance, freedom);
      if (solution != null) return solution;
    }
    numericFallbacks++;
    return super.solvePose(target, seed, tolerance, freedom);
  }

  override public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:IkTolerance,
      ?freedom:OrientationPolicy):Array<Array<Float>> {
    if (exact != null) {
      final candidates = exact.sampleCandidates(target, maxCount, tolerance, freedom);
      if (candidates.length > 0) return candidates;
    }
    numericFallbacks++;
    return super.sampleCandidates(target, maxCount, tolerance, freedom);
  }
}
