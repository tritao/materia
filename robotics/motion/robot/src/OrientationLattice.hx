package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Native orientation cells, shared by geometric candidate families. */
class OrientationLattice {
  /** Align the cone axis while preserving the target's spin preference. */
  public static function centre(target:Transform3, freedom:OrientationPolicy):Transform3 {
    final task = ToolFreedom.of(target, freedom, 0.0);
    return switch freedom {
      case Cone(_, _):
        final original = Quat(target.qx, target.qy, target.qz, target.qw);
        final wanted = Quat(task.target.qx, task.target.qy, task.target.qz, task.target.qw);
        final z = Vec3(0, 0, 1);
        final from = original.rotate(z);
        final to = wanted.rotate(z);
        final dot = from.dot(to);
        final axis = from.cross(to);
        final length = axis.norm();
        final turn = if (length < 1e-12)(if (dot < 0) Quat.fromAxisAngle(original.rotate(Vec3(1,
          0, 0)), Math.PI) else Quat.identity()) else Quat.fromAxisAngle(axis,
          Math.atan2(length, dot));
        final q = turn.multiply(original);
        Transform3(target.x, target.y, target.z, q.x, q.y, q.z, q.w);
      default:
        target;
    };
  }
  public static function describe(freedom:OrientationPolicy,
      rollCount:Int = 12,
      tiltRings:Int = 3,
      azimuthCount:Int = 8):mk_orientation_lattice {
    if (rollCount <= 0
      || tiltRings <= 0 || azimuthCount <= 0) {
      throw "Orientation lattice requires positive resolutions";
    }
    final lattice = new mk_orientation_lattice();
    lattice.set_struct_size(mk_orientation_lattice.byteSize());
    lattice.set_roll_count(rollCount);
    lattice.set_tilt_rings(tiltRings);
    lattice.set_azimuth_count(azimuthCount);
    lattice.set_half_angle(0.0);
    switch freedom {
      case null | Fixed | Interpolated:
        lattice.set_mode(0);
      case FreeAboutTool:
        lattice.set_mode(1);
      case Cone(_, halfAngle):
        lattice.set_mode(2);
        lattice.set_half_angle(halfAngle);
      // A full sphere of tool axes, with independent spin about each axis,
      // covers SO(3). The authored rotation remains only the lattice centre.
      case Free:
        lattice.set_mode(2);
        lattice.set_half_angle(Math.PI);
    }
    return lattice;
  }
  public static function sample(target:Transform3,
      freedom:OrientationPolicy,
      rollCount:Int = 12,
      tiltRings:Int = 3,
      azimuthCount:Int = 8):Array<OrientationCell> {
    if (rollCount <= 0
      || tiltRings <= 0 || azimuthCount <= 0) {
      throw "Orientation lattice requires a target and positive resolutions";
    }
    final lattice = describe(freedom, rollCount, tiltRings, azimuthCount);
    final count = MotionKitNative.mk_orientation_lattice_count(lattice);
    if (count.status != TrajectoryCoreConstants.MK_OK) throw 'Invalid orientation lattice: ${count.status}';
    final pose = new mk_analytic_pose();
    pose.set_struct_size(mk_analytic_pose.byteSize());
    final centre = OrientationLattice.centre(target, freedom);
    final p = [centre.x, centre.y, centre.z];
    final r = [centre.qx, centre.qy, centre.qz, centre.qw];
    for (i in 0...3) pose.set_position(i, p[i]);
    for (i in 0...4) pose.set_quaternion(i, r[i]);
    final result = MotionKitNative.mk_sample_orientations(lattice, pose, count.out_count);
    if (result.status != TrajectoryCoreConstants.MK_OK) throw 'Orientation lattice sampling failed: ${result.status}';
    return [for (i in 0...result.out_count) {
      final cell = result.out_samples[i];
      OrientationCell(Transform3(cell.get_position(0),
        cell.get_position(1),
        cell.get_position(2),
        cell.get_quaternion(0),
        cell.get_quaternion(1),
        cell.get_quaternion(2),
        cell.get_quaternion(3)),
        cell.get_roll_index(),
        cell.get_tilt_index(),
        cell.get_azimuth_index());
    }];
  }
}
class OrientationCell {
  public function new(public final pose:Transform3, public final roll:Int, public final tilt:Int,
      public final azimuth:Int) {}
}
