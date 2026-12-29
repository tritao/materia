package materia.robot.manipulation;

import materia.kinematics.KinematicModel;
import materia.robot.model.FrameId;
import materia.robot.model.LinkId;
import materia.robot.model.RobotModel;
import materia.spatial.Transform3;

/**
 * An arm of a robot: the `KinematicGroup` of the joints from `baseLink` to
 * the link carrying the `flangeFrame`, with its mounted tool (`flangeTTcp`,
 * identity without one) and no work frame, so poses, Jacobians and IK
 * targets are in the base link's frame. Everything else (solving,
 * Jacobians, the swivel of a 7-DOF arm, a moving base) is the group's.
 */
class Manipulator extends KinematicGroup {

  public function new(robot:RobotModel,
      public final baseLink:LinkId,
      flangeFrame:FrameId,
      ?flangeTTcp:Transform3,
      ?compiled:KinematicModel,
      ?swivel:ArmSwivel,
      ?profile:materia.robot.profile.RobotProfile) {
    super(robot, baseLink, flangeFrame, null, flangeTTcp, {
      swivel: swivel,
      externalWeight: 0.3,
      compiled: compiled,
      profile: profile
    });
  }

  /** The same arm carrying a different tool; shares the compiled model. */
  public function withTool(flangeTTcp:Transform3):Manipulator return Manipulator(robot,
    baseLink,
    flangeFrame,
    flangeTTcp,
    model,
    swivel,
    profile);
}
