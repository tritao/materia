package app;

/** Shared authored contact profiles and assumed pneumatic-fixture defaults. */
class SimulationContactSurfaces {
  /** Assumed hard fixture contact; matches MuJoCo's 2·dt floor at the 0.25 ms drive substep. */
  public static inline final PNEUMATIC_FIXTURE_TIME_CONSTANT:Float = 0.0005;

  public static function robotPart():robotkit.model.CollisionShape.ContactSurface
    return new robotkit.model.CollisionShape.ContactSurface(null, 0,
      PNEUMATIC_FIXTURE_TIME_CONSTANT, 1.0);

  /** Contact parameters carried by the physical replaceable grip pads. */
  public static function gripperFinger(frictionCoefficient:Float):robotkit.model.CollisionShape.ContactSurface {
    if (!(frictionCoefficient > 0.0) || !Math.isFinite(frictionCoefficient))
      throw "Gripper pad friction must be finite and positive";
    return new robotkit.model.CollisionShape.ContactSurface([frictionCoefficient, 0.0, 0.0], 3,
      PNEUMATIC_FIXTURE_TIME_CONSTANT, 1.0);
  }

  public static function environmentPart(
      filter:nativekit.sim.SimContactFilter = nativekit.sim.SimContactFilter.Layers):nativekit.sim.SimContactSurface
    return new nativekit.sim.SimContactSurface(null, 0,
      PNEUMATIC_FIXTURE_TIME_CONSTANT, 1.0, filter);
  /** One occurrence map for both rigid-link hulls and independent free parts. */
  public static function byOccurrence(motion:Null<materia.project.SceneArtifact.SceneArtifactMachineMotion>):Map<String,materia.project.SceneContactSurface> {
    var result:Map<String,materia.project.SceneContactSurface> = [];
    if (motion!=null && motion.contacts!=null) for (contact in motion.contacts) result.set(contact.occurrence,contact.surface);
    return result;
  }
  public static function environmentOverride(source:materia.project.SceneContactSurface,collisionEnabled:Bool):nativekit.sim.SimContactSurface {
    var filter:nativekit.sim.SimContactFilter=switch source.filter {
      case Layers: nativekit.sim.SimContactFilter.Layers;
      case PairsOnly: nativekit.sim.SimContactFilter.PairsOnly;
      case PairsAndEnvironment: nativekit.sim.SimContactFilter.PairsAndEnvironment;
    };
    if (!collisionEnabled && filter==nativekit.sim.SimContactFilter.Layers)
      filter=nativekit.sim.SimContactFilter.PairsAndEnvironment;
    return new nativekit.sim.SimContactSurface(source.friction,source.frictionDimensions,
      source.contactTimeConstant,source.contactDampingRatio,filter);
  }

}
