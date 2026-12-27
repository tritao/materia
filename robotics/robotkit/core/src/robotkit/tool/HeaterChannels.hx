package robotkit.tool;

import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;

/**
 * The channels a heater is worked by: its target, in degrees Celsius, and optionally the part-cooling fan that blows on
 * it (a duty from 0 to 1). Both are zero when the outputs are made safe, so a fault or an emergency stop switches them
 * off. With openLoopFullScale the target is in the output's physical units,
 * command/full-scale is duty, and every stop drops the target to zero.
 * A temperature target keeps its value through a commanded stop or an aborted motion: pausing a print does not cool the
 * hotend, and a held temperature is the controller's to hold. The fan keeps its duty too.
 */
class HeaterChannels implements ToolChannels {
  public static inline final TARGET_KEEPS_ON_STOP:Bool = true;
  public static inline final FAN_KEEPS_ON_STOP:Bool = true;

  public final target:String;
  public final fan:Null<String>;
  /**
   * Null is a temperature controller; otherwise command/fullScale is duty.
   * Open-loop heat switches off on every stop, unlike a paused printer.
   */
  public final openLoopFullScale:Null<Float>;

  public function new(target:String, ?fan:String, ?openLoopFullScale:Float) {
    if (openLoopFullScale != null && (!(openLoopFullScale > 0) || !Math.isFinite(openLoopFullScale)))
      throw "An open-loop heater needs a positive finite full scale";
    if (fan != null && fan == target) throw "A heater's target and fan channels must be distinct";
    this.target = target;
    this.fan = fan;
    this.openLoopFullScale = openLoopFullScale;
  }

  public function declarations():Array<ProcessChannelDeclaration> {
    var result = [
      new ProcessChannelDeclaration(target, ProcessEventValue.Analog(0.0),
        openLoopFullScale == null && TARGET_KEEPS_ON_STOP)
    ];
    if (fan != null) result.push(new ProcessChannelDeclaration(fan, ProcessEventValue.Analog(0.0), FAN_KEEPS_ON_STOP));
    return result;
  }
}
