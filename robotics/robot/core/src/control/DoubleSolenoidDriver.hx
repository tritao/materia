package materia.robot.control;

import RobotKitRuntime;
import materia.robot.runtime.RobotRuntime;
import std.Int64;

/**
 * The controller's driver for a double-solenoid valve: a commanded spool side becomes coil outputs.
 * Energizing one coil shifts the spool, which stays latched when both coils are off. A `pulseNs` driver
 * energizes the coil for that long and lets the latch hold (a gripper); a zero-pulse driver holds the
 * coil while the side is commanded (a door or vise the PLC drives through its stroke). A safety stop
 * de-energizes both coils without moving the spool, and readiness afterwards does not shift it by itself.
 */
class DoubleSolenoidDriver {

  var commanded:Null<Bool> = null;
  var energized:Null<String> = null;
  var pulseEnds:Null<Int64> = null;

  public function new(public final coilA:String, public final coilB:String, public final pulseNs:Int = 0) {
    if (coilA == null || coilB == null || coilA == "" || coilA == coilB || pulseNs < 0)
      throw "A double-solenoid driver needs two distinct coils and a non-negative pulse";
  }

  /**
   * Drives the coils for `toA` (true: side A, false: side B, null: neither commanded) at owner time `nowNs`.
   */
  public function update(runtime:RobotRuntime, toA:Null<Bool>, nowNs:Int64):Void {
    final safety = runtime.snapshot().safety;
    if (safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) {
      deenergize(runtime);
      commanded = toA;
      return;
    }
    if (toA != commanded) {
      deenergize(runtime);
      commanded = toA;
      if (toA != null) {
        final coil = toA ? coilA : coilB;
        energized = coil;
        runtime.writeDigitalOutput(coil, true);
        pulseEnds = pulseNs > 0 ? Int64.add(nowNs, Int64.ofInt(pulseNs)) : null;
      }
    }
    final end = pulseEnds;
    if (end != null && Int64.compare(nowNs, end) >= 0) deenergize(runtime);
  }

  /** Both coils off and nothing commanded: the valve's de-energized, latched state. */
  public function reset(runtime:RobotRuntime):Void {
    deenergize(runtime);
    commanded = null;
  }

  function deenergize(runtime:RobotRuntime):Void {
    final coil = energized;
    if (coil != null) runtime.writeDigitalOutput(coil, false);
    energized = null;
    pulseEnds = null;
  }
}
