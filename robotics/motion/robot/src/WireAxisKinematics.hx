package materia.motion.robot;

import materia.motion.axis.MotionAxis;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.RuledKinematics;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/**
 * Four logical tower axes over the model's actual carriages, motors and
 * followers. WireKinematics owns the line geometry and spring; this adapter
 * owns the model's joint scales, offsets, limits and coupling consistency.
 */
class WireAxisKinematics implements RuledKinematics {
  public final axes:Array<MotionAxis>;
  final derived:CouplingProjection;
  final couplings:CouplingProjection;
  final map:AffineJointMap;
  final home:Array<Float>;

  public function new(public final blueprint:MotionSystemBlueprint, public final wire:RuledKinematics,
      axisIds:Array<String>) {
    if (blueprint == null || wire == null || wire.jointCount() != 4 || axisIds == null || axisIds.length != 4)
      throw "Wire axis kinematics needs a model, geometry and four axes";
    final names = [for (joint in blueprint.model.joints) joint.name];
    final all = [for (axis in blueprint.axes) MotionAxis(axis, names)];
    axes = [];
    for (id in axisIds) {
      var found:Null<MotionAxis> = null;
      for (axis in all) {
        if (axis.id == id) found = axis;
      }
      if (found == null) throw 'Wire machine requires logical axis "$id"';
      if (axes.contains(found)) throw "Wire axes must be distinct";
      axes.push(found);
    }
    final used = Map<Int, Bool>();
    for (axis in axes) {
      for (joint in axis.jointIndices) {
        if (used.exists(joint)) throw "Wire axes cannot share a physical joint";
        used.set(joint, true);
      }
    }
    final ids = [for (joint in blueprint.model.joints) joint.id];
    final terms:Array<{leader:Int, follower:Int, ratio:Float, offset:Float}> = [];
    for (coupling in blueprint.model.couplings) {
      final leader = ids.indexOf(coupling.leader);
      final follower = ids.indexOf(coupling.follower);
      if (leader < 0 || follower < 0) throw "Wire model coupling references an unknown joint";
      terms.push({leader: leader, follower: follower, ratio: coupling.ratio, offset: coupling.offset});
    }
    couplings = CouplingProjection.of(terms, ids.length);
    derived = CouplingProjection.of([for (term in terms) if (!used.exists(term.follower)) term], ids.length);
    final core = wire.affineMap();
    if (core == null) throw "Wire geometry needs an affine station map";
    final localAxes = axes;
    final localDerived = derived;
    function initPlaced(values:Array<Float>, seed:Array<Float>):Array<Float> {
      final q = seed.copy();
      for (i in 0...4) localAxes[i].writeLogicalPosition(q, values[i]);
      localDerived.complete(q);
      return q;
    }
    final offsets = initPlaced(core.offsets, [for (_ in ids) 0.0]);
    final columns:Array<Array<Float>> = [];
    for (column in core.columns) {
      final values = [for (_ in ids) 0.0];
      for (i in 0...4) localAxes[i].writeLogicalDelta(values, column[i]);
      localDerived.complete(values, false);
      columns.push(values);
    }
    map = AffineJointMap(offsets, columns, null, null, RuledStations);
    home = initPlaced([for (axis in localAxes) axis.homePosition], [for (_ in ids) 0.0]);
  }

  public function jointCount():Int return blueprint.model.joints.length;
  public function fork():KinematicsSolver return this;
  public function affineMap():Null<AffineJointMap> return map;

  public function logical(q:Array<Float>):Array<Float> {
    if (q == null || q.length != jointCount()) throw "Wire machine joint count differs from its model";
    for (value in q) {
      if (!Math.isFinite(value)) throw "Wire machine joints must be finite";
    }
    return [for (axis in axes) axis.logicalPosition(q)];
  }

  function placed(values:Array<Float>, seed:Array<Float>):Array<Float> {
    final q = seed.copy();
    for (i in 0...4) axes[i].writeLogicalPosition(q, values[i]);
    derived.complete(q);
    return q;
  }

  public function forward(q:Array<Float>):Transform3 return wire.forward(logical(q));
  public function stationPoints(q:Array<Float>):Array<Float> return wire.stationPoints(logical(q));
  public function ruledProblem(q:Array<Float>):Null<String> return wire.ruledProblem(logical(q));
  public function linearSpanProblem(start:Array<Float>, end:Array<Float>):Null<String>
    return wire.linearSpanProblem(logical(start), logical(end));

  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    final values = wire.solvePose(target, logical(seed), tolerance, freedom);
    if (values == null) return null;
    for (i in 0...4) {
      if (values[i] < axes[i].lowerLimit - tolerance.position
        || values[i] > axes[i].upperLimit + tolerance.position) {
        return null;
      }
    }
    final q = placed(values, seed);
    final expected = q.copy();
    couplings.complete(expected);
    for (joint in 0...q.length) {
      var scale = 0.0;
      for (column in map.columns) scale += Math.abs(column[joint]);
      final allowed = tolerance.position * scale + 1e-9;
      final bounds = blueprint.model.joints[joint].limits;
      if (Math.abs(q[joint] - expected[joint]) > allowed
        || (bounds.lower < bounds.upper && (q[joint] < bounds.lower - allowed
        || q[joint] > bounds.upper + allowed))) {
        return null;
      }
    }
    return q;
  }

  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    if (maxCount < 0) throw "Wire candidate count must be nonnegative";
    if (maxCount == 0) return [];
    final q = solvePose(target, home, tolerance, freedom);
    return q == null ? [] : [q];
  }

  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);

  public function solveDifferential(q:Array<Float>,
      twist:Twist6, ?redundancyRate:Array<Float>, ?freedom:OrientationPolicy):Null<Array<Float>> {
    final rates = wire.solveDifferential(logical(q), twist, redundancyRate, freedom);
    if (rates == null) return null;
    final result = [for (_ in 0...jointCount()) 0.0];
    for (i in 0...4) axes[i].writeLogicalDelta(result, rates[i]);
    derived.complete(result, false);
    return result;
  }
}
