import TendingCyclePlan.TendingTransferRequest;
import TendingReach.TendingReachPose;
import TendingReach.TendingReachResult;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.motion.planner.PlannerSpace;
import materia.motion.planner.RrtConnect;
import materia.motion.planner.SavedPathValidation;
import materia.motion.robot.JointPathTiming;

/** Saved data proposes a solution; current targets and physical-state spaces decide whether it survives. */
class TendingReachReuse {
  static function frame(f:AssemblyFrame):Array<Float> return [f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw];
  public static function layoutKey(r:TendingReachResult):String return materia.project.CanonicalJson.write({
    cls: '${r.cls}',
    riser: r.riser,
    placement: frame(r.armPlacement),
    flange: frame(r.armBaseFlange),
    grasp: frame(r.grasp),
    park: r.parkPose,
    approach: r.handlingApproachMm,
    clearance: r.trayClearanceMm,
    table: frame(r.tableFrame),
    offset: r.tableOffset,
    width: r.tableWidth,
    depth: r.tableDepth,
    top: r.tableTop,
    trays: [for (t in r.trays) {
      id: t.id,
      at: frame(t.frame), pitchX: t.pitchX, pitchY: t.pitchY, width: t.width, depth: t.depth,
      slots: [for (s in t.slots) {
        row: s.row, column: s.column, at: frame(s.frame)
      }]
    }]
  });

  public static function validPosition(q:Array<Float>, count:Int):Bool {
    if (q == null || q.length != count) return false;
    for (v in q) {
      if (!Math.isFinite(v)) return false;
    }
    return true;
  }
  public static function findPose(r:TendingReachResult,
      pose:TendingPoses.TendingPose,
      tool:String):Null<TendingReachPose> {
    var result:Null<TendingReachPose> = null;
    for (p in r.poses) {
      if (TendingPoses.same(p.pose, pose) && p.tool == tool) {
        if (result != null) return null;
        result = p;
      }
    }
    return result;
  }
  /** Use the study's 1e-10 tolerances and its existing small-angle rotation residual. */
  public static function sameFrame(a:AssemblyFrame, b:AssemblyFrame):Bool {
    if (a == null || b == null) return false;
    for (v in frame(a).concat(frame(b))) {
      if (!Math.isFinite(v)) return false;
    }
    final an = a.qx * a.qx + a.qy * a.qy + a.qz * a.qz + a.qw * a.qw;
    final bn = b.qx * b.qx + b.qy * b.qy + b.qz * b.qz + b.qw * b.qw;
    if (Math.abs(an - 1) > 1e-4 || Math.abs(bn - 1) > 1e-4) return false;
    final dx = (a.x - b.x) / 1000;
    final dy = (a.y - b.y) / 1000;
    final dz = (a.z - b.z) / 1000;
    if (Math.sqrt(dx * dx + dy * dy + dz * dz) > 1e-10) return false;
    final error = [0.0, 0.0, 0.0];
    materia.kinematics.Rotations.logOfProduct([b.qx, b.qy, b.qz, b.qw], 0, [a.qx, a.qy, a.qz, a.qw], 0, error, 0, true);
    return Math.sqrt(error[0] * error[0] + error[1] * error[1] + error[2] * error[2]) <= 1e-10;
  }

  public static function sameRequest(a:TendingTransferRequest,
      b:TendingTransferRequest):Bool return TendingCyclePlan.sameRequest(a, b);
  public static function findRoute(r:TendingReachResult, request:TendingTransferRequest):Null<Array<Array<Float>>> {
    var result:Null<Array<Array<Float>>> = null;
    for (t in r.transfers) {
      if (sameRequest(t.request, request)) {
        if (result != null) return null;
        result = t.positions;
      }
    }
    return result;
  }
  public static function route(space:PlannerSpace,
      proposal:Null<Array<Array<Float>>>,
      from:Array<Float>,
      to:Array<Float>,
      timing:JointPathTiming):{
        positions:Null<Array<Array<Float>>>,
        reused:Bool,
        failure:Null<String>
      } {
    final problem = SavedPathValidation.failure(space, proposal, from, to);
    if (problem == null && proposal != null)
      return {positions: [for (q in proposal) q.copy()], reused: true, failure: null};
    final plan = RrtConnect(space, 17).plan(from, to);
    final positions = plan.waypoints == null ? null : timing.refine(space, plan.waypoints);
    return {
      positions: positions,
      reused: false,
      failure: if (plan.waypoints == null) plan.failure else if (positions == null) "uncertified planner edge" else null
    };
  }
}
