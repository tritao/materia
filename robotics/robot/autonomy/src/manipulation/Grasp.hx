package materia.robot.manipulation;

import materia.spatial.Quat;
import materia.spatial.Vec3;

/** A planar face from the part's local CAD frame. */
struct GraspPlane {
  public final origin:Vec3;
  public final normal:Vec3;
}

/** A face-derived parallel-jaw grasp, in the part's local frame. */
struct GraspFrame {
  public final contact:Vec3;
  public final widthAxis:Vec3;
  /** Outward from the part, toward the robot on the approach side. */
  public final approachAxis:Vec3;
  public final widthMm:Float;
  /** Tool TCP orientation relative to the part: jaw axis on +X, fingers point along +Z. */
  public final toolRotation:Quat;
}

/** Parallel-jaw width range and finger insertion length in millimetres. */
typedef GraspLimits = {
  minimumWidthMm:Float,
  nominalWidthMm:Float,
  maximumWidthMm:Float,
  fingerLengthMm:Float
}

/** Selects a width-compatible pinch between opposite planar faces. */
class Grasp {
  /** Spin the jaws about the live outward approach axis without tilting the fingers away from the part. */
  public static function rolledOrientation(orientation:Quat, approach:Vec3, radians:Float):Quat
    return Quat.fromAxisAngle(approach, radians).multiply(orientation);

  /**
   * Pick the opposing face pair nearest `limits.nominalWidthMm`, with the approach direction perpendicular to
   * the pinch axis. The part's collision hull supplies actual extents and fingertip contact at the
   * far-side support plane after insertion; a grasp that does not fit the jaw range or finger length is refused.
   */
  public static function find(faces:Array<GraspPlane>,
      hull:Array<Vec3>,
      approach:Vec3,
      limits:GraspLimits,
      ?preferredWidthAxis:Vec3):GraspFrame {
    final minimumWidthMm = limits.minimumWidthMm;
    final nominalWidthMm = limits.nominalWidthMm;
    final maximumWidthMm = limits.maximumWidthMm;
    final fingerLengthMm = limits.fingerLengthMm;
    if (faces == null || hull == null
      || hull.length < 4 || approach == null || !(minimumWidthMm > 0) || !(minimumWidthMm <= nominalWidthMm)
      || !(nominalWidthMm <= maximumWidthMm) || !(fingerLengthMm > 0) || !Math.isFinite(minimumWidthMm + nominalWidthMm
      + maximumWidthMm + fingerLengthMm)) {
      throw "Grasp search needs planar faces, a hull, and valid gripper limits";
    }
    final normal = approach.normalized();
    final preferred = preferredWidthAxis?.normalized();
    var selected:Null<GraspFrame> = null;
    var selectedScore = Math.POSITIVE_INFINITY;
    var selectedAlignment = -1.0;
    for (first in 0...faces.length) {
      for (second in first + 1...faces.length) {
        final a = faces[first];
        final b = faces[second];
        if (a == null
          || b == null || a.origin == null || b.origin == null || a.normal == null || b.normal == null) {
          continue;
        }
        var firstNormal:Vec3;
        var secondNormal:Vec3;
        try {
          firstNormal = a.normal.normalized();
          secondNormal = b.normal.normalized();
        } catch (_:Exception) continue;
        if (firstNormal.dot(secondNormal) > -0.999 || Math.abs(firstNormal.dot(normal)) > 0.05) continue;
        final axis = canonical(firstNormal);
        final depth = normal.cross(axis).normalized();
        var minWidth = Math.POSITIVE_INFINITY;
        var maxWidth = Math.NEGATIVE_INFINITY;
        var minDepth = Math.POSITIVE_INFINITY;
        var maxDepth = Math.NEGATIVE_INFINITY;
        var minApproach = Math.POSITIVE_INFINITY;
        var maxApproach = Math.NEGATIVE_INFINITY;
        var validHull = true;
        for (point in hull) {
          if (point == null) {
            validHull = false;
            break;
          }
          final width = point.dot(axis);
          final depthValue = point.dot(depth);
          final height = point.dot(normal);
          minWidth = Math.min(minWidth, width);
          maxWidth = Math.max(maxWidth, width);
          minDepth = Math.min(minDepth, depthValue);
          maxDepth = Math.max(maxDepth, depthValue);
          minApproach = Math.min(minApproach, height);
          maxApproach = Math.max(maxApproach, height);
        }
        if (!validHull) continue;
        // The selected planar faces must be the hull's opposing support faces;
        // an internal coplanar feature must not masquerade as a jaw contact.
        final firstPlane = a.origin.dot(axis);
        final secondPlane = b.origin.dot(axis);
        final planeToleranceMm = 0.05;
        final supportsWidth = (Math.abs(firstPlane - minWidth) <= planeToleranceMm
          && Math.abs(secondPlane - maxWidth) <= planeToleranceMm) || (Math.abs(secondPlane - minWidth)
          <= planeToleranceMm && Math.abs(firstPlane - maxWidth) <= planeToleranceMm);
        if (!supportsWidth) continue;
        final widthMm = maxWidth - minWidth;
        final fingerReach = maxApproach - minApproach;
        if (widthMm < minimumWidthMm - 1e-6
          || widthMm > maximumWidthMm + 1e-6 || fingerReach > fingerLengthMm + 1e-6) {
          continue;
        }
        final score = Math.abs(widthMm - nominalWidthMm);
        final alignment = preferred == null ? 0.0 : Math.abs(axis.dot(preferred));
        if (score > selectedScore + 1e-6
          || (Math.abs(score - selectedScore) <= 1e-6 && alignment <= selectedAlignment)) {
          continue;
        }
        final contact = axis.scale((minWidth
          + maxWidth) / 2).add(depth.scale((minDepth + maxDepth) / 2)).add(normal.scale(minApproach));
        // The TCP sits at the finger tips. Local +Z runs from the flange through
        // the fingers into the part, opposite the outward approach direction.
        final toolZ = normal.negate();
        final toolY = toolZ.cross(axis).normalized();
        // Quat stores columns. Preserve the tool's X, Y and Z basis as columns.
        final rotation = Quat.fromColumnMajorMatrix([
          axis.x,
          axis.y,
          axis.z,
          toolY.x,
          toolY.y,
          toolY.z,
          toolZ.x,
          toolZ.y,
          toolZ.z
        ]);
        selected = GraspFrame(contact:, widthAxis: axis, approachAxis: normal, widthMm:, toolRotation: rotation);
        selectedScore = score;
        selectedAlignment = alignment;
      }
    }
    if (selected
      == null) {
      throw 'No opposing planar grasp fits ${minimumWidthMm}–${maximumWidthMm} mm jaws and ${fingerLengthMm} mm fingers';
    }
    return selected;
  }

  static function canonical(axis:Vec3):Vec3 {
    final value = axis.normalized();
    final sign = if (Math.abs(value.x) > 1e-9) value.x else if (Math.abs(value.y) > 1e-9) value.y else value.z;
    return sign < 0 ? value.negate() : value;
  }
}
