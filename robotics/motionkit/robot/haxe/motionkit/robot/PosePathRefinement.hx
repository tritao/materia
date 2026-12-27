package motionkit.robot;

import motionkit.path.PoseDerivatives;
import motionkit.path.PosePath;
import motionkit.robot.AnalyticPathRefiner.RefinementTarget;
import spatialkit.Transform3;

/** Task data from authored primitives, retaining both sides of path knots.
 * The path must already be expressed in the group's task reference frame. */
class PosePathRefinement {
  public final path:PosePath;
  public function new(path:PosePath) {
    if (path == null || path.length() <= 0) throw "Refinement needs a nonempty pose path";
    this.path = path;
  }
  public function at(distance:Float):RefinementTarget {
    if (!Math.isFinite(distance)
      || distance < 0 || distance > path.length()) {
      throw "Refinement distance outside pose path";
    }
    var index = path.indexAfter(distance), local = distance - path.startOf(index);
    var primitive = path.primitives[index], policy = primitive.orientationPolicy();
    // The globally checked endpoint can subtract to slightly more than the
    // final primitive's length after accumulated floating-point additions.
    local = Math.min(primitive.length(), Math.max(0.0, local));
    // The authored primitive supplies an orientation centre even when rotation is free.
    var pose = primitive.waypointAt(local).pose;
    var outgoing = centreRates(pose, policy, primitive.derivativesAt(local)), incoming = outgoing;
    if (index > 0 && local == 0) {
      var previous = path.primitives[index - 1];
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
    return new RefinementTarget(pose,
      policy,
      outgoing.linear.concat(outgoing.angular),
      outgoing.linearSecond.concat(outgoing.angularSecond),
      incoming.linearSecond.concat(incoming.angularSecond));
  }
  static function centreRates(pose:Transform3,
      policy:motionkit.path.OrientationPolicy, rates:PoseDerivatives):PoseDerivatives {
    return switch policy {
      case Cone(axis, _):
        var projected = OrientationDifferential.cone(new spatialkit.Quat(pose.qx, pose.qy, pose.qz, pose.qw),
          rates.angular,
          rates.angularSecond,
          axis.components());
        new PoseDerivatives(rates.linear, projected.velocity, rates.linearSecond, projected.acceleration);
      default:
        rates;
    };
  }

}
