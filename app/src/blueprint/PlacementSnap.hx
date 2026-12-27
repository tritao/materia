package app.blueprint;

import app.ui.EditorScene;
import app.ui.PerspectiveCamera;
import nativekit.scene.SceneView;

/** A visible target on a different occurrence. World coordinates use scene metres. */
class PlacementSnap {
  public final objectId:String;
  public final face:Int;
  public final kind:String;
  public final point:Array<Float>;
  public final x:Float;
  public final y:Float;

  function new(objectId:String, face:Int, kind:String, point:Array<Float>, x:Float, y:Float) {
    this.objectId = objectId;
    this.face = face;
    this.kind = kind;
    this.point = point;
    this.x = x;
    this.y = y;
  }

  /** Pick through the moving mesh without changing visibility or selection in the document. */
  public static function pick(scene:EditorScene, camera:PerspectiveCamera, width:Float, height:Float,
      moving:Null<String>, x:Float, y:Float, faceOnly:Bool = false):Null<PlacementSnap> {
    if (x < 0 || y < 0 || x >= width || y >= height) return null;
    final matrix = camera.viewProjection(width / height);
    final view = new SceneView().setViewProjection(matrix);
    // A pending insertion is drawn as an overlay and has no mesh to hide.
    if (moving != null) {
      if (scene.object(moving) == null) return null;
      view.setVisibility(scene.info(moving).node(), false);
      for (node in scene.runtimePartNodes(moving)) view.setVisibility(node, false);
    }
    final ray = camera.screenRay(x, y, width, height);
    // Parallel camera rays have no angular separation. Use the same pixel footprint at target depth.
    final tolerance = faceOnly ? 0.0 : 6 * camera.pixelSizeAt(1, height);
    final hit = scene.pickHitRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY,
      ray.directionZ, tolerance);
    final item = scene.object(hit.id);
    if (item == null || hit.id == moving || !scene.isVisible(hit.id)) return null;
    final center = camera.projectWithMatrix(matrix, item.x, item.y, item.z, width, height);
    if (!faceOnly && center != null) {
      final dx = center.x - x, dy = center.y - y;
      if (dx * dx + dy * dy <= 81) {
        return new PlacementSnap(hit.id, -1, "Centre", [item.x, item.y, item.z], center.x,
          center.y);
      }
    }
    final at = camera.projectWithMatrix(matrix, hit.x, hit.y, hit.z, width, height);
    if (at == null) return null;
    return new PlacementSnap(hit.id, hit.face, hit.edge ? "Edge" : "Face", [hit.x, hit.y, hit.z], at.x, at.y);
  }
}
