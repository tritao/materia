package materia.robot.execution;

import RobotKitRuntime;
import std.Int64;

/** Publication-time stop support and executor clock policy. A disabled policy
 * is null; a present policy always requests a checked jerk-limited path clock.
 * The runtime certifies the actual published coefficients against drive limits.
 */
class PathClockPolicy {

  public function new(public final widthPeriods:Int, public final primaryDurationNs:Int64,
      public final derivativeMargin:Float, public final restartFromHeld:Bool = false) {
    if (widthPeriods < 1 || widthPeriods > 8192 || primaryDurationNs == null || Int64.compare(primaryDurationNs,
      Int64.ofInt(0)) <= 0 || !Math.isFinite(derivativeMargin) || derivativeMargin <= 0 || derivativeMargin
      >= 1) {
      throw "Path clock policy requires bounded width, positive primary duration and derivative reserve";
    }
  }

  public function nativeValue():rk_path_clock_policy {
    final value = new rk_path_clock_policy();
    value.set_width_periods(widthPeriods);
    value.set_primary_duration_ns(primaryDurationNs);
    value.set_derivative_margin(derivativeMargin);
    value.set_restart_from_held(restartFromHeld ? 1 : 0);
    return value;
  }
}
