package materia.human.sim;

import materia.human.HumanTargetBox;
import materia.human.job.HumanJobTargets;
import materia.project.scene.SceneObjectData;

/** Optional collision-bounds lookup supplied by CAD-capable scenes for part obstacle boxes. */
interface WorkerTargetBounds {
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
}

/** Resolves document object IDs to the boxes used by HumanKit jobs. */
class WorkerSceneTargets implements HumanJobTargets {
  final boundsLookup:Null<WorkerTargetBounds>;

  public function new(final records:Array<SceneObjectData>, ?boundsLookup:WorkerTargetBounds) {
    this.boundsLookup = boundsLookup;
  }

  /** The scene's solid, fixed objects other than workers: what a walking body has to go round. Parts and the floor are filtered by height and motion. */
  public function obstacles():Array<HumanTargetBox> {
    final found:Array<HumanTargetBox> = [];
    for (record in records) {
      if (!record.collisionEnabled || record.dynamicBody || !record.visible
        || record.type == "human-worker") {
        continue;
      }
      final solid = box(record.id);
      if (solid != null) found.push(solid);
    }
    return found;
  }

  public function box(objectId:String):Null<HumanTargetBox> {
    for (record in records) {
      if (record.id == objectId) {
        var yaw = 0.0;
        final q = record.rotation;
        if (q != null) yaw = Math.atan2(2 * (q[3] * q[2] + q[0] * q[1]), 1 - 2 * (q[1] * q[1] + q[2] * q[2]));
        var center = [record.x, record.y, record.z];
        var half = [record.width * 0.5, record.height * 0.5, record.depth * 0.5];
        final bounds = boundsLookup?.partCollisionBounds(record.id);
        if (bounds != null) {
          var x = bounds.center[0];
          var y = bounds.center[1];
          var z = bounds.center[2];
          final turn = record.rotation;
          if (turn != null) {
            final tx = 2 * (turn[1] * z - turn[2] * y);
            final ty = 2 * (turn[2] * x - turn[0] * z);
            final tz = 2 * (turn[0] * y - turn[1] * x);
            x += turn[3] * tx + turn[1] * tz - turn[2] * ty;
            y += turn[3] * ty + turn[2] * tx - turn[0] * tz;
            z += turn[3] * tz + turn[0] * ty - turn[1] * tx;
          }
          center = [record.x + x, record.y + y, record.z + z];
          half = [bounds.halfExtents[0], bounds.halfExtents[1], bounds.halfExtents[2]];
        }
        return {center: center, halfExtents: half, yaw: yaw};
      }
    }
    return null;
  }
}
