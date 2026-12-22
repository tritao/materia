package app;

import machinekit.component.HoldingContact;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneContactSurface;
import nativekit.sim.SimContactFilter;
import nativekit.sim.SimContactSurface;
import robotkit.model.CollisionShape.ContactSurface;

/**
 * Contact responses of simulated parts. Sliding friction comes from each part's material, and MuJoCo takes the
 * larger coefficient of a touching pair. Surfaces that hold loose parts, and the loose parts themselves, meet
 * with a hard contact (`HoldingContact`): MuJoCo averages the time constants of a pair, so both sides need it.
 */
class SimulationContactSurfaces {
  /** The dry friction coefficient of a part's material; a part without one is the neutral material. */
  public static function materialFriction(materialId:Null<String>, custom:Null<Array<MaterialDef>>):Float {
    var friction = MaterialLibrary.resolve(materialId == null ? "neutral" : materialId, custom).physical.friction;
    return friction != null ? friction : 0.5;
  }

  /** A machine or robot part with its material's friction and the simulator's default contact. */
  public static function robotPart(friction:Float = 0.5):ContactSurface return new ContactSurface([friction, 0.0, 0.0]);

  /** A part's declared contact; the material gives the friction it leaves unset. */
  public static function declared(surface:SceneContactSurface, friction:Float):ContactSurface {
    var values = surface.friction.copy();
    if (!(values[0] > 0.0)) values[0] = friction;
    return new ContactSurface(values,
      surface.frictionDimensions,
      surface.contactTimeConstant,
      surface.contactDampingRatio);
  }

  /**
   * The physical replaceable grip pads: their compound's sliding friction and the torsional friction of their contact
   * patch (metres), holding parts with a hard contact. Without torsion a held part could only resist turning about the
   * pinch axis through how its contact points happen to spread over the pad.
   */
  public static function gripperFinger(frictionCoefficient:Float, torsionalFrictionM:Float):ContactSurface {
    if (!(frictionCoefficient > 0.0) || !Math.isFinite(frictionCoefficient) || !(torsionalFrictionM > 0.0)
      || !Math.isFinite(torsionalFrictionM)) throw "Gripper pad friction must be finite and positive";
    return new ContactSurface([frictionCoefficient, torsionalFrictionM, 0.0], 4, HoldingContact.TIME_CONSTANT, 1.0);
  }

  /**
   * A loose workpiece: a rigid part, as hard as the fixtures and fingers that hold it. Only their drives refine
   * the physics step; elsewhere MuJoCo floors the time constant at two steps, as hard as the step allows.
   */
  public static function workpiece(friction:Float, filter:SimContactFilter):SimContactSurface
    return new SimContactSurface([friction, 0.0, 0.0], 0, HoldingContact.TIME_CONSTANT, 1.0, filter);

  /** A fixed environment part with its material's friction. */
  public static function environmentPart(friction:Float):SimContactSurface
    return new SimContactSurface([friction, 0.0, 0.0]);
}
