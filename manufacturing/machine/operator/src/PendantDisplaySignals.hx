package materia.machine.operator;

/**
 * What the pendant's simulated display reads, by name: the driver (`PendantDisplayDriver`) asks for these signals and a model
 * binds each to the joint that feeds it (`ReferencePendant.displayBindings`).
 */
class PendantDisplaySignals {
  /** The source name a model gives a display that the pendant firmware's core fills. */
  public static inline final SOURCE:String = "pendant-oled";

  /** The axis selector: its detent index is the pendant's position (0 is OFF). */
  public static inline final AXIS:String = "axis";
  /** The step selector: its detent index is x1, x10 or x100. */
  public static inline final STEP:String = "step";
  /** The hand wheel's rotation; 400 counts per turn. */
  public static inline final WHEEL:String = "wheel";
  public static inline final WHEEL_ENABLE:String = "wheel-enable";
  /** The E-stop's head: pushed in, the chain is open. The pendant only reads it back; the chain itself is hard wired. */
  public static inline final ESTOP:String = "estop";
  public static inline final START:String = "start";
  public static inline final HOLD:String = "hold";
  public static inline final STOP:String = "stop";
  public static inline final F1:String = "f1";
  public static inline final F2:String = "f2";
  public static inline final F3:String = "f3";

  /** The source name of a key's LED; its output is the key's own signal name (`keys()`). */
  public static inline final LED_SOURCE:String = "pendant-led";

  /** The colour a key's LED lights in, as red, green and blue out of 255: the colour of its cap. */
  public static function ledColour(key:String):Array<Int> {
    if (key == START) return [60, 230, 90];
    if (key == HOLD) return [250, 210, 40];
    if (key == STOP) return [255, 60, 50];
    return [235, 240, 255];
  }

  /** The binding that names the joint a jog of the profile's axis `axisId` moves: a machine's pendant binds one per axis it has. */
  public static function jog(axisId:String):String return "jog:" + axisId;

  /** The keys in the order of PENDANT_STATE's button bits. */
  public static function keys():Array<String> return [START, HOLD, STOP, F1, F2, F3];
}
