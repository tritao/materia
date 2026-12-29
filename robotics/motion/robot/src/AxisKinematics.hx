package materia.motion.robot;

import materia.motion.axis.MotionAxis;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** Exact Cartesian kinematics for an XYZ machine's logical axis mapping. */
class AxisKinematics implements KinematicsSolver {
  public final x:MotionAxis;
  public final y:MotionAxis;
  public final z:MotionAxis;
  final home:Array<Float>;
  /**
    The joints no axis owns that follow other joints (a CoreXY motor's pulley follows both axes): each is the sum
    of its couplings' terms, placed after the joints it follows.
   **/
  final derived:CouplingProjection;
  /** Every coupling between joints of the model, by index, for `solvePose`'s check that followers keep their ratio. */
  final couplingLeaders:Array<Int> = [];
  final couplingFollowers:Array<Int> = [];
  final couplingRatios:Array<Float> = [];
  final couplingOffsets:Array<Float> = [];

  public function new(public final blueprint:MotionSystemBlueprint,
      xAxisId:String = "x",
      yAxisId:String = "y",
      zAxisId:String = "z") {
    if (blueprint == null) throw "Axis kinematics needs a motion-system blueprint";
    final names = [for (joint in blueprint.model.joints) joint.name];
    final axes = [for (entry in blueprint.axes) MotionAxis(entry, names)];
    function required(id:String):MotionAxis {
      for (axis in axes) {
        if (axis.id == id) return axis;
      }
      throw 'Axis kinematics requires logical axis "$id"';
    }
    x = required(xAxisId);
    y = required(yAxisId);
    z = required(zAxisId);
    final used = Map<Int, Bool>();
    for (axis in [x, y, z]) {
      for (joint in axis.jointIndices) {
        if (used.exists(joint)) throw 'Axis kinematics maps joint $joint to more than one coordinate';
        used.set(joint, true);
      }
    }
    final ids = [for (joint in blueprint.model.joints) joint.id];
    final terms:Array<{leader:Int, follower:Int, ratio:Float, offset:Float}> = [];
    for (coupling in blueprint.model.couplings) {
      final leader = ids.indexOf(coupling.leader);
      final follower = ids.indexOf(coupling.follower);
      if (leader >= 0 && follower >= 0 && !used.exists(follower)) {
        terms.push({
          leader: leader,
          follower: follower,
          ratio: coupling.ratio,
          offset: coupling.offset
        });
      }
    }
    // Each derived joint after the derived joints it follows, so one pass completes them all (a cycle throws).
    derived = CouplingProjection.of(terms, ids.length);
    for (coupling in blueprint.model.couplings) {
      final leader = ids.indexOf(coupling.leader);
      final follower = ids.indexOf(coupling.follower);
      if (leader >= 0 && follower >= 0) {
        couplingLeaders.push(leader);
        couplingFollowers.push(follower);
        couplingRatios.push(coupling.ratio);
        couplingOffsets.push(coupling.offset);
      }
    }
    home = [for (_ in names) 0.0];
    x.writeLogicalPosition(home, x.homePosition);
    y.writeLogicalPosition(home, y.homePosition);
    z.writeLogicalPosition(home, z.homePosition);
  }

  public function jointCount():Int return blueprint.model.joints.length;

  var affine:Null<AffineJointMap> = null;

  /**
    The joints are exactly affine in the logical axes: each axis scales and offsets its joints and the followers sum
    their terms. Read the declared scales directly, without subtracting translated
    positions. A joint no axis owns and nothing drives (an extruder) stays zero.
   **/
  public function affineMap():Null<AffineJointMap> {
    if (affine != null) return affine;
    final count = jointCount();
    function placed(position:Array<Float>):Array<Float> {
      final joints = [for (_ in 0...count) 0.0];
      for (index in 0...3) [x, y, z][index].writeLogicalPosition(joints, position[index]);
      completeDerived(joints, true);
      return joints;
    }
    final origin = placed([0.0, 0.0, 0.0]);
    final columns = [for (axis in 0...3) {
      final delta = [for (_ in 0...count) 0.0];
      [x, y, z][axis].writeLogicalDelta(delta, 1.0);
      completeDerived(delta, false);
      delta;
    }];
    final forwardOrigin:Array<Float> = [];
    final forwardRows:Array<Array<Float>> = [];
    for (axis in [x, y, z]) {
      final row = [for (_ in 0...count) 0.0];
      row[axis.jointIndices[0]] = 1.0 / axis.jointScale(0);
      forwardRows.push(row);
      forwardOrigin.push(axis.logicalPosition(origin));
    }
    return affine = AffineJointMap(origin, columns, forwardOrigin, forwardRows);
  }

  public function forward(q:Array<Float>):Transform3 {
    requireJoints(q);
    return Transform3(x.logicalPosition(q), y.logicalPosition(q), z.logicalPosition(q));
  }

  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    if (target == null || tolerance == null) throw "Axis IK needs a pose and tolerance";
    requireJoints(seed);
    if (ToolFreedom.orientationError(Transform3(0, 0, 0),
      target,
      freedom ?? OrientationPolicy.Interpolated) > tolerance.orientation) {
      return null;
    }
    final logical = [target.x, target.y, target.z];
    final axes = [x, y, z];
    final result = seed.copy();
    for (index in 0...3) {
      final axis = axes[index];
      if (logical[index] < axis.lowerLimit - tolerance.position
        || logical[index] > axis.upperLimit + tolerance.position) {
        return null;
      }
      axis.writeLogicalPosition(result, logical[index]);
    }
    for (index in 0...result.length) {
      final bounds = blueprint.model.joints[index].limits;
      if (bounds.lower < bounds.upper && (result[index] < bounds.lower - tolerance.position
        || result[index] > bounds.upper + tolerance.position)) {
        return null;
      }
    }
    completeDerived(result, true);
    // A follower is the sum of its couplings' terms.
    final sums = [for (_ in 0...result.length) 0.0];
    final summed = [for (_ in 0...result.length) false];
    for (coupling in 0...couplingLeaders.length) {
      final follower = couplingFollowers[coupling];
      sums[follower] += couplingRatios[coupling] * result[couplingLeaders[coupling]] + couplingOffsets[coupling];
      summed[follower] = true;
    }
    for (index in 0...result.length) {
      if (summed[index]
        && Math.abs(result[index] - sums[index]) > tolerance.position) {
        return null;
      }
    }
    return result;
  }

  /** Logical axes have one solution per pose: the path follows point by point. */
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);

  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    if (maxCount < 0) throw "Axis IK candidate count must be non-negative";
    if (maxCount == 0) return [];
    final solution = solvePose(target, home, tolerance, freedom);
    return solution == null ? [] : [solution];
  }

  /** Nothing here changes once built. */
  public function fork():KinematicsSolver return this;

  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> {
    requireJoints(q);
    if (twist == null) throw "Axis differential IK needs a tool twist";
    // Every angular constraint has zero residual for a pure translation.
    // Avoid allocating a pose, twist array and freedom rows for each of the
    // three derivative jets at every Cartesian path sample.
    var needsProjection = twist.angularX != 0 || twist.angularY != 0 || twist.angularZ != 0;
    // Cone payloads still pass through their original validation even when
    // the requested angular rate is zero.
    if (freedom is Cone(_, _)) {
      needsProjection = true;
    }
    if (needsProjection) {
      final asked = twist.toArray();
      if (freedom is Cone(_, _)) {
        for (i in 3...6) asked[i] = 0.0;
      }
      for (row in ToolFreedom.twistRows(forward(q), freedom)) {
        var angular = 0.0;
        for (axis in 3...6) angular += row[axis] * asked[axis];
        if (Math.abs(angular) > 1e-12) return null;
      }
    }
    final result = [for (_ in 0...jointCount()) 0.0];
    x.writeLogicalDelta(result, twist.linearX);
    y.writeLogicalDelta(result, twist.linearY);
    z.writeLogicalDelta(result, twist.linearZ);
    completeDerived(result, false);
    return result;
  }

  /*
    Sets every joint no axis owns that follows others to the sum of its terms: positions with the terms' offsets, rates
    (`positions` false) without. They are held in dependency order, so one pass puts each after what it follows. A driven joint (an extruder) is set
    first, and its followers (the motor behind its gears) come out here.
  **/
  /** Shared read-only projection used when a process coordinate is written after IK. */
  public function derivedProjection():CouplingProjection return derived;

  public function completeDerived(q:Array<Float>, positions:Bool):Void {
    derived.complete(q, positions);
  }

  function requireJoints(q:Array<Float>):Void {
    if (q == null || q.length != jointCount()) throw 'Axis kinematics needs ${jointCount()} joint positions';
    for (value in q) {
      if (!Math.isFinite(value)) throw "Axis joints must be finite";
    }
  }
}
