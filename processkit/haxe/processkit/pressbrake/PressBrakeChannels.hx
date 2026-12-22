package processkit.pressbrake;

import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;

/** Press-side process outputs. Ram travel is millimetres downward from measured top. */
class PressBrakeChannels {
  public static inline final FINGER_LEFT = "press.finger_left";
  public static inline final FINGER_RIGHT = "press.finger_right";
  public static inline final READY = "press.ready";
  public static inline final BACKGAUGE_IN_POSITION = "press.backgauge_in_position";
  public static inline final AT_TOP = "press.at_top";
  public static inline final CLAMPING = "press.clamping";
  public static inline final AT_BOTTOM = "press.at_bottom";
  public static inline final DECOMPRESSED = "press.decompressed";
  public static inline final EXTRACTION_READY = "press.extraction_ready";
  public static inline final ALARM = "press.alarm";
  public static inline final RAM_POSITION_MM = "press.ram_position_mm";
  /** Confirmed configured program index; -1 while no step is acknowledged. */
  public static inline final CONFIGURED_STEP = "press.configured_step";
  public static inline final REQUEST_STROKE = "robot.request_stroke";
  public static inline final REQUEST_CLAMP_ONLY = "robot.request_clamp_only";
  public static inline final REQUEST_OPEN = "robot.request_open";
  public static inline final PROGRAM_STEP = "robot.program_step";
  public static inline final CLEAR = "robot.clear";
  public static inline final HOLDING = "robot.holding";
  public static inline final FAULT_RESET = "robot.fault_reset";
  public static inline final SAFETY_READY = "robot.safety_ready";

  /** The robot requests a stroke; only the press controller commands the hydraulic valve. */
  public static function requestDeclarations():Array<ProcessChannelDeclaration> {
    var result = [
      for (id in [
        REQUEST_STROKE,
        REQUEST_CLAMP_ONLY,
        REQUEST_OPEN,
        CLEAR,
        HOLDING,
        FAULT_RESET,
        SAFETY_READY
      ]) new ProcessChannelDeclaration(id, Digital(false), true)
    ];
    result.push(new ProcessChannelDeclaration(PROGRAM_STEP, Analog(0), true));
    return result;
  }

  /**
   * Five discrete outputs carry the alarm code, least significant bit first, the encoding the CNC robot
   * interface uses for its alarm code.
   */
  public static function alarmCodeBits():Array<String> return [for (index in 0...5) 'press.alarm_code.bit$index'];

  public static function alarmCodeBit(code:Int, index:Int):Bool return (code & (1 << index)) != 0;

  /** The alarm code read back from its bits, or null when it names no alarm. */
  public static function alarmFromCode(code:Int):Null<PressBrakeAlarm> return switch code {
    case 0:
      PressBrakeAlarm.None;
    case 1:
      PressBrakeAlarm.ConflictingRequests;
    case 2:
      PressBrakeAlarm.Busy;
    case 3:
      PressBrakeAlarm.StrokeInterlock;
    case 4:
      PressBrakeAlarm.OpenInterlock;
    case 5:
      PressBrakeAlarm.SafetyInterlock;
    case 6:
      PressBrakeAlarm.InvalidFeedback;
    case 7:
      PressBrakeAlarm.ProgramChanged;
    case 8:
      PressBrakeAlarm.RegistrationLost;
    case 9:
      PressBrakeAlarm.RobotHoldLost;
    case 10:
      PressBrakeAlarm.PositioningLost;
    case 11:
      PressBrakeAlarm.ClampTimeout;
    case 12:
      PressBrakeAlarm.WithdrawalTimeout;
    case 13:
      PressBrakeAlarm.DepthTimeout;
    case 14:
      PressBrakeAlarm.DecompressionTimeout;
    case 15:
      PressBrakeAlarm.OpenTimeout;
    case 16:
      PressBrakeAlarm.PositionTimeout;
    case 17:
      PressBrakeAlarm.AxisMotionFailure;
    case 18:
      PressBrakeAlarm.InvalidProgramStep;
    case 19:
      PressBrakeAlarm.RuntimeFailure;
    case 20:
      PressBrakeAlarm.EventOverflow;
    case 21:
      PressBrakeAlarm.ExtractionTimeout;
    case 22:
      PressBrakeAlarm.ExtractionHoldLost;
    case _:
      null;
  };

  public static function declarations(extraction:Bool = false):Array<ProcessChannelDeclaration> {
    var result = [
      for (id in [
        READY,
        BACKGAUGE_IN_POSITION,
        AT_TOP,
        CLAMPING,
        AT_BOTTOM,
        DECOMPRESSED,
        FINGER_LEFT,
        FINGER_RIGHT
      ]) new ProcessChannelDeclaration(id, Digital(false), true)
    ];
    // A stopped controller reports a runtime alarm through the native safe-output image.
    result.push(new ProcessChannelDeclaration(ALARM, Digital(true), true));
    var stopped = alarmCode(RuntimeFailure), bits = alarmCodeBits();
    for (index in 0...bits.length)
      result.push(new ProcessChannelDeclaration(bits[index], Digital(alarmCodeBit(stopped, index)), true));
    result.push(new ProcessChannelDeclaration(RAM_POSITION_MM, Analog(0), true));
    result.push(new ProcessChannelDeclaration(CONFIGURED_STEP, Analog(-1), true));
    if (extraction) result.push(new ProcessChannelDeclaration(EXTRACTION_READY, Digital(false), true));
    return result;
  }

  /** Explicit protocol codes; enum declaration order is not a wire convention. */
  public static function alarmCode(alarm:PressBrakeAlarm):Int return switch alarm {
    case None:
      0;
    case ConflictingRequests:
      1;
    case Busy:
      2;
    case StrokeInterlock:
      3;
    case OpenInterlock:
      4;
    case SafetyInterlock:
      5;
    case InvalidFeedback:
      6;
    case ProgramChanged:
      7;
    case RegistrationLost:
      8;
    case RobotHoldLost:
      9;
    case PositioningLost:
      10;
    case ClampTimeout:
      11;
    case WithdrawalTimeout:
      12;
    case DepthTimeout:
      13;
    case DecompressionTimeout:
      14;
    case OpenTimeout:
      15;
    case PositionTimeout:
      16;
    case AxisMotionFailure:
      17;
    case InvalidProgramStep:
      18;
    case RuntimeFailure:
      19;
    case EventOverflow:
      20;
    case ExtractionTimeout:
      21;
    case ExtractionHoldLost:
      22;
  };
}
