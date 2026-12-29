package materia.robot.core;

import materia.robot.execution.ProcessChannelDeclaration;

/** Transport-independent description of a logical robot. */
class RobotDescription {
  public final links:Array<String>;
  public final joints:Array<String>;
  public final channels:Array<ProcessChannelDeclaration>;
  /** Joints that move with another joint, such as lead screws with their axes. */
  public final couplings:Array<CoupledJoint>;

  public function new(public final id:RobotId,
      public final name:String,
      links:Array<String>,
      joints:Array<String>,
      ?channels:Array<ProcessChannelDeclaration>,
      ?couplings:Array<CoupledJoint>) {
    this.links = links?.copy() ?? [];
    this.joints = joints?.copy() ?? [];
    this.channels = channels?.copy() ?? [];
    this.couplings = couplings?.copy() ?? [];
  }
}
