package materia.robot.perception;

import materia.spatial.Transform3;
import materia.spatial.Vec3;
import materia.vision.CameraModel;
import materia.vision.MarkerObservation;

/**
 * One marker fixed to a rigid target: its four corners in the target's frame (metres), in VisionKit's order
 * (top-left, top-right, bottom-right, bottom-left as the marker's image reads).
 */
typedef MarkerCorners = {id:Int, corners:Array<Vec3>};

/** A registered target: its pose in the camera, the markers used and the RMS reprojection error in pixels. */
typedef MarkerRegistration = {
  cameraTTarget:Transform3,
  markers:Int,
  rmsPixels:Float,
  objectPoints:Array<{x:Float, y:Float, z:Float}>,
  imagePoints:Array<{x:Float, y:Float}>
};

/**
 * Registers a rigid target that carries several markers from one camera image: every visible corner of every
 * known marker enters one PnP solve, so the pose is far better conditioned than any single marker's.
 */
class MarkerLayoutRegistration {
  /** The target's pose, or null when fewer than `minimumMarkers` of its markers are seen. */
  public static function register(model:CameraModel, layout:Array<MarkerCorners>, observed:Array<MarkerObservation>,
      minimumMarkers:Int):Null<MarkerRegistration> {
    if (minimumMarkers < 1) throw "Marker registration needs at least one marker";
    final objects:Array<{x:Float, y:Float, z:Float}> = [];
    final pixels:Array<{x:Float, y:Float}> = [];
    var used = 0;
    for (marker in layout) {
      if (marker.corners.length != 4) throw 'Marker ${marker.id} needs four corners';
      final seen = [for (observation in observed) if (observation.id == marker.id) observation];
      if (seen.length != 1) continue;
      used++;
      for (index in 0...4) {
        final corner = marker.corners[index];
        objects.push({x: corner.x, y: corner.y, z: corner.z});
        pixels.push(seen[0].corners[index]);
      }
    }
    if (used < minimumMarkers) return null;
    final estimate = model.solvePnP(objects, pixels);
    var squares = 0.0;
    for (error in estimate.reprojectionErrors) squares += error * error;
    return {
      cameraTTarget: estimate.camera_T_object,
      objectPoints: objects,
      imagePoints: pixels,
      markers: used,
      rmsPixels: Math.sqrt(squares / estimate.reprojectionErrors.length)
    };
  }

  /**
   * The corners of a square marker of side `size` centred at `centre` of a target frame, printed on a face whose
   * frame is `face` (as a printed pattern's: +X into the face, image right along -Y, image down along -Z).
   */
  public static function squareCorners(id:Int, face:Transform3, size:Float):MarkerCorners {
    final h = size / 2;
    // Top-left, top-right, bottom-right, bottom-left: image left is +Y and image up is +Z.
    return {
      id: id,
      corners: [
        for (corner in [[h, h], [-h, h], [-h, -h], [h, -h]]) face.transformPoint(0, corner[0], corner[1])
      ]
    };
  }
}
