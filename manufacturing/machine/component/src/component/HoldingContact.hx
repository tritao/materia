package materia.machine.component;

import materia.project.SceneContactFilter;
import materia.project.SceneContactSurface;

/**
 * How a surface that locates and clamps loose parts meets them: a hard, critically damped contact. Under a
 * clamp's force the simulator's generic soft contact would let a part sink through a jaw before the jaw's
 * position switch trips. Friction stays zero here, so it comes from the part's material.
 */
class HoldingContact {
  /** Assumed hard fixture contact: MuJoCo's 2·dt floor at the 0.25 ms drive substep. */
  public static inline final TIME_CONSTANT:Float = 0.0005;

  public static function surface():SceneContactSurface return {
    friction: [0, 0, 0],
    frictionDimensions: 0,
    contactTimeConstant: TIME_CONSTANT,
    contactDampingRatio: 1,
    filter: SceneContactFilter.Layers
  };
}
