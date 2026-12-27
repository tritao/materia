package motionkit.robot;

import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.PathRequest;
import motionkit.path.PoseMath;
import motionkit.path.PosePath;
import motionkit.planner.JointPathSamples;
import motionkit.robot.AnalyticPathRefiner.RefinementTarget;
import motionkit.robot.TrajectoryClearanceProof.ClearanceEvent;
import robotkit.manipulation.ClearanceViolation;

/** Reuse globally selected geometry for execution timing. No inverse solving or
 * fallback selection: a different task, grid or start must be selected again.
 * The checking planner still validates actual generated/timed trajectories. */
class SelectedJointPathPlanner implements JointPathPlanner {
  final solver:KinematicsSolver;
  final checking:JointPathPlanner;
  var records:Array<SelectedPath>;
  public function new(solver:KinematicsSolver,
      checking:JointPathPlanner,
      paths:Array<PosePath>,
      curves:Array<JointPathSamples>) {
    if (solver == null || checking == null || paths == null || curves == null || paths.length
      != curves.length) {
      throw "Selected path reuse requires kinematics, motion checking and aligned paths/curves";
    }
    this.solver = solver;
    this.checking = checking;
    records = [];
    for (i in 0...paths.length) {
      var path = paths[i], curve = curves[i];
      if (path == null || curve == null
        || curve.jointCount != solver.jointCount() || curve.start() != 0 || Math.abs(curve.end() - path.length())
        > 1e-12) {
        throw "Selected curve must cover its complete authored section";
      }
      var provider = new PosePathRefinement(path);
      records.push({
        frame: path.frameId,
        geometry: geometryOf(path),
        curve: copy(curve),
        tasks: [for (s in curve.s) snapshot(provider.at(Math.min(path.length(), s)))]
      });
    }
  }
  public function withConfiguration(configuration:motionkit.kinematics.SixAxisConfiguration):JointPathPlanner {
    var guard = new ConfigurationConstraint(solver, configuration);
    for (record in records) {
      for (q in record.curve.q) guard.require(q);
    }
    var pinned = new SelectedJointPathPlanner(solver, checking.withConfiguration(configuration), [], []);
    pinned.records = records;
    return pinned;
  }
  public function withSolver(solver:KinematicsSolver):JointPathPlanner {
    var worker = new SelectedJointPathPlanner(solver, checking.withSolver(solver), [], []);
    // Private snapshots are read-only; each returned curve is copied.
    worker.records = records;
    return worker;
  }
  public function allowsFreeStart():Bool return false;
  public function retreatTarget():Null<Array<Float>> return null;
  public function checkPathClearance(path:JointPathSamples,
      tolerance:Array<Float>):Bool return checking.checkPathClearance(path,
    tolerance);
  public function checkMotion(trajectory:motionkit.trajectory.Trajectory):Null<ClearanceViolation> return checking.checkMotion(trajectory);
  public function proveMotion(trajectory:motionkit.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof> return checking.proveMotion(trajectory,
    velocity,
    events,
    depthLimit);
  public function clearanceWorld():Null<robotkit.manipulation.ClearanceWorld> return checking.clearanceWorld();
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
    var geometry = geometryOf(path), provider = new PosePathRefinement(path);
    var mismatches:Array<String> = [];
    for (record in records) {
      var curve = record.curve;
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
        var authored = provider.at(Math.min(path.length(), curve.s[i])), stored = record.tasks[i];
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
        var actual = solver.forward(curve.q[i]);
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
      var result = new JointPathSamples(request.distances,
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
      new std.json.JsonField("frame", std.json.JsonValue.Text(path.frameId)),
      new std.json.JsonField("primitives",
        std.json.JsonValue.List([for (primitive in path.primitives) geometryPrimitive(primitive)]))
    ])));
  static function poseJson(p:spatialkit.Transform3):std.json.JsonValue
    return std.json.JsonValue.List([
      std.json.JsonValue.Number(p.x),
      std.json.JsonValue.Number(p.y),
      std.json.JsonValue.Number(p.z),
      std.json.JsonValue.Number(p.qx),
      std.json.JsonValue.Number(p.qy),
      std.json.JsonValue.Number(p.qz),
      std.json.JsonValue.Number(p.qw)
    ]);
  static function waypointJson(w:motionkit.path.PoseWaypoint):std.json.JsonValue
    return std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("pose", poseJson(w.pose)),
      new std.json.JsonField("positionTolerance", std.json.JsonValue.Number(w.positionTolerance)),
      new std.json.JsonField("orientationTolerance", std.json.JsonValue.Number(w.orientationTolerance))
    ]));
  static function geometryPrimitive(primitive:motionkit.path.PosePrimitive):std.json.JsonValue {
    switch primitive {
      case slice is motionkit.path.PoseSlice:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("type", std.json.JsonValue.Text("slice")),
          new std.json.JsonField("from", std.json.JsonValue.Number(slice.from)),
          new std.json.JsonField("to", std.json.JsonValue.Number(slice.to)),
          new std.json.JsonField("source", geometryPrimitive(slice.source))
        ]));
      case line is motionkit.path.PoseLine:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("type", std.json.JsonValue.Text("line")),
          new std.json.JsonField("start", waypointJson(line.start)),
          new std.json.JsonField("end", waypointJson(line.end)),
          new std.json.JsonField("policy", std.json.JsonValue.Text('${line.policy}')),
          new std.json.JsonField("rotationWeight", std.json.JsonValue.Number(line.rotationWeight)),
          new std.json.JsonField("feed", std.json.JsonValue.Number(line.feed))
        ]));
      case arc is motionkit.path.PoseArc:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("type", std.json.JsonValue.Text("arc")),
          new std.json.JsonField("start", waypointJson(arc.start)),
          new std.json.JsonField("via", waypointJson(arc.via)),
          new std.json.JsonField("end", waypointJson(arc.end)),
          new std.json.JsonField("policy", std.json.JsonValue.Text('${arc.policy}')),
          new std.json.JsonField("feed", std.json.JsonValue.Number(arc.feed)),
          new std.json.JsonField("radius", std.json.JsonValue.Number(arc.radius))
        ]));
      case weave is motionkit.path.PoseWeave:
        return std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("type", std.json.JsonValue.Text("weave")),
          new std.json.JsonField("base", geometryPrimitive(weave.base)),
          new std.json.JsonField("from", std.json.JsonValue.Number(weave.from)),
          new std.json.JsonField("to", std.json.JsonValue.Number(weave.to)),
          new std.json.JsonField("offset", std.json.JsonValue.Number(weave.offset)),
          new std.json.JsonField("pattern", std.json.JsonValue.Text('${weave.profile.pattern}')),
          new std.json.JsonField("amplitude", std.json.JsonValue.Number(weave.profile.amplitude)),
          new std.json.JsonField("period", std.json.JsonValue.Number(weave.profile.period)),
          new std.json.JsonField("hold", std.json.JsonValue.Number(weave.profile.hold)),
          new std.json.JsonField("total", std.json.JsonValue.Number(weave.total)),
          new std.json.JsonField("taper", std.json.JsonValue.Number(weave.taper)),
          new std.json.JsonField("phase", std.json.JsonValue.Number(weave.phase))
        ]));
      case _:
    }
    throw "Selected curve reuse requires a known pose primitive";
  }
  static function snapshot(task:RefinementTarget):RefinementTarget {
    return new RefinementTarget(task.pose, task.freedom, task.velocity, task.acceleration, task.accelerationBefore);
  }
  static function copy(curve:JointPathSamples):JointPathSamples {
    var result = new JointPathSamples(curve.s,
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
