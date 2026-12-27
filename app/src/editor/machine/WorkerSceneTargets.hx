package app.editor.machine;

import app.ui.EditorScene;
import humankit.HumanTargetBox;
import humankit.job.HumanJobTargets;
import projectkit.scene.SceneObjectData;

/** Resolves document object IDs to the boxes used by HumanKit jobs. */
class WorkerSceneTargets implements HumanJobTargets {
  final records:Array<SceneObjectData>;
  final scene:Null<EditorScene>;

  public function new(records:Array<SceneObjectData>, ?scene:EditorScene) {
    this.records = records;
    this.scene = scene;
  }

  /** The scene's solid, fixed objects other than workers: what a walking body has to go round. Parts and the floor are filtered by height and motion. */
  public function obstacles():Array<HumanTargetBox> {
    var found:Array<HumanTargetBox> = [];
    for (record in records) {
      if (!record.collisionEnabled || record.dynamicBody || !record.visible
        || record.type == "human-worker") {
        continue;
      }
      var solid = box(record.id);
      if (solid != null) found.push(solid);
    }
    return found;
  }

  public function box(objectId:String):Null<HumanTargetBox> {
    for (record in records) {
      if (record.id == objectId) {
        var yaw = 0.0;
        var q = record.rotation;
        if (q != null) yaw = Math.atan2(2 * (q[3] * q[2] + q[0] * q[1]), 1 - 2 * (q[1] * q[1] + q[2] * q[2]));
        var center = [record.x, record.y, record.z];
        var half = [record.width * 0.5, record.height * 0.5, record.depth * 0.5];
        if (scene != null && scene.isCadPart(record.id)) {
          var session = scene.cadSession(record.id);
          var bounds = session?.collisionBounds;
          if (bounds != null) {
            var x = bounds.center.x, y = bounds.center.y, z = bounds.center.z;
            var turn = record.rotation;
            if (turn != null) {
              var tx = 2 * (turn[1] * z - turn[2] * y),
                ty = 2 * (turn[2] * x - turn[0] * z),
                tz = 2 * (turn[0] * y - turn[1] * x);
              x += turn[3] * tx + turn[1] * tz - turn[2] * ty;
              y += turn[3] * ty + turn[2] * tx - turn[0] * tz;
              z += turn[3] * tz + turn[0] * ty - turn[1] * tx;
            }
            center = [record.x + x, record.y + y, record.z + z];
            half = [bounds.halfExtents.x, bounds.halfExtents.y, bounds.halfExtents.z];
          }
        }
        return {center: center, halfExtents: half, yaw: yaw};
      }
    }
    return null;
  }
}
