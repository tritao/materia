package robotkit.tool;

/** One reading of a heater: what a `tool_heater` sensor frame carries. */
struct HeaterReading {
  /** The thermistor's temperature in degrees Celsius; 0 when it cannot be read (a fault says why). */
  public final celsius:Float;
  /**
   * Temperature target, 0 when off. For a sensorless virtual output this
   * legacy field carries the command in output units; celsius is zero and
   * atTarget is false. The wire plant owns its true temperature.
   */
  public final targetCelsius:Float;
  /** The fraction of the supply applied, 0 to 1. */
  public final duty:Float;
  /** The temperature is within the controller's band of a target above zero. */
  public final atTarget:Bool;
  /** A `HeaterSensor.faultMessage` code; 0 is none. */
  public final fault:Int;
}

/**
 * The `tool_heater` sensor: one frame of five values in a fixed order, so a reading is one consistent snapshot of
 * the controller. The controller owns the heater (PID, a runaway watchdog, a safe state): the host sets a target on
 * the heater's analog channel and reads this frame back.
 */
class HeaterSensor {
  public static inline final KIND:String = "tool_heater";
  public static inline final TEMPERATURE:Int = 0;
  public static inline final TARGET:Int = 1;
  public static inline final DUTY:Int = 2;
  public static inline final AT_TARGET:Int = 3;
  public static inline final FAULT:Int = 4;
  public static inline final COUNT:Int = 5;

  /** Fault codes, as the controller latches them: the numbers of `fault` in `robotkit/device_protocol/boards/heater.rs`. */
  public static inline final SENSOR_OPEN:Int = 1;
  public static inline final SENSOR_SHORT:Int = 2;
  public static inline final OVER_TEMPERATURE:Int = 3;
  public static inline final NOT_HEATING:Int = 4;
  public static inline final LEFT_BAND:Int = 5;
  public static inline final COLD_EXTRUSION:Int = 6;
  public static inline final INVALID:Int = 7;

  /** A heater that is off and has reported nothing yet. */
  public static function off():HeaterReading return new HeaterReading(celsius: 0, targetCelsius: 0, duty: 0,
    atTarget: false, fault: 0);

  public static function values(reading:HeaterReading):Array<Float> return [
    reading.celsius,
    reading.targetCelsius,
    reading.duty,
    reading.atTarget ? 1.0 : 0.0,
    reading.fault
  ];

  /** The fault code in words, or null for none. */
  public static function faultMessage(code:Int):Null<String> {
    if (code == 0) return null;
    if (code == SENSOR_OPEN) return "heater: the thermistor reads open (unplugged or broken)";
    if (code == SENSOR_SHORT) return "heater: the thermistor reads shorted";
    if (code == OVER_TEMPERATURE) return "heater: over temperature";
    if (code
      == NOT_HEATING) {
      return "heater: thermal runaway, it is not heating (the heater or thermistor is disconnected, or a draught takes the heat)";
    }
    if (code == LEFT_BAND) return "heater: thermal runaway, it left its target and did not come back";
    if (code
      == COLD_EXTRUSION) {
      return "heater: cold extrusion, the extruder pushed filament below the minimum temperature";
    }
    if (code == INVALID) return "heater: invalid configuration or command";
    return 'heater: unknown fault $code';
  }

  public static function reading(values:Array<Float>):HeaterReading {
    if (values == null || values.length != COUNT) throw 'A tool_heater frame has $COUNT values';
    return new HeaterReading(celsius: values[TEMPERATURE],
      targetCelsius: values[TARGET],
      duty: values[DUTY],
      atTarget: values[AT_TARGET] != 0.0,
      fault: values[FAULT].toInt());
  }

  /** Whether `values` is a well-formed frame: five finite values, a duty from 0 to 1, a flag of 0 or 1, a known fault code. */
  public static function valid(values:Array<Float>):Bool {
    if (values == null || values.length != COUNT) return false;
    for (value in values) {
      if (!Math.isFinite(value)) return false;
    }
    return values[TARGET] >= 0.0
      && values[DUTY] >= 0.0 && values[DUTY] <= 1.0 && (values[AT_TARGET] == 0.0 || values[AT_TARGET] == 1.0)
      && values[FAULT] == values[FAULT].toInt() && values[FAULT] >= 0.0 && values[FAULT] <= INVALID;
  }
}
