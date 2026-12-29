package materia.machine.milling;

import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.motion.ServoMotor;
import std.thread.Once;

/** Generic 1.1 kW spindle motor rated at 8000 rpm, limited to 10000 rpm. Ratings, inertia and envelope are assumed.
 * Its drive curve is explicit, so the spindle can use the standard motor/driver binding.
 */
class SpindleMotor extends ServoMotor {
  public static inline final POWER:Float = 1100;
  public function new(public final highVoltage:Bool = false) {
    final speed = 10000 * 2 * Math.PI / 60; // Independent assumed motor winding limit.
    final torque = POWER / (speed * 0.8);
    super({
      designation: highVoltage ? "GENERIC-HV-SPINDLE-1100W" : "GENERIC-SPINDLE-1100W",
      ratedTorque: torque,
      peakTorque: 2 * torque,
      ratedSpeed: speed * 0.8,
      maxSpeed: speed,
      rotorInertia: 0.001,
      encoderCounts: 4096,
      bodyDiameter: 90,
      bodyLength: 160,
      shaftDiameter: 20,
      shaftLength: 30,
      electrical: highVoltage ? ServoMotor.acWinding(torque, speed * 0.8) : {
        torqueConstant: 0.1 * Math.sqrt(3.0),
        backEmfConstant: 0.1,
        phaseResistance: 0.4,
        mechanicalEfficiency: 0.95
      }
    },
      Assumed);
  }
  static final spindleMotorRecipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return spindleMotorRecipe.get(() -> ComponentType("machinekit.milling.spindle-motor",
      [materia.machine.component.ComponentRecipeSupport.flag("highVoltage", false)],
      v -> SpindleMotor(v.boolean("highVoltage"))).numbered(v -> v.boolean("highVoltage")
      ? "SPINDLE-MOTOR-ASSUMED-1100W-HV" : "SPINDLE-MOTOR-ASSUMED-1100W-LV")
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("ratedPower", "W", POWER),
        materia.machine.component.Procurement.ProcurementCodec.requirement("maximumSpeed", "rpm", 10000),
        materia.machine.component.Procurement.ProcurementCodec.choice("highVoltage",
          v.boolean("highVoltage") ? "true" : "false")
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setBoolean("highVoltage",
    highVoltage).setToken("material",
    materialSpec());
}
