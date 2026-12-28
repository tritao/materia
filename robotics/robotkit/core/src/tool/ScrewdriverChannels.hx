package robotkit.tool;

import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;

/** A driver stops spinning on any stop; vacuum keeps its screw through a commanded stop. */
class ScrewdriverChannels implements ToolChannels {

  public function new(public final start:String, public final direction:String, public final program:String,
      public final vacuum:String) {}

  public function declarations():Array<ProcessChannelDeclaration> return [
    ProcessChannelDeclaration(start, ProcessEventValue.Digital(false), false),
    ProcessChannelDeclaration(direction, ProcessEventValue.Digital(false), false),
    ProcessChannelDeclaration(program, ProcessEventValue.Analog(0), false),
    ProcessChannelDeclaration(vacuum, ProcessEventValue.Digital(false), SuctionChannels.KEEPS_ON_STOP)
  ];
}
