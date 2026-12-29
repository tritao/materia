package nativekit.sim;

import NativeKitSim;
import materia.spatial.Transform3;

/** Converts between `materia.spatial.Transform3` and the native `nksim_pose` FFI struct. */
class SimPoseNative {
  public static function toNative(pose:Transform3):nksim_pose {
    final value = new nksim_pose();
    value.set_struct_size(nksim_pose.byteSize());
    return writeNative(pose, value);
  }

  /** Writes the pose into an existing native value, so a caller that sends poses every tick can reuse one. */
  public static function writeNative(pose:Transform3, value:nksim_pose):nksim_pose {
    value.set_position(0, pose.x);
    value.set_position(1, pose.y);
    value.set_position(2, pose.z);
    value.set_rotation(0, pose.qx);
    value.set_rotation(1, pose.qy);
    value.set_rotation(2, pose.qz);
    value.set_rotation(3, pose.qw);
    return value;
  }

  public static function fromNative(value:nksim_pose):Transform3 return Transform3(value.get_position(0),
    value.get_position(1),
    value.get_position(2),
    value.get_rotation(0),
    value.get_rotation(1),
    value.get_rotation(2),
    value.get_rotation(3));
}
