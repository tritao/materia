package materia.robot.tool;

import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;

/**
 * The channel a suction tool is worked by, with its safe value and stop policy. It keeps its output through a commanded
 * stop or an aborted motion, so a robot that stops (or whose base arrives somewhere) does not drop what it holds; a
 * fault or an emergency stop still takes it to off. The opposite of a welder's (`WeldChannels`).
 */
class SuctionChannels implements ToolChannels {
  public static inline final KEEPS_ON_STOP:Bool = true;

  public function new(public final channel:String) {}

  public function declarations():Array<ProcessChannelDeclaration> return [ProcessChannelDeclaration(channel,
    ProcessEventValue.Digital(false),
    KEEPS_ON_STOP)];
}
