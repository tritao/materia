package robotkit.perception;

import spatialkit.Transform3;
import spatialkit.Vec3;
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

/**
 * Measures a rectangular part's top face from one depth image, inside a search region (an oriented box): the depth
 * points above the region's floor, a plane fitted through the highest ones, and the face's outline from those
 * points' extent along their principal axes. The outline's midpoint gives the centre, robust to the face being
 * sampled unevenly; yaw is reported in (-pi/2, pi/2] about the region's +Z, measured from its +X to the long axis.
 */
class BoxTopMeasurement {
  /**
   * `depth` holds float32 camera-forward metres, row-major top row first, for a camera with intrinsics `k`
   * (pixels) posed by `regionTCamera` in the region's frame (camera +X forward, +Y left, +Z up). Points count when
   * they lie within `halfExtents` of the region's origin and more than `floorClearance` above its floor
   * (z = -halfExtents.z); the face is the band within `faceBand` below the highest of them. Returns null with
   * fewer than `minimumPoints` on the face.
   */
  public static function measure(depth:Bytes, width:Int, height:Int, k:PinholeCameraIntrinsics,
      regionTCamera:Transform3, halfExtents:Vec3, floorClearance:Float, faceBand:Float, minimumPoints:Int,
      farPlane:Float):Null<BoxTop> {
    if (depth.length != width * height * 4) throw "Depth image size does not match its dimensions";
    var floor = -halfExtents.z + floorClearance;
    var candidates:Array<Vec3> = [];
    var top = Math.NEGATIVE_INFINITY;
    for (v in 0...height) {
      for (u in 0...width) {
        var z = depth.getFloat((v * width + u) * 4);
        if (!(z > 0) || !(z < farPlane)) continue;
        var point = regionTCamera.transformPoint(z, -(u - k.principalPointXPixels) / k.focalLengthXPixels * z,
          -(v - k.principalPointYPixels) / k.focalLengthYPixels * z);
        if (Math.abs(point.x) > halfExtents.x || Math.abs(point.y) > halfExtents.y || point.z > halfExtents.z
          || point.z < floor) {
          continue;
        }
        candidates.push(point);
        if (point.z > top) top = point.z;
      }
    }
    var face = [for (point in candidates) if (point.z >= top - faceBand) point];
    if (face.length < minimumPoints) return null;
    var plane = PlaneFit.fit(face, new Vec3(0, 0, 1));
    // Fit the outline rather than its covariance: a square has no unique
    // principal axis, and perspective sampling can turn it arbitrarily.
    var mx = 0.0, my = 0.0;
    for (point in face) {
      mx += point.x;
      my += point.y;
    }
    mx /= face.length;
    my /= face.length;
    function area(angle:Float):Float {
      var c = Math.cos(angle), s = Math.sin(angle);
      var loA = Math.POSITIVE_INFINITY, hiA = Math.NEGATIVE_INFINITY;
      var loB = Math.POSITIVE_INFINITY, hiB = Math.NEGATIVE_INFINITY;
      for (point in face) {
        var a = point.x * c + point.y * s, b = -point.x * s + point.y * c;
        loA = Math.min(loA, a);
        hiA = Math.max(hiA, a);
        loB = Math.min(loB, b);
        hiB = Math.max(hiB, b);
      }
      return (hiA - loA) * (hiB - loB);
    }
    var yaw = 0.0, bestArea = Math.POSITIVE_INFINITY;
    var angularStep = Math.PI / 180;
    for (index in 0...90) {
      var angle = (index - 45) * angularStep, candidate = area(angle);
      if (candidate < bestArea) {
        yaw = angle;
        bestArea = candidate;
      }
    }
    for (_ in 0...12) {
      angularStep /= 2;
      var left = area(yaw - angularStep), right = area(yaw + angularStep);
      if (left < bestArea && left <= right) {
        yaw -= angularStep;
        bestArea = left;
      } else if (right < bestArea) {
        yaw += angularStep;
        bestArea = right;
      }
    }
    var c = Math.cos(yaw), s = Math.sin(yaw);
    var minA = Math.POSITIVE_INFINITY,
      maxA = Math.NEGATIVE_INFINITY,
      minB = Math.POSITIVE_INFINITY,
      maxB = Math.NEGATIVE_INFINITY;
    for (point in face) {
      var a = (point.x - mx) * c + (point.y - my) * s, b = -(point.x - mx) * s + (point.y - my) * c;
      if (a < minA) minA = a;
      if (a > maxA) maxA = a;
      if (b < minB) minB = b;
      if (b > maxB) maxB = b;
    }
    var midA = (minA + maxA) / 2, midB = (minB + maxB) / 2;
    var centreX = mx + midA * c - midB * s, centreY = my + midA * s + midB * c;
    // The plane's height at the centre.
    var n = plane.normal;
    var faceHeight = Math.abs(n.z) > 1e-9 ? (plane.offset - n.x * centreX - n.y * centreY) / n.z : top;
    if (maxB - minB > maxA - minA) yaw += Math.PI / 2;
    if (yaw > Math.PI / 2) yaw -= Math.PI;
    return new BoxTop(x: centreX,
      y: centreY,
      yaw:,
      height: faceHeight,
      points: face.length,
      planeRms: plane.rmsResidual,
      length: maxA - minA,
      width: maxB - minB);
  }
}
