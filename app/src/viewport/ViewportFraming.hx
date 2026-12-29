package app.viewport;

import app.core.ui.PerspectiveCamera;
import app.scene.EditorScene.EditorSceneObject;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.ui.SketchOverlayCurve;
import materia.spatial.Transform3;
import nativekit.scene.Transform;

/**
 * The boxes the viewport frames and clips by, and pointing the camera at a sketch. Bounds are world axis-aligned, as
 * `[minX, minY, minZ, maxX, maxY, maxZ]`.
 */
class ViewportFraming {
  public static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform {
    final rigid = Transform3.fromArrays(position, rotation);
    return target?.setRigidTransform(rigid) ?? Transform.fromRigidTransform(rigid);
  }

  /** World bounds of a centred box under `transform`, written to `target` when one is given. */
  public static function transformedBounds(transform:Transform,
      width:Float, height:Float, depth:Float, ?target:Array<Float>):Array<Float> {
    // An affine transform maps a centred box to a box whose half extents are |M| * h.
    // This is the same bound as transforming eight corners, without their temporary arrays.
    final x = transform.element(12);
    final y = transform.element(13);
    final z = transform.element(14);
    final hx = Math.abs(width) / 2;
    final hy = Math.abs(height) / 2;
    final hz = Math.abs(depth) / 2;
    final ex = Math.abs(transform.element(0))
      * hx + Math.abs(transform.element(4)) * hy + Math.abs(transform.element(8)) * hz;
    final ey = Math.abs(transform.element(1))
      * hx + Math.abs(transform.element(5)) * hy + Math.abs(transform.element(9)) * hz;
    final ez = Math.abs(transform.element(2))
      * hx + Math.abs(transform.element(6)) * hy + Math.abs(transform.element(10)) * hz;
    final result = target ?? [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    result[0] = x - ex;
    result[1] = y - ey;
    result[2] = z - ez;
    result[3] = x + ex;
    result[4] = y + ey;
    result[5] = z + ez;
    return result;
  }

  /**
   * World bounds of `item` at a pose, written to `target`. Bounds only need the pose's numbers. Building a native
   * transform and reading its matrix back for every object adds thousands of FFI calls per frame.
   */
  public static function poseBounds(item:EditorSceneObject, position:Array<Float>, rotation:Array<Float>,
      target:Array<Float>):Void {
    final x = rotation[0];
    final y = rotation[1];
    final z = rotation[2];
    final w = rotation[3];
    final hx = Math.abs(item.width) / 2;
    final hy = Math.abs(item.height) / 2;
    final hz = Math.abs(item.depth) / 2;
    final ex = Math.abs(1
      - 2 * (y * y + z * z)) * hx + Math.abs(2 * (x * y - z * w)) * hy + Math.abs(2 * (x * z + y * w)) * hz;
    final ey = Math.abs(2
      * (x * y + z * w)) * hx + Math.abs(1 - 2 * (x * x + z * z)) * hy + Math.abs(2 * (y * z - x * w)) * hz;
    final ez = Math.abs(2
      * (x * z - y * w)) * hx + Math.abs(2 * (y * z + x * w)) * hy + Math.abs(1 - 2 * (x * x + y * y)) * hz;
    target[0] = position[0] - ex;
    target[1] = position[1] - ey;
    target[2] = position[2] - ez;
    target[3] = position[0] + ex;
    target[4] = position[1] + ey;
    target[5] = position[2] + ez;
  }

  /** The union of `bounds` (null for none yet) and `next`; grows `bounds` in place. */
  public static function union(bounds:Null<Array<Float>>, next:Array<Float>):Array<Float> {
    if (bounds == null) return next;
    for (axis in 0...3) {
      bounds[axis] = Math.min(bounds[axis], next[axis]);
      bounds[axis + 3] = Math.max(bounds[axis + 3], next[axis + 3]);
    }
    return bounds;
  }

  /** Moves the camera's focus to the nearest point of the sketch plane, keeping its angle and distance. */
  public static function focusOnSketch(camera:PerspectiveCamera, space:SketchSpace):Void {
    final normal = space.worldNormal();
    final origin = space.toWorld(0, 0);
    // The focus is the point of the plane nearest the current focus, so the view stays where the work is.
    final offset = (camera.targetX - origin.x) * normal.x + (camera.targetY - origin.y) * normal.y
      + (camera.targetZ - origin.z) * normal.z;
    camera.setTarget(camera.targetX - normal.x * offset, camera.targetY - normal.y * offset,
      camera.targetZ - normal.z * offset, camera.distance);
  }

  /** Turns the camera about its focus to look along the sketch plane's negative normal. */
  public static function faceSketch(camera:PerspectiveCamera, space:SketchSpace):Void {
    final normal = space.worldNormal();
    camera.lookAlong(-normal.x, -normal.y, -normal.z);
    // Straight along Z has no yaw of its own: face it the way the Top preset does, so the sketch's x runs to the right and y up.
    if (Math.abs(normal.x) + Math.abs(normal.y) < 1e-9) camera.setAngle(-Math.PI / 2, camera.pitch);
  }

  /** Zooms to the sketch's geometry (or a default patch of the plane when it is empty), keeping the angle. */
  public static function frameSketch(camera:PerspectiveCamera, space:SketchSpace, curves:Array<SketchOverlayCurve>,
      aspect:Float):Void {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (curve in curves) {
      var index = 0;
      while (index + 1 < curve.points.length) {
        minX = Math.min(minX, curve.points[index]);
        maxX = Math.max(maxX, curve.points[index]);
        minY = Math.min(minY, curve.points[index + 1]);
        maxY = Math.max(maxY, curve.points[index + 1]);
        index += 2;
      }
    }
    if (minX > maxX) {
      minX = -50;
      maxX = 50;
      minY = -50;
      maxY = 50;
    }
    final low = space.toWorld(minX, minY);
    final high = space.toWorld(maxX, maxY);
    final size = Math.max(Math.abs(high.x - low.x),
      Math.max(Math.abs(high.y - low.y), Math.abs(high.z - low.z))) * 1.3;
    final centre = space.toWorld((minX + maxX) / 2, (minY + maxY) / 2);
    camera.frame(centre.x, centre.y, centre.z, size, size, 0.0, aspect);
  }
}
