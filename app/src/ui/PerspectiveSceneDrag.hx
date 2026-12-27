package app.ui;

import app.core.ui.PerspectiveCamera;

/** One previewed perspective move constrained to the object's world-Z plane. */
class PerspectiveSceneDrag {
  var currentX:Float;
  var currentY:Float;
  var finished:Bool = false;

  public static function begin(scene:EditorScene,
      camera:PerspectiveCamera,
      id:String,
      x:Float,
      y:Float,
      width:Float,
      height:Float,
      snap:Bool,
      gridStep:Float):Null<PerspectiveSceneDrag> {
    final item = scene.object(id);
    if (item == null || !scene.canMoveObject(id)) return null;
    final point = camera.intersectPlaneZ(x, y, width, height, item.z);
    if (point == null) return null;
    return PerspectiveSceneDrag(scene,
      id,
      item.z,
      item.x,
      item.y,
      item.x - point.x,
      item.y - point.y,
      snap,
      gridStep);
  }

  function new(final scene:EditorScene,
      final id:String,
      final planeZ:Float,
      final startX:Float,
      final startY:Float,
      final offsetX:Float,
      final offsetY:Float,
      final snap:Bool,
      final gridStep:Float) {
    currentX = startX;
    currentY = startY;
  }

  public function update(camera:PerspectiveCamera, x:Float, y:Float, width:Float, height:Float):Bool {
    if (finished) return false;
    final point = camera.intersectPlaneZ(x, y, width, height, planeZ);
    if (point == null) return false;
    var nextX = point.x + offsetX;
    var nextY = point.y + offsetY;
    if (snap) {
      nextX = Math.round(nextX / gridStep) * gridStep;
      nextY = Math.round(nextY / gridStep) * gridStep;
    }
    nextX = Math.max(-1000000.0, Math.min(1000000.0, nextX));
    nextY = Math.max(-1000000.0, Math.min(1000000.0, nextY));
    if (nextX == currentX && nextY == currentY) return false;
    scene.setPositionXY(id, nextX, nextY);
    currentX = nextX;
    currentY = nextY;
    return true;
  }

  public function commit():Bool {
    if (finished) return false;
    finished = true;
    return scene.recordMove(id, startX, startY, currentX, currentY);
  }

  public function cancel():Bool {
    if (finished) return false;
    finished = true;
    if (currentX != startX || currentY != startY) scene.setPositionXY(id, startX, startY);
    scene.noteSemanticAction("drag.cancel", {id: id, from: [startX, startY], preview: [currentX, currentY]});
    return true;
  }
}
