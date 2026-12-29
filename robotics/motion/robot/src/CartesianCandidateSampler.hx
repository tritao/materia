package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.path.OrientationPolicy;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** One native Cartesian orientation/branch/lift call, with model-derived limits. */
class CartesianCandidateSampler {
  public final analytic:CartesianAnalyticIk;
  final model:mk_serial_cell_model;
  final external:mk_external_lattice;
  final limits:mk_joint_lift_request;

  public function new(final group:KinematicGroup) {
    analytic = CartesianAnalyticIk(group);
    // The verified Cartesian descriptor includes every joint, including
    // leading axes marked external by the group classification.
    final count = group.group.count();
    model = new mk_serial_cell_model();
    model.set_struct_size(mk_serial_cell_model.byteSize());
    model.set_joint_count(count);
    model.set_arm_joint_count(count);
    model.set_external_count(0);
    model.set_base_quaternion(3, 1);
    model.set_work_quaternion(3, 1);
    model.set_tool_quaternion(3, 1);
    external = new mk_external_lattice();
    external.set_struct_size(mk_external_lattice.byteSize());
    external.set_joint_count(count);
    external.set_axis_count(0);
    limits = new mk_joint_lift_request();
    limits.set_struct_size(mk_joint_lift_request.byteSize());
    limits.set_joint_count(count);
    for (i in 0...count) {
      model.set_arm_joint_indices(i, i);
      final bound = group.group.limitsOf(i);
      limits.set_lower(i, bound.lower);
      limits.set_upper(i, bound.upper);
      limits.set_periodic(i, i >= 3 ? 1 : 0);
    }
  }
  public function sample(target:Transform3,
      seed:Array<Float>,
      freedom:OrientationPolicy,
      rollCount:Int = 12,
      tiltRings:Int = 3,
      azimuthCount:Int = 8):Array<LatticeCandidate> {
    if (target == null || seed == null
      || seed.length != group.group.count()) {
      throw "Cartesian candidate sampling requires a target and complete seed";
    }
    final orientation = OrientationLattice.describe(freedom, rollCount, tiltRings, azimuthCount);
    final centre = OrientationLattice.centre(target, freedom);
    final pose = new mk_analytic_pose();
    pose.set_struct_size(mk_analytic_pose.byteSize());
    final p = [centre.x, centre.y, centre.z];
    final r = [centre.qx, centre.qy, centre.qz, centre.qw];
    for (i in 0...3) pose.set_position(i, p[i]);
    for (i in 0...4) pose.set_quaternion(i, r[i]);
    final result = MotionKitNative.mk_create_cartesian_candidate_batch(analytic.nativeModel(),
      model,
      external,
      orientation,
      limits,
      pose,
      seed);
    if (result.status
      != TrajectoryCoreConstants.MK_OK) {
      throw 'Native Cartesian candidate generation failed: ${result.status}';
    }
    return NativeCandidateBatch.decode(result.out_batch, result.out_count, seed.length, 0);
  }
  public static function compactLengths(count:Int, joints:Int, externals:Int):{joints:Int, coordinates:Int} {
    if (count < 0
      || joints < 1 || joints > 64 || externals < 0 || externals > joints
      || count > (268435456 / Math.max(joints * 8,
      (externals + 5) * 4)).toInt()) {
      throw "Native candidate layer exceeds compact FFI array dimensions; streaming sampling is required";
    }
    return {joints: count * joints, coordinates: count * (externals + 5)};
  }
  public static function decodeCompact(joints:Array<Float>,
      wraps:Array<Int>,
      coordinates:Array<Int>,
      count:Int,
      jointCount:Int,
      externalCount:Int):Array<LatticeCandidate> {
    return [for (i in 0...count) {
      final jointOffset = i * jointCount;
      final cellOffset = i * (externalCount + 5);
      LatticeCandidate([for (j in 0...jointCount) joints[jointOffset + j]],
        [for (j in 0...jointCount) wraps[jointOffset + j]],
        [for (j in 0...externalCount) coordinates[cellOffset + j]],
        {
          roll: coordinates[cellOffset + externalCount],
          tilt: coordinates[cellOffset + externalCount + 1],
          azimuth: coordinates[cellOffset + externalCount + 2]
        },
        {
          branch: coordinates[cellOffset + externalCount + 3],
          singular: coordinates[cellOffset + externalCount + 4]
        });
    }];
  }
}
/** Orientation lattice cell indices for a sampled candidate. */
typedef LatticeCoordinates = {
  roll:Int,
  tilt:Int,
  azimuth:Int
}

/** IK branch, singularity status and optional six-axis configuration label. */
typedef LatticeBranchInfo = {
  branch:Int,
  singular:Int,
  ?singularityKnown:Bool,
  ?configuration:SixAxisConfiguration
}

class LatticeCandidate {
  public final roll:Int;
  public final tilt:Int;
  public final azimuth:Int;
  public final branch:Int;
  public final singular:Int;
  public final singularityKnown:Bool;
  var labelledConfiguration:Null<SixAxisConfiguration>;
  var armIndices:Null<Array<Int>>;
  public var configuration:Null<SixAxisConfiguration> {
    get {
      if (labelledConfiguration == null && armIndices != null) {
        labelledConfiguration = SixAxisConfiguration.of("EAIK",
          branch,
          [for (index in armIndices) q[index]]);
      }
      return labelledConfiguration;
    }
    set(value) {
      armIndices = null;
      labelledConfiguration = value;
      return value;
    }
  }
  /** Preserve native branch/joint evidence; materialize display labels and
   * turn arrays only when a pin, selected route or caller requests them. */
  public function labelArm(indices:Array<Int>):Void armIndices = indices;
  public function new(public final q:Array<Float>,
      public final wraps:Array<Int>,
      public final external:Array<Int>,
      orientation:LatticeCoordinates,
      branchInfo:LatticeBranchInfo) {
    this.roll = orientation.roll;
    this.tilt = orientation.tilt;
    this.azimuth = orientation.azimuth;
    this.branch = branchInfo.branch;
    this.singular = branchInfo.singular;
    this.singularityKnown = branchInfo.singularityKnown ?? true;
    this.configuration = branchInfo.configuration;
  }
}
