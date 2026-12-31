package app.viewport;

import app.scene.EditorScene;

import app.core.ui.PerspectiveCamera;

/** Pointer coordinates and viewport dimensions where a perspective drag starts. */
typedef PerspectiveDragPointer = {
  final x:Float;
  final y:Float;
  final width:Float;
  final height:Float;
}

private typedef PerspectiveDragState = {
  final scene:EditorScene;
  final id:String;
  final planeZ:Float;
  final startX:Float;
  final startY:Float;
  final offsetX:Float;
  final offsetY:Float;
  final snap:Bool;
  final gridStep:Float;
}

/** One previewed perspective move constrained to the object's world-Z plane. */
class PerspectiveSceneDrag {
  final scene:EditorScene;
  final id:String;
  final planeZ:Float;
  final startX:Float;
  final startY:Float;
  final offsetX:Float;
  final offsetY:Float;
  final snap:Bool;
  final gridStep:Float;
  var currentX:Float;
  var currentY:Float;
  var finished:Bool = false;

  public static function begin(scene:EditorScene,
      camera:PerspectiveCamera,
      id:String,
      pointer:PerspectiveDragPointer,
      snap:Bool,
      gridStep:Float):Null<PerspectiveSceneDrag> {
    final item = scene.object(id);
    if (item == null || !scene.canMoveObject(id)) return null;
    final point = camera.intersectPlaneZ(pointer.x, pointer.y, pointer.width, pointer.height, item.z);
    if (point == null) return null;
    return PerspectiveSceneDrag({
      scene: scene,
      id: id,
      planeZ: item.z,
      startX: item.x,
      startY: item.y,
      offsetX: item.x - point.x,
      offsetY: item.y - point.y,
      snap: snap,
      gridStep: gridStep
    });
  }

  function new(state:PerspectiveDragState) {
    scene = state.scene;
    id = state.id;
    planeZ = state.planeZ;
    startX = state.startX;
    startY = state.startY;
    offsetX = state.offsetX;
    offsetY = state.offsetY;
    snap = state.snap;
    gridStep = state.gridStep;
    currentX = state.startX;
    currentY = state.startY;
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
