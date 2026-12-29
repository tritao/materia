package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.robot.manipulation.KinematicGroup;

/** Native external-cell product. Omitted axes are held at the sample's seed. */
class ExternalAxisGrid {
  static inline final STOP_ROUNDOFF_ABSOLUTE:Float = 1e-9;

  /** Snap solver/representation residue at a finite external-axis stop without accepting real overtravel. */
  static function withinLimits(value:Float,
      joint:Int, limits:materia.robot.model.JointLimits, admission:Float = 0.0):Float {
    if (limits.lower >= limits.upper) return value;
    if (Math.isFinite(limits.lower) && value < limits.lower) {
      final tolerance = Math.max(Math.max(STOP_ROUNDOFF_ABSOLUTE, admission),
        1e-12 * Math.max(1.0, Math.max(Math.abs(value), Math.abs(limits.lower))));
      if (limits.lower - value <= tolerance) return limits.lower;
      throw 'External joint $joint value $value is below planning limit ${limits.lower}';
    }
    if (Math.isFinite(limits.upper) && value > limits.upper) {
      final tolerance = Math.max(Math.max(STOP_ROUNDOFF_ABSOLUTE, admission),
        1e-12 * Math.max(1.0, Math.max(Math.abs(value), Math.abs(limits.upper))));
      if (value - limits.upper <= tolerance) return limits.upper;
      throw 'External joint $joint value $value is above planning limit ${limits.upper}';
    }
    return value;
  }

  /** Canonical IK seeds at an external stop. A nearest-step counter can report
   * half an emitted step outside the stop; admit only that model-derived cell.
   * This changes the search seed, never the physical observation, authored
   * search ranges, certified limits or runtime start-state acceptance. */
  public static function normalizeSeed(group:KinematicGroup, seed:Array<Float>):Array<Float> {
    if (group == null
      || seed == null || seed.length != group.group.count()) {
      throw "External grid requires a group and complete seed";
    }
    final result = seed.copy();
    for (joint in 0...result.length) {
      if (!Math.isFinite(result[joint])) throw 'External grid seed joint $joint must be finite';
      if (group.external[joint]) {
        final limits = group.group.limitsOf(joint);
        var admission = 0.0;
        if (limits.lower < limits.upper && (result[joint] < limits.lower || result[joint] > limits.upper)) {
          final load = materia.robot.model.DriveLoads.basicForAxis(group.robot, group.group.jointIds[joint]);
          if (load != null) admission = 0.5 * load.stepResolution();
        }
        result[joint] = withinLimits(result[joint], joint, limits, admission);
      }
    }
    return result;
  }

  public static function describe(group:KinematicGroup,
      seed:Array<Float>, ranges:Array<ExternalAxisRange>):mk_external_lattice {
    if (group == null || seed == null || seed.length != group.group.count()
      || ranges == null) {
      throw "External grid requires a group, complete seed and ranges";
    }
    final planningSeed = normalizeSeed(group, seed);
    final indices = [for (i in 0...group.group.count()) if (group.external[i]) i];
    final byJoint = Map<Int, ExternalAxisRange>();
    for (range in ranges) {
      if (range == null || range.joint < 0 || range.joint >= seed.length || !group.external[range.joint]
        || byJoint.exists(range.joint)) {
        throw "External grid ranges must name distinct external group joints";
      }
      byJoint.set(range.joint, range);
    }
    final native = new mk_external_lattice();
    native.set_struct_size(mk_external_lattice.byteSize());
    native.set_joint_count(seed.length);
    native.set_axis_count(indices.length);
    for (i in 0...indices.length) {
      final joint = indices[i];
      final range = byJoint.get(joint);
      var lower = range?.lower ?? planningSeed[joint];
      var upper = range?.upper ?? planningSeed[joint];
      final limits = group.group.limitsOf(joint);
      if (!Math.isFinite(lower) || !Math.isFinite(upper)) throw 'External grid range for joint $joint must be finite';
      if (limits.lower < limits.upper) {
        lower = withinLimits(lower, joint, limits);
        upper = withinLimits(upper, joint, limits);
      }
      if (lower > upper) throw 'External grid range for joint $joint is reversed after limit normalization';
      native.set_joint_indices(i, joint);
      native.set_point_counts(i, range?.points ?? 1);
      native.set_lower(i, lower);
      native.set_upper(i, upper);
    }
    return native;
  }
  public static function sample(group:KinematicGroup,
      seed:Array<Float>, ranges:Array<ExternalAxisRange>):Array<ExternalCell> {
    final planningSeed = normalizeSeed(group, seed);
    final native = describe(group, planningSeed, ranges);
    final indices = [for (i in 0...group.group.count()) if (group.external[i]) i];
    final size = MotionKitNative.mk_external_lattice_count(native);
    if (size.status != TrajectoryCoreConstants.MK_OK) throw "Invalid external grid dimensions or product overflow";
    final result = MotionKitNative.mk_sample_external_cells(native, planningSeed, size.out_count);
    if (result.status != TrajectoryCoreConstants.MK_OK) throw 'External grid sampling failed: ${result.status}';
    return [for (i in 0...result.out_count) {
      final cell = result.out_cells[i];
      ExternalCell([for (j in 0...seed.length) cell.get_joints(j)],
        [for (j in 0...indices.length) cell.get_coordinates(j)]);
    }];
  }
}
class ExternalAxisRange {
  public function new(public final joint:Int, public final lower:Float, public final upper:Float,
      public final points:Int) {
    if (points <= 0 || !Math.isFinite(lower) || !Math.isFinite(upper) || lower > upper || (points == 1 ? lower
      != upper : lower == upper)) {
      throw "External range requires finite bounds and positive nonduplicate sampling";
    }
  }
}
class ExternalCell {
  public function new(public final q:Array<Float>, public final coordinates:Array<Int>) {}
}
