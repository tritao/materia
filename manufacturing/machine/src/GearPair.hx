package materia.machine.assembly;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TransmissionRelation;
import materia.material.ValueBasis;

/** Two spur gears meshed at their profile-shifted centre distance, both rotating about parallel
 * +Z axes. `a` sits at the origin; `pose` places `b` along `a`'s local +X, turned about its own
 * axis so the teeth interleave.
 */
class GearPair extends MachineAssembly {
  /** Assumed power efficiency of a single lubricated spur mesh. */
  public static inline final DEFAULT_EFFICIENCY:Float = 0.98;

  /** Resolve the coupling from these parts. */
  public static function relation(driver:SpurGear, driven:SpurGear, alignment:Float):TransmissionRelation {
    final result = TransmissionRelation(
      -alignment * driver.teeth / driven.teeth,
      DEFAULT_EFFICIENCY,
      null,
      mesh(driver, driven).backlash / (driver.pitchDiameter / 2));
    result.setBasis("efficiency", ValueBasis.Assumed, "gear efficiency");
    result.setBasis("stiffness", materia.material.ValueBasis.Assumed, "rigid");
    return result;
  }

  public final centerDistance:Float;
  /** Derived operating pressure angle after the profile-shift centre-distance change. */
  public final operatingPressureAngle:Float;
  /** Sum of the two gears' tangential backlash allowances. */
  public final backlash:Float;
  /** Sum of the two gears' profile-shift coefficients. */
  public final profileShiftSum:Float;
  /** Rotation of `b` about its +Z axis, radians, in `0 <= angle < 2*pi/b.teeth`. */
  public final bRotation:Float;

  public static function mesh(a:SpurGear, b:SpurGear):GearPair return GearPair(a, b);

  function new(public final a:SpurGear, public final b:SpurGear) {
    super();
    final distance = a.centerDistance(b);
    final baseRadiusSum = (a.baseDiameter + b.baseDiameter) / 2;
    if (!(distance > baseRadiusSum + 1e-10)) {
      throw materia.machine
        .motion
        .transmission.TransmissionDesignError("Gear profile shifts cannot mesh; choose compatible profile shifts");
    }
    centerDistance = distance;
    operatingPressureAngle = Math.acos(baseRadiusSum / distance);
    backlash = a.backlash + b.backlash;
    profileShiftSum = a.profileShift + b.profileShift;
    // `SpurGear` centres a tooth on local angle 0, so `a` has a tooth pointing at the mesh
    // point (+X). `b` sees the mesh point at its local angle pi and must present a tooth
    // space there; spaces sit half a pitch from teeth, so the turn t satisfies
    // t + (k + 1/2) * 2pi/z_b = pi, i.e. t = pi - pi/z_b (mod 2pi/z_b): zero for odd z_b and
    // half a tooth pitch (pi/z_b) for even z_b.
    final step = 2 * Math.PI / b.teeth;
    var turn = Math.PI - Math.PI / b.teeth;
    turn -= step * Math.ffloor(turn / step + 1e-9);
    bRotation = turn < 1e-9 ? 0.0 : turn;
    addComponent("a", a);
    addComponent("b", b, pose());
    exposeConnector("inputAxis", "a", "axis");
    exposeConnector("outputAxis", "b", "axis");
    exposeConnector("inputPitch", "a", "pitch");
    exposeConnector("outputPitch", "b", "pitch");
  }

  /** Gear ratio, driven teeth over driving teeth: `b.teeth / a.teeth`. */
  public function ratio():Float return b.teeth / a.teeth;

  /** World pose for `b` when `a` sits at the identity pose: translated to the centre distance
   * and turned by `bRotation` about +Z.
   */
  public function pose():AssemblyFrame return AssemblyFrame(centerDistance, 0, 0, 0, 0, Math.sin(bRotation / 2),
    Math.cos(bRotation / 2));
}
