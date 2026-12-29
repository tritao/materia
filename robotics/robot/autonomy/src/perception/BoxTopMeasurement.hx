package materia.robot.perception;

import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;

/** A box's top face measured in a region's frame: centre and yaw about the region's +Z, height and support. */
struct BoxTop {
  public final x:Float;
  public final y:Float;
  public final yaw:Float;
  public final height:Float;
  public final points:Int;
  public final planeRms:Float;
  public final length:Float;
  public final width:Float;
}

/** Float32 camera-forward depth buffer, pixel dimensions, and pinhole intrinsics. */
typedef DepthImageSpec = {
  depth:Bytes,
  width:Int,
  height:Int,
  intrinsics:PinholeCameraIntrinsics
}

/** Oriented search-box extents, floor/face band thresholds, point count minimum, and far depth cutoff. */
typedef BoxTopRegion = {
  halfExtents:Vec3,
  floorClearance:Float,
  faceBand:Float,
  minimumPoints:Int,
  farPlane:Float
}

/**
 * Measures a rectangular part's top face from one depth image, inside a search region (an oriented box): the depth
 * points above the region's floor, a plane fitted through the highest ones, and the face's outline from those
 * points' extent along their principal axes. The outline's midpoint gives the centre, robust to the face being
 * sampled unevenly; yaw is reported in (-pi/2, pi/2] about the region's +Z, measured from its +X to the long axis.
 */
class BoxTopMeasurement {
  /**
   * `image.depth` holds float32 camera-forward metres, row-major top row first, for a camera with intrinsics
   * `image.intrinsics` (pixels) posed by `regionTCamera` in the region's frame (camera +X forward, +Y left, +Z up).
   * Points count when they lie within `region.halfExtents` of the region's origin and more than `region.floorClearance`
   * above its floor (z = -halfExtents.z); the face is the band within `region.faceBand` below the highest of them.
   * Returns null with fewer than `region.minimumPoints` on the face.
   */
  public static function measure(image:DepthImageSpec,
      regionTCamera:Transform3,
      region:BoxTopRegion):Null<BoxTop> {
    final depth = image.depth;
    final width = image.width;
    final height = image.height;
    final k = image.intrinsics;
    final halfExtents = region.halfExtents;
    final floorClearance = region.floorClearance;
    final faceBand = region.faceBand;
    final minimumPoints = region.minimumPoints;
    final farPlane = region.farPlane;
    if (depth.length != width * height * 4) throw "Depth image size does not match its dimensions";
    final floor = -halfExtents.z + floorClearance;
    final candidates:Array<Vec3> = [];
    var top = Math.NEGATIVE_INFINITY;
    for (v in 0...height) {
      for (u in 0...width) {
        final z = depth.getFloat((v * width + u) * 4);
        if (!(z > 0) || !(z < farPlane)) continue;
        final point = regionTCamera.transformPoint(z, -(u - k.principalPointXPixels) / k.focalLengthXPixels * z,
          -(v - k.principalPointYPixels) / k.focalLengthYPixels * z);
        if (Math.abs(point.x) > halfExtents.x || Math.abs(point.y) > halfExtents.y || point.z > halfExtents.z
          || point.z < floor) {
          continue;
        }
        candidates.push(point);
        if (point.z > top) top = point.z;
      }
    }
    final face = [for (point in candidates) if (point.z >= top - faceBand) point];
    if (face.length < minimumPoints) return null;
    final plane = PlaneFit.fit(face, Vec3(0, 0, 1));
    // Fit the outline rather than its covariance: a square has no unique
    // principal axis, and perspective sampling can turn it arbitrarily.
    var mx = 0.0;
    var my = 0.0;
    for (point in face) {
      mx += point.x;
      my += point.y;
    }
    mx /= face.length;
    my /= face.length;
    function area(angle:Float):Float {
      final c = Math.cos(angle);
      final s = Math.sin(angle);
      var loA = Math.POSITIVE_INFINITY;
      var hiA = Math.NEGATIVE_INFINITY;
      var loB = Math.POSITIVE_INFINITY;
      var hiB = Math.NEGATIVE_INFINITY;
      for (point in face) {
        final a = point.x * c + point.y * s;
        final b = -point.x * s + point.y * c;
        loA = Math.min(loA, a);
        hiA = Math.max(hiA, a);
        loB = Math.min(loB, b);
        hiB = Math.max(hiB, b);
      }
      return (hiA - loA) * (hiB - loB);
    }
    var yaw = 0.0;
    var bestArea = Math.POSITIVE_INFINITY;
    var angularStep = Math.PI / 180;
    for (index in 0...90) {
      final angle = (index - 45) * angularStep;
      final candidate = area(angle);
      if (candidate < bestArea) {
        yaw = angle;
        bestArea = candidate;
      }
    }
    for (_ in 0...12) {
      angularStep /= 2;
      final left = area(yaw - angularStep);
      final right = area(yaw + angularStep);
      if (left < bestArea && left <= right) {
        yaw -= angularStep;
        bestArea = left;
      } else if (right < bestArea) {
        yaw += angularStep;
        bestArea = right;
      }
    }
    final c = Math.cos(yaw);
    final s = Math.sin(yaw);
    var minA = Math.POSITIVE_INFINITY;
    var maxA = Math.NEGATIVE_INFINITY;
    var minB = Math.POSITIVE_INFINITY;
    var maxB = Math.NEGATIVE_INFINITY;
    for (point in face) {
      final a = (point.x - mx) * c + (point.y - my) * s;
      final b = -(point.x - mx) * s + (point.y - my) * c;
      if (a < minA) minA = a;
      if (a > maxA) maxA = a;
      if (b < minB) minB = b;
      if (b > maxB) maxB = b;
    }
    final midA = (minA + maxA) / 2;
    final midB = (minB + maxB) / 2;
    final centreX = mx + midA * c - midB * s;
    final centreY = my + midA * s + midB * c;
    // The plane's height at the centre.
    final n = plane.normal;
    final faceHeight = Math.abs(n.z) > 1e-9 ? (plane.offset - n.x * centreX - n.y * centreY) / n.z : top;
    if (maxB - minB > maxA - minA) yaw += Math.PI / 2;
    if (yaw > Math.PI / 2) yaw -= Math.PI;
    return BoxTop(x: centreX,
      y: centreY,
      yaw:,
      height: faceHeight,
      points: face.length,
      planeRms: plane.rmsResidual,
      length: maxA - minA,
      width: maxB - minB);
  }
}
