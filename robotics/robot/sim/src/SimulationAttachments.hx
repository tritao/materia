package materia.robot.simulation;

import NativeKitSim;
import RobotKitSimKit;
import materia.robot.runtime.NativeRuntimeEndpoint;
import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.runtime.RobotRuntime;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import nativekit.sim.MotionType;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;

/** Thread axis, pitch, limits, socket ratio, and compliance for a simulated screw joint. */
typedef ObjectScrewJointSpec = {
  axisPoint:Array<Float>,
  axis:Array<Float>,
  lead:Float,
  lowerLimit:Float,
  upperLimit:Float,
  socketRatio:Float,
  threadStiffness:Float,
  threadDampingRatio:Float,
  advanceArmature:Float
}

/**
 * Contact capture and runtime object/robot mounting helpers for `Simulation`.
 */
class SimulationAttachments {
  internal static function robotContacts(owner:Ownedrk_simulation, runtime:RobotRuntime):Array<RobotContact> {
    final native = runtime.endpoint as? NativeRuntimeEndpoint
      ?? throw Exception("Simulation contacts require NativeRuntimeEndpoint");
    final capture = RobotKitSimKit.rk_simulation_capture_robot_contacts(owner.borrow(),
      native.nativeHandle());
    Simulation.check(capture.status, "simulation.robotContacts");
    final contacts:Array<RobotContact> = [];
    final list = capture.out_list;
    {
      defer list.close();
      final countResult = RobotKitSimKit.rk_robot_contact_list_count(list.borrow());
      Simulation.check(countResult.status, "simulation.robotContacts.count");
      final stepResult = RobotKitSimKit.rk_robot_contact_list_step_index(list.borrow());
      Simulation.check(stepResult.status, "simulation.robotContacts.stepIndex");
      for (index in 0...countResult.out_count) {
        var value = new rk_robot_contact();
        value.set_struct_size(rk_robot_contact.byteSize());
        final result = RobotKitSimKit.rk_robot_contact_list_get(list.borrow(), index, value);
        Simulation.check(result.status, "simulation.robotContact");
        value = result.out_contact;
        contacts.push({
          linkIndex: value.get_link_index(),
          toolPieceIndex: value.get_tool_piece_index(),
          otherPieceIndex: value.get_other_piece_index(),
          otherObject: value.get_other_object().rawValue,
          distance: value.get_distance(),
          position: Vec3(value.get_position(0), value.get_position(1), value.get_position(2)),
          normal: Vec3(value.get_normal(0), value.get_normal(1), value.get_normal(2)),
          wrenchValid: value.get_wrench_valid() != 0,
          force: Vec3(value.get_force_on_link(0), value.get_force_on_link(1), value.get_force_on_link(2)),
          torque: Vec3(value.get_torque_on_link(0), value.get_torque_on_link(1), value.get_torque_on_link(2)),
          carriedObject: value.get_carried_object().rawValue,
          active: value.get_active() != 0,
          stepIndex: stepResult.out_step_index,
          otherKind: value.get_other_kind().rawValue,
          otherRobot: value.get_other_robot(),
          otherLink: value.get_other_link()
        });
      }
    }
    return contacts;
  }

  internal static function createObjectScrewJoint(owner:Ownedrk_simulation,
      session:SimSession,
      robotIndex:Int,
      spindleJointIndex:Int,
      member:nksim_body,
      screw:SimObject,
      spec:ObjectScrewJointSpec):nksim_joint {
    final axisPoint = spec.axisPoint;
    final axis = spec.axis;
    if (screw == null || screw.motion != MotionType.Dynamic || axisPoint == null || axisPoint.length != 3
      || axis == null || axis.length != 3) {
      throw "Screw joint needs a dynamic session screw and a world thread axis";
    }
    final desc = new rk_simulation_object_screw_desc();
    desc.set_struct_size(rk_simulation_object_screw_desc.byteSize());
    desc.set_robot_index(robotIndex);
    desc.set_spindle_joint_index(spindleJointIndex);
    desc.set_member_body(member);
    desc.set_screw_body(session.objectBody(screw));
    for (index in 0...3) {
      desc.set_axis_point(index, axisPoint[index]);
      desc.set_axis(index, axis[index]);
    }
    desc.set_lead(spec.lead);
    desc.set_lower_limit(spec.lowerLimit);
    desc.set_upper_limit(spec.upperLimit);
    desc.set_socket_ratio(spec.socketRatio);
    desc.set_thread_stiffness(spec.threadStiffness);
    desc.set_thread_damping_ratio(spec.threadDampingRatio);
    desc.set_advance_armature(spec.advanceArmature);
    final result = RobotKitSimKit.rk_simulation_create_object_screw_joint(owner.borrow(), desc);
    Simulation.check(result.status, "simulation.createObjectScrewJoint");
    return result.out_joint;
  }

  internal static function observeRobotMount(owner:Ownedrk_simulation, childRobotIndex:Int):RobotMountObservation {
    final observed = new rk_simulation_robot_mount_observation();
    observed.set_struct_size(rk_simulation_robot_mount_observation.byteSize());
    Simulation.check(RobotKitSimKit.rk_simulation_observe_robot_mount(owner.borrow(), childRobotIndex, observed).status,
      "simulation.observeRobotMount");
    final parent = observed.get_parent_pose();
    final root = observed.get_root_pose();
    final rawParentRobotIndex = observed.get_parent_robot_index();
    final parentRobotIndex:Null<Int> = rawParentRobotIndex == 0xffffffff
      ? null : rawParentRobotIndex;
    return {
      mounted: observed.get_mounted() != 0,
      parentRobotIndex: parentRobotIndex,
      rootLinkIndex: observed.get_child_root_link_index(),
      joint: observed.get_joint(),
      parentBody: observed.get_parent_body(),
      parentPose: SimulationRobotDescBuilder.poseValue(parent),
      rootPose: SimulationRobotDescBuilder.poseValue(root),
      simulationTime: observed.get_simulation_time(),
      stepIndex: observed.get_step_index()
    };
  }

  internal static function holdObjectOnLink(owner:Ownedrk_simulation,
      session:SimSession,
      linkBody:nksim_body,
      object:SimObject,
      robotIndex:Int,
      linkIndex:Int,
      relative:Transform3):Void {
    session.holdObject(object, linkBody, relative);
    Simulation.check(RobotKitSimKit.rk_simulation_bind_object_to_link(owner.borrow(),
      object.handle,
      robotIndex,
      linkIndex),
      "simulation.bindObjectToLink");
  }
}
