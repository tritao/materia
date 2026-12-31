package materia.sim.runtime;

import materia.spatial.Transform3;

/** A moving sphere in the session, such as one link of a machine, that others in the cell must stay clear of. */
final class DynamicObstacle {
  public final center:() -> Transform3;

  public function new(public final ownerId:String, public final radius:Float, escaping center:() -> Transform3) {
    this.center = center;
  }
}

/** The moving obstacles of a session; `center` samples an obstacle's current world pose. */
interface DynamicObstacleSource {
  /** Every obstacle of what has been built so far. */
  function obstacles():Array<DynamicObstacle>;
}

/** Where a session build shares its moving obstacles. */
class DynamicObstacles {
  public static final KEY = SessionKey<DynamicObstacleSource>("materia.sim.runtime.obstacles",
    raw -> raw as? DynamicObstacleSource);
}
