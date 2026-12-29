package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.JointType;
import materia.robot.model.LinkId;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Immutable compiled 6R geometry, independent of recipe or arm dimensions. */
class EaikChain implements std.Disposable {
  public final armIndices:Array<Int>;
  public final armRoot:LinkId;
  public final chain:Manipulator;
  public final descriptor:mk_eaik_model;
  final owner:Ownedmk_eaik_handle;
  public var solver:mk_eaik_handle {
    get return owner.borrow();
  }
  public function dispose():Void owner.close();
  public function new(public final group:KinematicGroup) {
    if (group == null) throw "EAIK requires a compiled kinematic group";
    armIndices = [for (i in 0...group.group.count()) if (!group.external[i]) i];
    if (armIndices.length != 6) throw "EAIK requires six independent arm joints";
    var root:Null<LinkId> = null;
    for (joint in group.pathJoints()) {
      if (joint.id == group.group.jointIds[armIndices[0]]) {
        root = joint.parent.id;
        break;
      }
    }
    if (root == null) throw "EAIK cannot locate the arm root";
    armRoot = root;
    chain = Manipulator(group.robot,
      armRoot, group.flangeFrame, group.flangeTTcp, group.model, null, group.profile);
    if (chain.group.count() != 6) throw "EAIK external joints must lie upstream of the arm or on the workpiece";
    var at = Transform3.identity();
    final origins:Array<Vec3> = [];
    final axes:Array<Vec3> = [];
    for (joint in chain.pathJoints()) {
      final frame = at.compose(Transform3.fromArrays(joint.parentFramePosition, joint.parentFrameRotation));
      switch joint.type {
        case Revolute | Continuous:
          final i = axes.length;
          if (i >= 6 || joint.id
            != group.group.jointIds[armIndices[i]]) {
            throw "EAIK arm ordering differs from the compiled chain";
          }
          axes.push(frame.transformVectorVec(Vec3.fromArray(joint.axis)).normalized());
          origins.push(frame.translation());
        case Fixed:
        case _:
          throw "EAIK arm joints must be independent revolute joints";
      }
      at = frame.compose(Transform3.fromArrays(joint.childFramePosition, joint.childFrameRotation).inverse());
    }
    if (axes.length != 6) throw "EAIK needs six compiled revolute axes";
    final zero = chain.forwardKinematics([for (_ in 0...6) 0.0]);
    final p = [origins[0]];
    for (i in 1...6) p.push(origins[i].sub(origins[i - 1]));
    p.push(zero.translation().sub(origins[5]));
    descriptor = new mk_eaik_model();
    descriptor.set_struct_size(mk_eaik_model.byteSize());
    for (i in 0...6) {
      final v = axes[i].toArray();
      for (j in 0...3) descriptor.set_axes(3 * i + j, v[j]);
    }
    for (i in 0...7) {
      final v = p[i].toArray();
      for (j in 0...3) descriptor.set_displacements(3 * i + j, v[j]);
    }
    final r = zero.rotation().toColumnMajorMatrix();
    for (i in 0...9) descriptor.set_terminal_rotation(i, r[i]);
    final made = MotionKitNative.mk_eaik_create(descriptor);
    if (made.status != TrajectoryCoreConstants.MK_OK)
      throw 'EAIK has no supported decomposition for this compiled 6R chain (${made.status})';
    owner = made.out_solver;
  }
  public function localTarget(target:Transform3, seed:Array<Float>):mk_analytic_pose {
    if (seed == null
      || seed.length != group.group.count() || target == null) {
      throw "EAIK target requires a complete lattice cell";
    }
    final requested = Transform3.from(Vec3(target.x, target.y, target.z),
      Quat(target.qx, target.qy, target.qz, target.qw));
    final local = group.linkPoses(seed, [armRoot])[0].inverse().compose(requested).compose(chain.flangeTTcp.inverse());
    final record = new mk_analytic_pose();
    record.set_struct_size(mk_analytic_pose.byteSize());
    final p = local.positionArray();
    final q = local.rotationArray();
    for (i in 0...3) record.set_position(i, p[i]);
    for (i in 0...4) record.set_quaternion(i, q[i]);
    return record;
  }
}
