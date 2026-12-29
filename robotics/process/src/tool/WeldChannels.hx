package materia.process.tool;

import materia.robot.tool.ToolChannels;

import materia.robot.execution.ProcessChannelDeclaration;

/**
 * The channels a welding torch is worked by, with their safe values and stop policy (`WeldChannelPolicy`): whatever stops
 * the robot, the arc goes off and the wire stops. Every torch tool a robot is set up with has them, so the runtime
 * enforces it for every way of running the robot.
 */
class WeldChannels implements ToolChannels {

  public function new(public final arc:String, public final wireSpeed:String, public final voltage:String,
      public final job:Null<String> = null) {}

  public function declarations():Array<ProcessChannelDeclaration> return WeldContract.declarations(arc,
    wireSpeed,
    voltage,
    job);
}
