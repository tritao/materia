import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.PoseMath;
import materia.spatial.Transform3;
import std.json.JsonObject;

/** The clear waypoints and the record of how they were found. */
typedef PortalWaypoints = {
  var points:Array<Array<Float>>;
  var report:JsonObject;
}

/** Explicit study waypoints in front of the machine; no fixture/axis changes. */
class OriginalPortalWaypoints {
  public static function generate(solvers:Map<String, ReferenceKinematics>,
      goals:Map<String, Array<Float>>,
      base:AssemblyFrame,
      worlds:Array<materia.robot.collision.CollisionClearance>):PortalWaypoints {
    final inverse = AssemblyFrames.inverse(base);
    final points:Array<Array<Float>> = [];
    final targets:Array<JsonObject> = [];
    for (channel in ["A", "B"]) {
      final solver = solvers.get(channel);
      final q = goals.get(channel);
      if (solver == null || q == null) {
        throw "Portal waypoints need a solver and a vise approach for channel "
          + channel;
      }
      final goal = solver.forward(q);
      final world = AssemblyFrames.compose(base,
        AssemblyFrame(goal.x, goal.y, goal.z, goal.qx, goal.qy, goal.qz, goal.qw));
      for (y in [-0.35, -0.5, -0.65]) {
        for (lift in [-0.1, 0.0, 0.1]) {
          final frame = AssemblyFrame(world.x, y, world.z + lift, world.qx, world.qy, world.qz, world.qw);
          final local = AssemblyFrames.compose(inverse, frame);
          final wanted = Transform3(local.x,
            local.y,
            local.z,
            local.qx,
            local.qy,
            local.qz,
            local.qw);
          final candidates = solver.sampleCandidates(wanted, 8, IkTolerance(1e-6, 1e-6, 400, 0.005));
          var accepted = 0;
          for (candidate in candidates) {
            var bounded = true;
            for (i in 0...6) {
              if (!Math.isFinite(candidate[i])
                || candidate[i] < -Math.PI || candidate[i] > Math.PI) {
                bounded = false;
              }
            }
            if (!bounded) continue;
            final actual = solver.forward(candidate);
            if (PoseMath.distance(actual,
              wanted) > 1e-6 || PoseMath.angle(actual, wanted) > 1e-6) {
              throw "Portal IK residual";
            }
            var clear = true;
            for (check in worlds) {
              if (check.violation(candidate) != null) {
                clear = false;
                break;
              }
            }
            if (clear) {
              points.push(candidate);
              accepted++;
            }
          }
          targets.push(StudyReport.row([
            "channel" => channel,
            "worldFrameMetres" => frame,
            "candidates" => candidates.length,
            "clearInFourOpenDoorStates" => accepted
          ]));
        }
      }
    }
    return {
      points: points,
      report: StudyReport.row([
        "points" => points,
        "targets" => targets,
        "scope"
          => "Explicit front-entry TCP waypoints, all IK candidates checked in all four open-door holding states. Every connecting path still requires continuous review."
      ])
    };
  }
}
