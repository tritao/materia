package materia.robot.manipulation;

import materia.robot.tool.Tool;
import materia.robot.tool.WorkpieceLoad;
import materia.spatial.Vec3;

/** Sample a joint path against a robot's static carried-load chart. Gravity
 * is in base -Z; acceleration and dynamic joint torques are outside this check. */
class PayloadChecker {
  public static inline final GRAVITY:Float = 9.80665;

  public static function checkPath(manipulator:Manipulator,
      tool:Tool,
      workpiece:Null<WorkpieceLoad>,
      chart:RobotLoadChart,
      waypoints:Array<Array<Float>>,
      maxJointStep:Float = 0.02):PayloadCheckResult {
    if (manipulator == null
      || tool == null || chart == null || waypoints == null || waypoints.length == 0 || !Math.isFinite(maxJointStep)
      || maxJointStep <= 0) {
      throw "Payload check requires a manipulator, tool, chart, path and positive joint step";
    }
    if (tool.flangeTTcp.translation().sub(manipulator.flangeTTcp.translation()).norm() > 1e-6
      || tool.flangeTTcp.rotation().angularDistance(manipulator.flangeTTcp.rotation())
      > 1e-6) {
      throw "Payload check tool TCP does not match the manipulator TCP";
    }
    var load = tool.massProperties;
    if (load == null) throw "Payload check requires the tool's centre of mass, not mass alone";
    if (workpiece != null) load = load.combined(workpiece.atFlange());
    final dof = manipulator.dofCount();
    for (waypoint in waypoints) {
      if (waypoint == null || waypoint.length != dof) throw "Payload path waypoint has the wrong joint count";
      for (value in waypoint) {
        if (!Math.isFinite(value)) throw "Payload path joint values must be finite";
      }
    }
    var checked = 0;
    for (segment in 0...waypoints.length) {
      final from = segment == 0 ? waypoints[0] : waypoints[segment - 1];
      final to = waypoints[segment];
      var steps = 1;
      if (segment > 0) {
        for (i in 0...dof) {
          steps = Math.max(steps,
            Math.ceil(Math.abs(to[i] - from[i]) / maxJointStep)).toInt();
        }
      }
      final firstStep = segment == 0 ? 0 : 1;
      final lastStep = segment == 0 ? 0 : steps;
      for (step in firstStep...(lastStep + 1)) {
        final fraction = step / steps;
        final q = [for (i in 0...dof) from[i] + (to[i] - from[i]) * fraction];
        final pose = manipulator.forwardKinematics(q);
        final limit = chart.limitsAt(q, pose);
        checked++;
        if (limit == null) {
          return PayloadCheckResult(false,
            segment,
            fraction,
            "Flange pose is outside the robot load chart",
            checked);
        }
        if (load.massKg > limit.maxMassKg + 1e-9) {
          return PayloadCheckResult(false,
            segment,
            fraction,
            'Carried mass ${load.massKg} kg exceeds ${limit.maxMassKg} kg',
            checked);
        }
        final offset = pose.transformVectorVec(load.centerOfMass);
        final gravity = Vec3(0, 0, -GRAVITY * load.massKg);
        final moment = offset.cross(gravity).norm();
        if (moment > limit.maxFlangeMomentNm + 1e-9) {
          return PayloadCheckResult(false,
            segment,
            fraction,
            'Flange gravity moment $moment Nm exceeds ${limit.maxFlangeMomentNm} Nm',
            checked);
        }
      }
    }
    return PayloadCheckResult(true, -1, 1.0, null, checked);
  }
}
