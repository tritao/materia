package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.CartesianCandidateSampler.LatticeCandidate;
import materia.motion.robot.ExternalAxisGrid.ExternalAxisRange;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Orientation lattice resolution and optional joint jump/interval bounds for `SerialCandidateSampler.sample`. */
typedef SerialSamplingOptions = {
  ?rollCount:Int,
  ?tiltRings:Int,
  ?azimuthCount:Int,
  ?maxJump:Array<Float>,
  ?jointBounds:{lower:Array<Float>, upper:Array<Float>}
}

/** Combined native serial-arm sampling, including model-derived external transforms. */
class SerialCandidateSampler {
  final model:SerialCellModel;
  final eaik:EaikAnalyticIk;
  final limits:mk_joint_lift_request;
  public function new(final group:KinematicGroup) {
    eaik = EaikAnalyticIk(group);
    model = SerialCellModel(group, Transform3.identity(), group.flangeTTcp);
    limits = new mk_joint_lift_request();
    limits.set_struct_size(mk_joint_lift_request.byteSize());
    limits.set_joint_count(group.group.count());
    for (i in 0...group.group.count()) {
      final bound = group.group.limitsOf(i);
      limits.set_lower(i, bound.lower);
      limits.set_upper(i, bound.upper);
      limits.set_periodic(i, group.external[i] ? 0 : 1);
    }
  }
  function labelled(candidates:Array<LatticeCandidate>):Array<LatticeCandidate> {
    for (candidate in candidates) candidate.labelArm(model.armIndices);
    return candidates;
  }
  public function sample(target:Transform3,
      seed:Array<Float>,
      freedom:OrientationPolicy,
      ranges:Array<ExternalAxisRange>,
      ?options:SerialSamplingOptions):Array<LatticeCandidate> {
    if (target == null) throw "Serial candidate sampling requires a target";
    final rollCount = options?.rollCount ?? 12;
    final tiltRings = options?.tiltRings ?? 3;
    final azimuthCount = options?.azimuthCount ?? 8;
    final maxJump = options?.maxJump;
    final jointBounds = options?.jointBounds;
    final planningSeed = ExternalAxisGrid.normalizeSeed(group, seed);
    var liftLimits = limits;
    if (maxJump != null || jointBounds != null) {
      if ((maxJump != null && maxJump.length != planningSeed.length) || (jointBounds != null
        && (jointBounds.lower == null || jointBounds.upper == null || jointBounds.lower.length != planningSeed.length
        || jointBounds.upper.length != planningSeed.length))) {
        throw "Serial jump bounds must match complete joints";
      }
      liftLimits = new mk_joint_lift_request();
      liftLimits.set_struct_size(mk_joint_lift_request.byteSize());
      liftLimits.set_joint_count(planningSeed.length);
      for (j in 0...planningSeed.length) {
        if (maxJump != null
          && (!Math.isFinite(maxJump[j]) || maxJump[j] <= 0)) {
          throw "Serial jump bounds must be finite and positive";
        }
        final bound = group.group.limitsOf(j);
        var lower = bound.lower;
        var upper = bound.upper;
        if (maxJump != null) {
          lower = Math.max(lower, planningSeed[j] - maxJump[j] - 1e-12);
          upper = Math.min(upper, planningSeed[j] + maxJump[j] + 1e-12);
        }
        if (jointBounds != null) {
          if (!Math.isFinite(jointBounds.lower[j]) || !Math.isFinite(jointBounds.upper[j]) || jointBounds.lower[j]
            > jointBounds.upper[j]) {
            throw "Serial joint bounds must be finite ordered intervals";
          }
          lower = Math.max(lower, jointBounds.lower[j]);
          upper = Math.min(upper, jointBounds.upper[j]);
        }
        // External cells are authored by ExternalAxisGrid. Its full range
        // must remain inside these native limits; forward pruning handles
        // cell-to-cell jumps after sampling without reindexing the grid.
        if (group.external[j]) {
          lower = bound.lower;
          upper = bound.upper;
        }
        if (lower > upper) return [];
        liftLimits.set_lower(j, lower);
        liftLimits.set_upper(j, upper);
        liftLimits.set_periodic(j, group.external[j] ? 0 : 1);
      }
    }
    final external = ExternalAxisGrid.describe(group, planningSeed, ranges);
    final orientation = OrientationLattice.describe(freedom, rollCount, tiltRings, azimuthCount);
    final centre = OrientationLattice.centre(target, freedom);
    final pose = new mk_analytic_pose();
    pose.set_struct_size(mk_analytic_pose.byteSize());
    final p = [centre.x, centre.y, centre.z];
    final r = [centre.qx, centre.qy, centre.qz, centre.qw];
    for (i in 0...3) pose.set_position(i, p[i]);
    for (i in 0...4) pose.set_quaternion(i, r[i]);
    final result = MotionKitNative.mk_create_eaik_candidate_batch(eaik.chain.solver,
      eaik.configuration.native,
      model.native,
      external,
      orientation,
      liftLimits,
      pose,
      planningSeed);
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'Native EAIK candidate generation failed: ${result.status}';
    }
    return labelled(NativeCandidateBatch.decode(result.out_batch,
      result.out_count,
      planningSeed.length,
      model.externalIndices.length));
  }
}
