package materia.robot.tool;

/** Device-neutral sensor units: Nm, radians, rad/s, mm, phase, result and digital vacuum. */
class ScrewdriverContract {
  public static inline final SENSOR_KIND:String = "tool_screwdriver";
  public static inline final TORQUE:Int = 0;
  public static inline final ANGLE:Int = 1;
  public static inline final SPEED:Int = 2;
  public static inline final STROKE:Int = 3;
  public static inline final PHASE:Int = 4;
  public static inline final RESULT:Int = 5;
  public static inline final VACUUM:Int = 6;
  public static inline final SENSOR_COUNT:Int = 7;
  public static inline final IDLE:Int = 0;
  public static inline final ENGAGE:Int = 1;
  public static inline final RUN_DOWN:Int = 2;
  public static inline final SNUG:Int = 3;
  public static inline final FINAL:Int = 4;
  public static inline final COMPLETE:Int = 5;
  public static inline final NONE:Int = 0;
  public static inline final OK:Int = 1;
  public static inline final NO_SCREW:Int = 2;
  public static inline final NO_START:Int = 3;
  public static inline final CROSS_THREAD:Int = 4;
  public static inline final STRIPPED:Int = 5;
  public static inline final EARLY_HIGH_TORQUE:Int = 6;
  public static inline final ANGLE_OUT_OF_WINDOW:Int = 7;
  public static inline final RUN_DOWN_TOO_LONG:Int = 8;
  public static inline final SCREW_LOST:Int = 9;
  /** Finite physical values, integral known phase/result codes and a digital vacuum flag. */
  public static function valid(values:Array<Float>):Bool {
    if (values == null || values.length != SENSOR_COUNT) return false;
    for (value in values) {
      if (!Math.isFinite(value)) return false;
    }
    return values[TORQUE] >= 0
      && values[ANGLE] >= 0 && values[STROKE] >= 0 && values[PHASE] == Math.floor(values[PHASE])
      && values[PHASE] >= IDLE && values[PHASE] <= COMPLETE && values[RESULT] == Math.floor(values[RESULT])
      && values[RESULT] >= NONE && values[RESULT] <= SCREW_LOST && (values[VACUUM] == 0 || values[VACUUM] == 1);
  }
}
