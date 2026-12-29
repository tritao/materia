package materia.process.session;

import nativekit.scene.ChangeSet;
import nativekit.scene.GeometryData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.Transform;

/**
 * The scene's runtime geometry and transient visual nodes, which session members replace while
 * they run (cut stock, laid weld metal, printed layers, hot wires): view state, never saved and
 * never undoable.
 */
interface SessionRuntimeGeometry {
  /** Native content scene holding runtime visual nodes. */
  function runtimeContentScene():Scene;

  /** Associates a transient runtime visual node with its source object id, or clears it. */
  function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void;

  /** Publishes runtime node updates and queues optional render changes. */
  function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void;

  /** Replaces object `id`'s displayed geometry. */
  function setRuntimeGeometry(id:String, data:GeometryData):Void;

  /** Publishes related display geometry updates in one batch. */
  function setRuntimeGeometries(changed:Map<String, GeometryData>):Void;

  /** Returns object `id` to its own geometry. */
  function clearRuntimeGeometry(id:String):Void;

  /** Shows object `id` as `count` parts, replacing the geometry of the parts in `changed`. */
  function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void;

  /** Moves or scales part `index` of object `id` without replacing its mesh. */
  function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void;

  /** Moves parts of several objects in one batch. */
  function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void;
}
