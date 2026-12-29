package materia.motion.robot;

import materia.motion.path.PoseDerivatives;
import materia.motion.path.PosePath;
import materia.motion.robot.AnalyticPathRefiner.RefinementTarget;
import materia.spatial.Transform3;

/** Task data from authored primitives, retaining both sides of path knots.
 * The path must already be expressed in the group's task reference frame. */
class PosePathRefinement {
  public function new(public final path:PosePath) {
    if (path == null || path.length() <= 0) throw "Refinement needs a nonempty pose path";
  }
  public function at(distance:Float):RefinementTarget {
    if (!Math.isFinite(distance)
      || distance < 0 || distance > path.length()) {
      throw "Refinement distance outside pose path";
    }
    final index = path.indexAfter(distance);
    var local = distance - path.startOf(index);
    final primitive = path.primitives[index];
    final policy = primitive.orientationPolicy();
    // The globally checked endpoint can subtract to slightly more than the
    // final primitive's length after accumulated floating-point additions.
    local = Math.min(primitive.length(), Math.max(0.0, local));
    // The authored primitive supplies an orientation centre even when rotation is free.
    final pose = primitive.waypointAt(local).pose;
    final outgoing = centreRates(pose, policy, primitive.derivativesAt(local));
    var incoming = outgoing;
    if (index > 0 && local == 0) {
      final previous = path.primitives[index - 1];
      incoming = centreRates(previous.endWaypoint().pose,
        previous.orientationPolicy(),
        previous.derivativesAt(previous.length()));
      for (axis in 0...3) {
        if (Math.abs(incoming.linear[axis] - outgoing.linear[axis]) > 1e-6
          || Math.abs(incoming.angular[axis] - outgoing.angular[axis])
          > 1e-6) {
          throw "Refinement must split or blend a task-velocity discontinuity";
        }
      }
    }
    return RefinementTarget(pose,
      policy,
      outgoing.linear.concat(outgoing.angular),
      outgoing.linearSecond.concat(outgoing.angularSecond),
      incoming.linearSecond.concat(incoming.angularSecond));
  }
  static function centreRates(pose:Transform3,
      policy:materia.motion.path.OrientationPolicy, rates:PoseDerivatives):PoseDerivatives {
    return switch policy {
      case Cone(axis, _):
        final projected = OrientationDifferential.cone(materia.spatial.Quat(pose.qx, pose.qy, pose.qz, pose.qw),
          rates.angular,
          rates.angularSecond,
          axis.components());
        PoseDerivatives(rates.linear, projected.velocity, rates.linearSecond, projected.acceleration);
      default:
        rates;
    };
  }

}
