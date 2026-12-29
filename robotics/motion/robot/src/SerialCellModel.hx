package materia.motion.robot;

import MotionKitNative;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.LinkId;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Exports external space screws in the group's root frame, once per model. */
class SerialCellModel {
  public final native:mk_serial_cell_model;
  public final armIndices:Array<Int>;
  public final externalIndices:Array<Int>;
  public final armRoot:LinkId;

  public function new(final group:KinematicGroup, base:Transform3, tool:Transform3) {
    if (group == null
      || base == null || tool == null) {
      throw "Serial cell export requires group and analytic frame conventions";
    }
    armIndices = [for (i in 0...group.group.count()) if (!group.external[i]) i];
    externalIndices = [for (i in 0...group.group.count()) if (group.external[i]) i];
    if (armIndices.length != 6) throw "Serial cell export requires six arm joints";
    var root:Null<LinkId> = null;
    for (joint in group.pathJoints()) {
      if (joint.id == group.group.jointIds[armIndices[0]]) {
        root = joint.parent.id;
        break;
      }
    }
    if (root == null) throw "Serial cell export cannot locate its arm root";
    armRoot = root;
    native = new mk_serial_cell_model();
    native.set_struct_size(mk_serial_cell_model.byteSize());
    native.set_joint_count(group.group.count());
    native.set_arm_joint_count(6);
    native.set_external_count(externalIndices.length);
    for (i in 0...6) native.set_arm_joint_indices(i, armIndices[i]);
    final entries = Map<Int, {axis:Vec3, origin:Vec3, scope:Int, kind:Int}>();
    function collect(path:Array<Joint>, scope:Int):Void {
      var at = Transform3.identity();
      for (joint in path) {
        final frame = at.compose(Transform3.fromArrays(joint.parentFramePosition, joint.parentFrameRotation));
        if (joint.type != JointType.Fixed) {
          final index = group.group.jointIds.indexOf(joint.id);
          if (index < 0 || !group.external[index]) throw 'External cell path has unsupported joint ${joint.id}';
          final kind = switch joint.type {
            case JointType.Prismatic:
              0;
            case JointType.Revolute | JointType.Continuous:
              1;
            default:
              throw "External cell joint must be scalar";
          };
          final axis = frame.transformVectorVec(Vec3.fromArray(joint.axis)).normalized();
          final prior = entries.get(index);
          if (prior != null) {
            if (prior.kind != kind || prior.axis.sub(axis).norm() > 1e-8 || prior.origin.sub(frame.translation()).norm()
              > 1e-8) {
              throw "Shared external joint has inconsistent root geometry";
            }
            entries.set(index, {axis: prior.axis, origin: prior.origin, scope: 2, kind: prior.kind});
          } else {
            entries.set(index, {axis: axis, origin: frame.translation(), scope: scope, kind: kind});
          }
        }
        at = frame.compose(Transform3.fromArrays(joint.childFramePosition, joint.childFrameRotation).inverse());
      }
    }
    collect(KinematicGroup.walk(group.robot, group.rootLink, armRoot), 0);
    if (group.workFrame != null) {
      var link:Null<LinkId> = null;
      for (frame in group.robot.frames) {
        if (frame.id == group.workFrame) {
          link = frame.link.id;
          break;
        }
      }
      if (link == null) throw "Serial cell export cannot locate work frame";
      collect(KinematicGroup.walk(group.robot, group.rootLink, link), 1);
    }
    for (i in 0...externalIndices.length) {
      final joint = externalIndices[i];
      final entry = entries.get(joint);
      if (entry == null) throw "Serial cell export has an external joint outside base/work paths";
      native.set_external_joint_indices(i, joint);
      native.set_external_scopes(i, entry.scope);
      native.set_external_kinds(i, entry.kind);
      final axis = entry.axis.toArray();
      final origin = entry.origin.toArray();
      for (k in 0...3) {
        native.set_external_axes(3 * i + k, axis[k]);
        native.set_external_origins(3 * i + k, origin[k]);
      }
    }
    final zero = [for (_ in 0...group.group.count()) 0.0];
    final work = group.workPose(zero);
    final armBase = work.compose(group.linkPoses(zero, [armRoot])[0]).compose(base);
    final bp = armBase.positionArray();
    final wp = work.positionArray();
    final tp = tool.positionArray();
    final bq = armBase.rotationArray();
    final wq = work.rotationArray();
    final tq = tool.rotationArray();
    for (i in 0...3) {
      native.set_base_position(i, bp[i]);
      native.set_work_position(i, wp[i]);
      native.set_tool_position(i, tp[i]);
    }
    for (i in 0...4) {
      native.set_base_quaternion(i, bq[i]);
      native.set_work_quaternion(i, wq[i]);
      native.set_tool_quaternion(i, tq[i]);
    }
  }
}
