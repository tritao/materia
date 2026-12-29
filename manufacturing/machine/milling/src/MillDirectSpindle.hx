package materia.machine.milling;

import materia.machine.assembly.MachineAssembly;

/** Direct-drive BT30 spindle (DRILL_TAP_PLAN.md DT-D2, DT4): the shared BT30 cartridge envelope and drawbar
 * internals, a hollow-shaft spindle servo coupled straight to the rotor, and the release cylinder on the motor's
 * rear with a rotary-union position above it for through-spindle coolant (DT-D5). The encoder sits on the spindle
 * through a torsionally stiff coupling, which gives orientation and rigid tapping.
 *
 * Heights are from the gauge line, mm.
 */
class MillDirectSpindle implements MillSpindlePackage {
  /** Head block that clamps the cartridge; the motor stands on its own adapter above it. */
  public static inline final HEAD_HEIGHT:Float = 170;
  public static inline final ADAPTER_FLANGE:Float = 252;
  public static inline final COUPLING_BOTTOM:Float = 248;
  public static inline final COUPLING_TOP:Float = 318;
  public static inline final COUPLING_RADIUS:Float = 31.5;
  /** Motor mounting face. */
  public static inline final FACE:Float = 330;
  public static inline final MOTOR_TOP:Float = FACE + 330;
  public static inline final DRAWBAR_TOP:Float = MOTOR_TOP + 6;
  public static inline final CYLINDER_BOTTOM:Float = MOTOR_TOP + 2;
  /** Piston rod tip to drawbar top when clamped. */
  public static inline final RELEASE_GAP:Float = 2;
  public static inline final PISTON_BOTTOM:Float = CYLINDER_BOTTOM + 18;
  /** Drawbar travel that releases the tool, as in the belt head. */
  public static inline final DRAWBAR_STROKE:Float = 4.5;

  public final motor:MillSpindleServo;

  public function new() motor = MillSpindleServo();

  public function seat():Float return Bt30Cartridge.SEAT;

  public function diameter():Float return Bt30Cartridge.DIAMETER;

  public function headHeight():Float return HEAD_HEIGHT;

  public function maximumRpm():Float return MillSpindleServo.MAX_RPM;

  public function assembly(l:MillZAxisLayout):MachineAssembly return MillDirectSpindleHead(l, this);

  /** The release cylinder and union come off the motor's rear first; the drawbar stays in the spindle and passes
   * through the motor's bore as it lifts. */
  public function motorRemoval():Array<String> return [
    "motor",
    "motorBolt*",
    "cylinder",
    "pistonRod",
    "union",
    "drawbar"
  ];
}
