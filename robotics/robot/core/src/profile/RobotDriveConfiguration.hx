package materia.robot.profile;

import materia.robot.model.JointId;

/** Authored joint roles and geometry for a supported mobile drive layout. */
enum RobotDriveConfiguration {
  Differential(leftWheelJointId:JointId, rightWheelJointId:JointId, wheelRadius:Float, trackWidth:Float);
  Ackermann(steeringJointId:JointId,
    driveWheelJointId:JointId,
    wheelBase:Float,
    wheelRadius:Float,
    maxSteeringAngle:Float);
  /** Three wheel joints at 120-degree intervals; see materia.robot.autonomy.mobile.HolonomicDrive. */
  Holonomic(wheelJointIds:Array<JointId>, wheelRadius:Float, baseRadius:Float);
}
