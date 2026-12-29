package materia.robot.tool;

import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;

/** One logical jaw command. It defaults open on a fault and retains its value
 * through an ordinary stop so a stopped arm keeps the part it is carrying. */
class GripperChannels implements ToolChannels {
  public static inline final KEEPS_ON_STOP:Bool = true;

  public function new(public final channel:String) {
    if (channel == null || channel == "") throw "Gripper channel needs a name";
  }

  public function declarations():Array<ProcessChannelDeclaration> return [ProcessChannelDeclaration(channel,
    ProcessEventValue.Digital(false),
    KEEPS_ON_STOP)];
}
