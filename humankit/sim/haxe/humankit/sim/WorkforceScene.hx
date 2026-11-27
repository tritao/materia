package humankit.sim;

import nativekit.scene.ChangeSet;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;

/** The scene a workforce draws its workers' characters into. */
interface WorkforceScene {
  /** The scene that holds runtime content such as characters. */
  function runtimeContentScene():Scene;

  /** Publishes the given runtime nodes after a change. */
  function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:Null<ChangeSet>):Void;
}

/** One authored worker: where it stands, its character asset, its job and its zones. */
typedef WorkforceWorker = {
  id:String,
  x:Float,
  y:Float,
  rotation:Null<Array<Float>>,
  /** The character asset's resolved file path. */
  assetPath:String,
  job:String,
  zones:Array<String>
};
