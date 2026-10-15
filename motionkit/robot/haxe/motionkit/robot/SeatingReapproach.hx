package motionkit.robot;

import motionkit.kinematics.Pose3;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

/** Rigid grasp correction in the handling frame; retract before any lateral or angular correction. */
class SeatingReapproach {
  public final goal:Pose3;
  public final retract:Pose3;
  public final align:Pose3;
  /** Cap reorientation independently of its often tiny translation distance. */
  public function alignmentOp(linearSpeed:Float, angularSpeed:Float, positionTolerance:Float, angleTolerance:Float,
      ?measuredStart:Pose3):motionkit.program.MotionOp {
    if (!Math.isFinite(linearSpeed) || linearSpeed <= 0 || !Math.isFinite(angularSpeed) || angularSpeed <= 0)
      throw "Seating recovery needs finite positive alignment speeds";
    var from = measuredStart == null ? retract : measuredStart;
    if (motionkit.path.PoseMath.angle(from, align) == 0)
      return MoveL(align, HandlingPlanRunner.FRAME, linearSpeed, ExactStop, Interpolated);
    var start = new motionkit.path.PoseWaypoint(from, positionTolerance, angleTolerance);
    var end = new motionkit.path.PoseWaypoint(align, positionTolerance, angleTolerance);
    var line = new motionkit.path.PoseLine(start, end, Interpolated, 0.1, linearSpeed);
    // The angular derivative peaks at the midpoint for normalized-linear quaternion interpolation;
    // spherical interpolation has constant angular rate. This covers both PoseLine branches.
    var rate = line.derivativesAt(line.length()*0.5).angular;
    var peak = Math.sqrt(rate[0]*rate[0]+rate[1]*rate[1]+rate[2]*rate[2]);
    var feed = Math.min(linearSpeed, angularSpeed/peak);
    var limited = new motionkit.path.PoseLine(start, end, Interpolated, 0.1, feed);
    return FollowPath(new motionkit.path.PosePath(HandlingPlanRunner.FRAME, [limited]), HandlingPlanRunner.FRAME, feed, []);
  }
  public function new(policy:SeatingRecoveryPolicy, attempt:Int, original:Pose3, current:Pose3,
      actualMount:Transform3, targetMount:Transform3, lift:Vec3) {
    if (policy == null || original == null || current == null || actualMount == null || targetMount == null || lift == null)
      throw "Seating recovery needs measured mount frames and a tool pose";
    if (attempt < 1 || attempt > policy.maxAttempts) throw "Seating recovery attempt budget exhausted";
    var tool = new Transform3(new Vec3(current.x, current.y, current.z), new Quat(current.qx, current.qy, current.qz, current.qw));
    var corrected = targetMount.compose(actualMount.inverse()).compose(tool);
    var q = corrected.rotation, point = corrected.translation;
    goal = new Pose3(point.x, point.y, point.z, q.x, q.y, q.z, q.w);
    // Bound against the ORIGINAL request, so repeated corrections cannot walk out of the cell envelope.
    if (motionkit.path.PoseMath.distance(original, goal) > policy.maxTranslation ||
        motionkit.path.PoseMath.angle(original, goal) > policy.maxAngle)
      throw "Seating recovery exceeds its original-goal envelope";
    var axis = lift.normalized(), position = tool.translation;
    var height = Math.max(position.dot(axis), point.dot(axis)) + policy.clearance;
    var start = position.add(axis.scale(height - position.dot(axis)));
    var end = point.add(axis.scale(height - point.dot(axis)));
    retract = new Pose3(start.x, start.y, start.z, current.qx, current.qy, current.qz, current.qw);
    align = new Pose3(end.x, end.y, end.z, q.x, q.y, q.z, q.w);
  }
}
