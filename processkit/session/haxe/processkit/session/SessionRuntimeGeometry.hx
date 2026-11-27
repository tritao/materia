package processkit.session;

import nativekit.scene.GeometryData;
import nativekit.scene.Transform;

/**
 * The scene's runtime geometry, which session members replace while they run (cut stock, laid weld
 * metal, printed layers): view state, never saved and never undoable.
 */
interface SessionRuntimeGeometry {
  /** Replaces object `id`'s displayed geometry. */
  function setRuntimeGeometry(id:String, data:GeometryData):Void;

  /** Returns object `id` to its own geometry. */
  function clearRuntimeGeometry(id:String):Void;

  /** Shows object `id` as `count` parts, replacing the geometry of the parts in `changed`. */
  function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void;

  /** Moves or scales part `index` of object `id` without replacing its mesh. */
  function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void;
}
