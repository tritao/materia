package materia.robot.profile;

import materia.robot.model.JointId;

/** Authored fork-axis roles and application-level payload/lift envelope. */
class RobotForkConfiguration {
  public final tiltJointId:Null<JointId>;
  public final spreadJointId:Null<JointId>;

  public function new(public final liftJointId:JointId,
      public final maxMassKg:Float,
      public final maxLoadMomentKgMeters:Float,
      public final maxLiftHeightMeters:Float,
      ?tiltJointId:JointId,
      ?spreadJointId:JointId) {
    this.tiltJointId = tiltJointId;
    this.spreadJointId = spreadJointId;
  }
}
