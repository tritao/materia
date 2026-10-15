import motionkit.robot.SeatingRecoveryPolicy;
import motionkit.robot.SeatingReapproach;
import motionkit.robot.ContactSeatParameters;
import motionkit.kinematics.Pose3;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

class SeatingRecoveryChecks {
  static function check(ok:Bool, message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void, message:String):Void {
    var failed = false; try action() catch (_:Dynamic) failed = true;
    check(failed, message);
  }
  public static function run():Void {
    // Entry-relative bounds must describe the same absolute window for every pose and approach direction.
    for (direction in [new Vec3(0,0,-1),new Vec3(1,2,-3).normalized()]) for (offset in [-0.002,0.0,0.0003]) {
      var goal = new Pose3(0.1,-0.2,0.3), entry = new Pose3(goal.x+direction.x*offset,goal.y+direction.y*offset,goal.z+direction.z*offset);
      var window = new motionkit.robot.SeatingForceWindow(goal,entry,direction,0.003,0.0005);
      check(Math.abs(window.lowerM+offset+0.003) < 1e-12 && Math.abs(window.upperM+offset-0.0005) < 1e-12,
        "Force regulation must preserve the original absolute search bounds in any approach frame");
    }
    rejects(() -> new motionkit.robot.SeatingForceWindow(new Pose3(),new Pose3(0,0,-0.0006),new Vec3(0,0,-1),0.003,0.0005),
      "An entry beyond the existing press endpoint must fail");
    rejects(() -> new motionkit.robot.SeatingForceWindow(new Pose3(),new Pose3(0,0,0.004),new Vec3(0,0,-1),0.003,0.0005),
      "An entry above the existing search region must fail");
    var search = new ContactSeatParameters(0.003, 0.002, 0.5, 0.0005, 0.02, 0.03, null, 0.0005);
    check(Math.abs(search.contactWindowSeconds-5.5) < 1e-12, "Contact acquisition must have a finite window derived from the bounded slow search");
    rejects(() -> new ContactSeatParameters(0.003, 1e-320, 0.5, 0.0005, 0.02, 0.03), "An overflowing contact-acquisition duration must fail");
    var policy = new SeatingRecoveryPolicy(2, 0.006, 0.02, 0.1, 0.03);
    var actual = new Transform3(new Vec3(0.2, -0.3, 0.1), Quat.fromRollPitchYaw(0.01, 0.02, 0.03));
    var target = new Transform3(new Vec3(0.202, -0.301, 0.1), Quat.fromRollPitchYaw(0.02, 0.01, 0.04));
    var grasp = new Transform3(new Vec3(0.01, 0.02, 0.04), Quat.fromRollPitchYaw(0.1, -0.2, 0.3));
    var tool = actual.compose(grasp), p = tool.translation, q = tool.rotation;
    var pose = new Pose3(p.x, p.y, p.z, q.x, q.y, q.z, q.w);
    var lift = new Vec3(0, 1, 1).normalized();
    var plan = new SeatingReapproach(policy, 1, pose, pose, actual, target, lift);
    var goal = new Transform3(new Vec3(plan.goal.x, plan.goal.y, plan.goal.z),
      new Quat(plan.goal.qx, plan.goal.qy, plan.goal.qz, plan.goal.qw));
    var recoveredMount = goal.compose(grasp.inverse());
    check(recoveredMount.translation.sub(target.translation).norm() < 1e-10 &&
      recoveredMount.rotation.angularDistance(target.rotation) < 1e-6, "Corrected tool must align the measured rigid grasp's full mount pose");
    var retract = new Vec3(plan.retract.x, plan.retract.y, plan.retract.z);
    var raised = new Vec3(plan.align.x, plan.align.y, plan.align.z);
    check(retract.sub(p).cross(lift).norm() < 1e-10 && retract.sub(p).dot(lift) >= policy.clearance-1e-10,
      "First recovery motion must clear the fixture along the approach without lateral correction");
    check(Math.abs(raised.dot(lift)-retract.dot(lift)) < 1e-10 &&
      raised.sub(goal.translation).dot(lift) >= policy.clearance-1e-10, "Alignment must stay above both old and corrected seats");
    check(new Quat(plan.retract.qx, plan.retract.qy, plan.retract.qz, plan.retract.qw).angularDistance(q) < 1e-6,
      "Retraction must preserve the grasp heading until clear");
    rejects(() -> new SeatingReapproach(policy, 3, pose, pose, actual, target, lift), "Attempts must stop at their authored budget");
    var distant = new Transform3(target.translation.add(new Vec3(0.1, 0, 0)), target.rotation);
    rejects(() -> new SeatingReapproach(policy, 1, pose, pose, actual, distant, lift), "An excessive tool-goal correction must fail");
    rejects(() -> new SeatingReapproach(policy, 2, new Pose3(), pose, actual, target, lift), "Later attempts must retain the ORIGINAL goal envelope");
    rejects(() -> new SeatingReapproach(policy, 1, pose, pose, null, target, lift), "Missing mount observations cannot authorize correction");
    rejects(() -> new SeatingRecoveryPolicy(0, 0.006, 0.004, 0.05, 0.03), "Recovery needs a finite attempt budget");
    rejects(() -> new SeatingRecoveryPolicy(2, Math.NaN, 0.004, 0.05, 0.03), "Invalid clearance must fail");
    rejects(() -> new SeatingRecoveryPolicy(2, 0.006, 0.004, Math.PI+0.1, 0.03), "Unbounded angular correction must fail");
    for (distance in [0.0, 1e-6, 0.002]) {
      var heading = new Transform3(new Vec3(distance, 0, 0), Quat.fromRollPitchYaw(0, 0, 0.03));
      var upright = new Pose3(0, 0, 0.04);
      var turn = new SeatingReapproach(policy, 1, upright, upright, Transform3.identity(), heading, new Vec3(0, 0, 1));
      switch turn.alignmentOp(0.02, 0.03, 0.0005, 0.02) {
        case FollowPath(path, _, feed, _):
          for (i in 0...101) {
            var distanceOnPath = i == 100 ? path.length() : path.length()*i/100;
            var rate = path.primitives[0].derivativesAt(distanceOnPath).angular;
            var speed = Math.sqrt(rate[0]*rate[0]+rate[1]*rate[1]+rate[2]*rate[2])*feed;
            check(speed <= 0.03+1e-10, "Pure and short-translation corrections must respect the angular feed bound throughout interpolation");
          }
        case _: throw "A rotated recovery must explicitly bound angular feed";
      }
    }
    rejects(() -> new SeatingRecoveryPolicy(2, 0.006, 0.004, 0.05, 0), "Recovery needs a positive angular feed bound");
    Sys.println("Seating recovery: rigid-grasp correction, clearance ordering, total envelope and attempt bounds passed.");
  }
}
