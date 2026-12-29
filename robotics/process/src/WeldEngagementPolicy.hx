package materia.process;

import materia.motion.event.EventValue;
import materia.motion.program.InputPredicate;
import materia.motion.program.MotionOp;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.process.skill.WeldPlan.WeldParameters;
import materia.process.tool.WeldArcModel;

/** One process sequence shared by planned and observed welding motion owners. */
class WeldEngagementPolicy {
  public static inline final ARC_ESTABLISHED:String = "weld.arc_established";
  public static inline final IGNITION_TIMEOUT:Float = 2.0;

  public static function preparation(parameters:WeldParameters, channels:WelderChannels):Array<MotionOp> {
    return [
      MotionOp.SetOutput(channels.wireSpeed, EventValue.Analog(0)),
      MotionOp.SetOutput(channels.arc, EventValue.Digital(false)),
      MotionOp.SetOutput(channels.voltage, EventValue.Analog(parameters.voltage))
    ];
  }

  /** Recovery lights over deposited metal at minimum feed, without another pooling dwell. */
  public static function ignition(parameters:WeldParameters, channels:WelderChannels,
      recovering:Bool = false):Array<MotionOp> {
    final result:Array<MotionOp> = [
      MotionOp.SetOutput(channels.wireSpeed,
        EventValue.Analog(recovering ? WeldArcModel.MIN_WIRE_SPEED : parameters.wireSpeed)),
      MotionOp.SetOutput(channels.arc, EventValue.Digital(true)),
      MotionOp.WaitInput(ARC_ESTABLISHED, InputPredicate.Equals(EventValue.Digital(true)), IGNITION_TIMEOUT)
    ];
    if (!recovering && parameters.startDwell > 0) result.push(MotionOp.Dwell(parameters.startDwell));
    return result;
  }

  /** Fill the crater with the arc up, then stop wire before the motion owner's burnback lift. */
  public static function crater(parameters:WeldParameters, channels:WelderChannels):Array<MotionOp> {
    final result:Array<MotionOp> = [];
    if (parameters.craterDwell > 0) {
      result.push(MotionOp.SetOutput(channels.wireSpeed, EventValue.Analog(parameters.wireSpeed)));
      result.push(MotionOp.Dwell(parameters.craterDwell));
    }
    result.push(MotionOp.SetOutput(channels.wireSpeed, EventValue.Analog(0)));
    return result;
  }
}
