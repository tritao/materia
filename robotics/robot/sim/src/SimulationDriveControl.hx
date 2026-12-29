package materia.robot.simulation;

import RobotKitSimKit;
import materia.robot.simulation.Simulation.SimulationDifferentialDriveState;
import materia.robot.simulation.Simulation.SimulationOmniDriveState;

/** Wheel joint indices, geometry, and sign directions for differential-drive simulation. */
typedef DifferentialDriveSpec = {
  leftWheelJoint:Int,
  rightWheelJoint:Int,
  wheelRadius:Float,
  trackWidth:Float,
  leftDirection:Int,
  rightDirection:Int
}

/**
 * Native kinematic base drive, pose, velocity, and wrench queries for `Simulation`.
 */
class SimulationDriveControl {
  internal static function setDifferentialDrive(owner:Ownedrk_simulation,
      robotIndex:Int,
      spec:DifferentialDriveSpec):Void {
    final leftWheelJoint = spec.leftWheelJoint;
    final rightWheelJoint = spec.rightWheelJoint;
    final leftDirection = spec.leftDirection;
    final rightDirection = spec.rightDirection;
    if (leftWheelJoint < 0 || rightWheelJoint < 0) throw "Simulation.setDifferentialDrive requires wheel joint indices";
    final desc = new rk_simulation_differential_drive_desc();
    desc.set_struct_size(rk_simulation_differential_drive_desc.byteSize());
    desc.set_left_wheel_joint(leftWheelJoint);
    desc.set_right_wheel_joint(rightWheelJoint);
    desc.set_wheel_radius(spec.wheelRadius);
    desc.set_track_width(spec.trackWidth);
    if (Math.abs(leftDirection) != 1
      || Math.abs(rightDirection) != 1) {
      throw "Simulation.setDifferentialDrive wheel directions must be 1 or -1";
    }
    desc.set_reversed_wheels((leftDirection < 0 ? RobotKitSimKitConstants.RK_DRIVE_REVERSED_LEFT
      : 0) | (rightDirection < 0 ? RobotKitSimKitConstants.RK_DRIVE_REVERSED_RIGHT : 0));
    Simulation.check(RobotKitSimKit.rk_simulation_set_differential_drive(owner.borrow(), robotIndex, desc),
      "simulation.setDifferentialDrive");
  }

  internal static function differentialDriveState(owner:Ownedrk_simulation,
      robotIndex:Int):SimulationDifferentialDriveState {
    final state = new rk_simulation_differential_drive_state();
    state.set_struct_size(rk_simulation_differential_drive_state.byteSize());
    final result = RobotKitSimKit.rk_simulation_get_differential_drive_state(owner.borrow(), robotIndex, state);
    Simulation.check(result.status, "simulation.differentialDriveState");
    return SimulationDifferentialDriveState(enabled: state.get_enabled() != 0,
      x: state.get_x(),
      y: state.get_y(),
      yaw: state.get_yaw(),
      height: state.get_height(),
      leftWheelRate: state.get_left_wheel_rate(),
      rightWheelRate: state.get_right_wheel_rate());
  }

  internal static function setOmniDrive(owner:Ownedrk_simulation,
      robotIndex:Int,
      wheelJoints:Array<Int>,
      wheelAngles:Array<Float>,
      wheelRadius:Float,
      baseRadius:Float):Void {
    if (wheelJoints == null || wheelJoints.length != 3 || wheelAngles == null
      || wheelAngles.length != 3) {
      throw "Simulation.setOmniDrive requires three wheel joints and three wheel angles";
    }
    for (joint in wheelJoints) {
      if (joint < 0) throw "Simulation.setOmniDrive requires wheel joint indices";
    }
    final desc = new rk_simulation_omni_drive_desc();
    desc.set_struct_size(rk_simulation_omni_drive_desc.byteSize());
    for (index in 0...3) {
      desc.set_wheel_joints(index, wheelJoints[index]);
      desc.set_wheel_angles(index, wheelAngles[index]);
    }
    desc.set_wheel_radius(wheelRadius);
    desc.set_base_radius(baseRadius);
    Simulation.check(RobotKitSimKit.rk_simulation_set_omni_drive(owner.borrow(), robotIndex, desc),
      "simulation.setOmniDrive");
  }

  internal static function omniDriveState(owner:Ownedrk_simulation, robotIndex:Int):SimulationOmniDriveState {
    final state = new rk_simulation_omni_drive_state();
    state.set_struct_size(rk_simulation_omni_drive_state.byteSize());
    final result = RobotKitSimKit.rk_simulation_get_omni_drive_state(owner.borrow(), robotIndex, state);
    Simulation.check(result.status, "simulation.omniDriveState");
    return SimulationOmniDriveState(enabled: state.get_enabled() != 0,
      x: state.get_x(),
      y: state.get_y(),
      yaw: state.get_yaw(),
      height: state.get_height(),
      wheelRates: [for (index in 0...3) state.get_wheel_rates(index)]);
  }

  internal static function applyRobotForce(owner:Ownedrk_simulation,
      robotIndex:Int,
      force:Array<Float>,
      ?torque:Array<Float>):Void {
    final moment = torque ?? [0.0, 0.0, 0.0];
    if (force == null || force.length != 3
      || moment.length != 3) {
      throw "Simulation.applyRobotForce requires three-component force and torque";
    }
    final wrench = new rk_simulation_wrench();
    wrench.set_struct_size(rk_simulation_wrench.byteSize());
    for (axis in 0...3) {
      wrench.set_force(axis, force[axis]);
      wrench.set_torque(axis, moment[axis]);
    }
    Simulation.check(RobotKitSimKit.rk_simulation_apply_robot_force(owner.borrow(), robotIndex, wrench),
      "simulation.applyRobotForce");
  }

  internal static function robotPose(owner:Ownedrk_simulation,
      robotIndex:Int):{
        position:Array<Float>,
        rotation:Array<Float>
      } {
    final pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    final result = RobotKitSimKit.rk_simulation_get_robot_pose(owner.borrow(), robotIndex, pose);
    Simulation.check(result.status, "simulation.getRobotPose");
    return SimulationRobotDescBuilder.poseValue(pose);
  }

  internal static function robotBaseVelocity(owner:Ownedrk_simulation,
      robotIndex:Int):{
        linear:Array<Float>,
        angular:Array<Float>
      } {
    final twist = new rk_simulation_twist();
    twist.set_struct_size(rk_simulation_twist.byteSize());
    final result = RobotKitSimKit.rk_simulation_get_robot_base_velocity(owner.borrow(), robotIndex, twist);
    Simulation.check(result.status, "simulation.getRobotBaseVelocity");
    return {
      linear: [for (index in 0...3) twist.get_linear(index)],
      angular: [for (index in 0...3) twist.get_angular(index)]
    };
  }

  internal static function linkPose(owner:Ownedrk_simulation,
      robotIndex:Int,
      linkIndex:Int):{
        position:Array<Float>,
        rotation:Array<Float>
      } {
    final pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    final result = RobotKitSimKit.rk_simulation_get_link_pose(owner.borrow(), robotIndex, linkIndex, pose);
    Simulation.check(result.status, "simulation.getLinkPose");
    return SimulationRobotDescBuilder.poseValue(pose);
  }
}
