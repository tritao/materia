package materia.motion.robot;

import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.AnalyticPathRefiner.RefinementTarget;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;
import materia.robot.manipulation.ClearanceViolation;

/** Reuse globally selected geometry for execution timing. No inverse solving or
 * fallback selection: a different task, grid or start must be selected again.
 * The checking planner still validates actual generated/timed trajectories. */
class SelectedJointPathPlanner implements JointPathPlanner {
  var records:Array<SelectedPath>;
  public function new(final solver:KinematicsSolver,
      final checking:JointPathPlanner,
      paths:Array<PosePath>,
      curves:Array<JointPathSamples>) {
    if (solver == null || checking == null || paths == null || curves == null || paths.length
      != curves.length) {
      throw "Selected path reuse requires kinematics, motion checking and aligned paths/curves";
    }
    records = [];
    for (i in 0...paths.length) {
      final path = paths[i];
      final curve = curves[i];
      if (path == null || curve == null
        || curve.jointCount != solver.jointCount() || curve.start() != 0 || Math.abs(curve.end() - path.length())
        > 1e-12) {
        throw "Selected curve must cover its complete authored section";
      }
      final provider = PosePathRefinement(path);
      records.push({
        frame: path.frameId,
        geometry: geometryOf(path),
        curve: copy(curve),
        tasks: [for (s in curve.s) snapshot(provider.at(Math.min(path.length(), s)))]
      });
    }
  }
  public function withConfiguration(configuration:materia.motion.kinematics.SixAxisConfiguration):JointPathPlanner {
    final guard = ConfigurationConstraint(solver, configuration);
    for (record in records) {
      for (q in record.curve.q) guard.require(q);
    }
    final pinned = SelectedJointPathPlanner(solver, checking.withConfiguration(configuration), [], []);
    pinned.records = records;
    return pinned;
  }
  public function withSolver(solver:KinematicsSolver):JointPathPlanner {
    final worker = SelectedJointPathPlanner(solver, checking.withSolver(solver), [], []);
    // Private snapshots are read-only; each returned curve is copied.
    worker.records = records;
    return worker;
  }
  public function allowsFreeStart():Bool return false;
  public function retreatTarget():Null<Array<Float>> return null;
  public function checkPathClearance(path:JointPathSamples,
      tolerance:Array<Float>):Bool return checking.checkPathClearance(path,
    tolerance);
  public function checkMotion(trajectory:materia.motion
    .trajectory.Trajectory):Null<ClearanceViolation> return checking.checkMotion(trajectory);
  public function proveMotion(trajectory:materia.motion.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof> return checking.proveMotion(trajectory,
    velocity,
    events,
    depthLimit);
  public function clearanceWorld():Null<materia.robot.manipulation.ClearanceWorld> return checking.clearanceWorld();
  public function plan(path:PosePath,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<ClearanceViolation>):JointPathSamples {
    if (path == null
      || request == null || pinStart == false) {
      throw "Selected curve reuse requires its pinned execution start";
    }
    for (j in 0...request.startQ.length) {
      if (!Math.isFinite(request.startQ[j])
        || !Math.isFinite(request.maxJump[j]) || request.maxJump[j] <= 0 || !Math.isFinite(request.velocity[j])
        || request.velocity[j] <= 0) {
        throw "Selected curve execution requires finite start and positive limits";
      }
    }
    final geometry = geometryOf(path);
    final provider = PosePathRefinement(path);
    final mismatches:Array<String> = [];
    for (record in records) {
      final curve = record.curve;
      if (record.frame != path.frameId || record.geometry != geometry) continue;
      if (curve.s.length != request.distances.length
        || curve.jointCount != request.startQ.length || Math.abs(curve.end() - path.length()) > 1e-12) {
        mismatches.push('grid/count: retained=${curve.s.length}, requested=${request.distances.length}, lengths=${curve.end()}/${path.length()}');
        continue;
      }
      var matches = true;
      for (j in 0...curve.jointCount) {
        if (Math.abs(curve.q[0][j] - request.startQ[j]) > 1e-7) {
          mismatches.push('start joint $j: retained=${curve.q[0][j]}, requested=${request.startQ[j]}');
          matches = false;
        }
      }
      for (i in 0...curve.s.length) {
        if (!Math.isFinite(request.distances[i]) || Math.abs(curve.s[i] - request.distances[i]) > 1e-12) {
          matches = false;
          break;
        }
        final authored = provider.at(Math.min(path.length(), curve.s[i]));
        final stored = record.tasks[i];
        if (!StructuredJointPathPlanner.sameFreedom(authored.freedom,
          stored.freedom) || !StructuredJointPathPlanner.sameFreedom(authored.freedom,
          request.freedoms[i]) || PoseMath.distance(authored.pose,
          stored.pose) > 1e-12 || ToolFreedom.orientationError(authored.pose,
          stored.pose,
          authored.freedom) > 1e-10 || PoseMath.distance(authored.pose,
          request.poses[i]) > request.tolerance.position || ToolFreedom.orientationError(authored.pose,
          request.poses[i],
          authored.freedom) > request.tolerance.orientation) {
          matches = false;
        }
        for (axis in 0...6) {
          if (Math.abs(authored.velocity[axis] - stored.velocity[axis]) > 1e-9
            || Math.abs(authored.acceleration[axis] - stored.acceleration[axis]) > 1e-9
            || Math.abs(authored.accelerationBefore[axis] - stored.accelerationBefore[axis]) > 1e-9) {
            matches = false;
          }
        }
      }
      if (!matches) {
        if (mismatches.length == 0) mismatches.push("authored task or derivatives differ");
        continue;
      }
      for (i in 0...curve.q.length) {
        final actual = solver.forward(curve.q[i]);
        if (PoseMath.distance(actual, request.poses[i]) > request.tolerance.position
          || ToolFreedom.orientationError(actual,
          request.poses[i],
          request.freedoms[i]) > request.tolerance.orientation) {
          throw "Selected curve no longer satisfies execution kinematics";
        }
        if (i > 0) {
          for (j in 0...curve.jointCount) {
            if (Math.abs(curve.q[i][j] - curve.q[i - 1][j])
              > request.maxJump[j] + 1e-12) {
              throw "Selected curve exceeds execution continuity bounds";
            }
          }
        }
      }
      final result = JointPathSamples(request.distances,
        curve.q,
        curve.qPrime,
        curve.qDoublePrime,
        curve.qDoublePrimeBefore,
        curve.pieces);
      result.clearanceProof = curve.clearanceProof;
      return result;
    }
    throw "No retained selected curve matches the execution task, grid and start" + (mismatches.length
      == 0 ? " (authored geometry differs)" : ": " + mismatches.join("; "));
  }
  static function geometryOf(path:PosePath):String return std.json.Json
    .print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("frame", std.json.JsonValue.Text(path.frameId)),
      std.json.JsonField("primitives",
        std.json.JsonValue.List([for (primitive in path.primitives) geometryPrimitive(primitive)]))
    ])));
  static function poseJson(p:materia.spatial.Transform3):std.json.JsonValue
    return std.json.JsonValue.List([
      std.json.JsonValue.Number(p.x),
      std.json.JsonValue.Number(p.y),
      std.json.JsonValue.Number(p.z),
      std.json.JsonValue.Number(p.qx),
      std.json.JsonValue.Number(p.qy),
      std.json.JsonValue.Number(p.qz),
      std.json.JsonValue.Number(p.qw)
    ]);
  static function waypointJson(w:materia.motion.path.PoseWaypoint):std.json.JsonValue
    return std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("pose", poseJson(w.pose)),
      std.json.JsonField("positionTolerance", std.json.JsonValue.Number(w.positionTolerance)),
      std.json.JsonField("orientationTolerance", std.json.JsonValue.Number(w.orientationTolerance))
    ]));
  static function geometryPrimitive(primitive:materia.motion.path.PosePrimitive):std.json.JsonValue {
    switch primitive {
      case slice is materia.motion.path.PoseSlice:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("type", std.json.JsonValue.Text("slice")),
          std.json.JsonField("from", std.json.JsonValue.Number(slice.from)),
          std.json.JsonField("to", std.json.JsonValue.Number(slice.to)),
          std.json.JsonField("source", geometryPrimitive(slice.source))
        ]));
      case line is materia.motion.path.PoseLine:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("type", std.json.JsonValue.Text("line")),
          std.json.JsonField("start", waypointJson(line.start)),
          std.json.JsonField("end", waypointJson(line.end)),
          std.json.JsonField("policy", std.json.JsonValue.Text('${line.policy}')),
          std.json.JsonField("rotationWeight", std.json.JsonValue.Number(line.rotationWeight)),
          std.json.JsonField("feed", std.json.JsonValue.Number(line.feed))
        ]));
      case arc is materia.motion.path.PoseArc:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("type", std.json.JsonValue.Text("arc")),
          std.json.JsonField("start", waypointJson(arc.start)),
          std.json.JsonField("via", waypointJson(arc.via)),
          std.json.JsonField("end", waypointJson(arc.end)),
          std.json.JsonField("policy", std.json.JsonValue.Text('${arc.policy}')),
          std.json.JsonField("feed", std.json.JsonValue.Number(arc.feed)),
          std.json.JsonField("radius", std.json.JsonValue.Number(arc.radius))
        ]));
      case weave is materia.motion.path.PoseWeave:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("type", std.json.JsonValue.Text("weave")),
          std.json.JsonField("base", geometryPrimitive(weave.base)),
          std.json.JsonField("from", std.json.JsonValue.Number(weave.from)),
          std.json.JsonField("to", std.json.JsonValue.Number(weave.to)),
          std.json.JsonField("offset", std.json.JsonValue.Number(weave.offset)),
          std.json.JsonField("pattern", std.json.JsonValue.Text('${weave.profile.pattern}')),
          std.json.JsonField("amplitude", std.json.JsonValue.Number(weave.profile.amplitude)),
          std.json.JsonField("period", std.json.JsonValue.Number(weave.profile.period)),
          std.json.JsonField("hold", std.json.JsonValue.Number(weave.profile.hold)),
          std.json.JsonField("total", std.json.JsonValue.Number(weave.total)),
          std.json.JsonField("taper", std.json.JsonValue.Number(weave.taper)),
          std.json.JsonField("phase", std.json.JsonValue.Number(weave.phase))
        ]));
      case _:
    }
    throw "Selected curve reuse requires a known pose primitive";
  }
  static function snapshot(task:RefinementTarget):RefinementTarget {
    return RefinementTarget(task.pose, task.freedom, task.velocity, task.acceleration, task.accelerationBefore);
  }
  static function copy(curve:JointPathSamples):JointPathSamples {
    final result = JointPathSamples(curve.s,
      curve.q,
      curve.qPrime,
      curve.qDoublePrime,
      curve.qDoublePrimeBefore,
      curve.pieces);
    result.clearanceProof = curve.clearanceProof;
    return result;
  }
}
private typedef SelectedPath = {
  final frame:String;
  final geometry:String;
  final curve:JointPathSamples;
  final tasks:Array<RefinementTarget>;
}
