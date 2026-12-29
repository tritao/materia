package materia.motion.robot;

import materia.kinematics.FrameOrientation;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseMath;
import materia.robot.manipulation.IkOptions;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

/** The hard tool task shared by pose IK, differential IK and path checks. */
class ToolFreedom {
  public final orientationTolerance:Float;

  function new(public final target:Transform3, public final orientation:FrameOrientation, tolerance:Float) {
    orientationTolerance = tolerance;
  }

  public static function of(target:Transform3, policy:Null<OrientationPolicy>, tolerance:Float):ToolFreedom {
    return switch policy ?? OrientationPolicy.Interpolated {
      case Fixed | Interpolated:
        ToolFreedom(target, Full, tolerance);
      case FreeAboutTool:
        ToolFreedom(target, Axis(0, 0, 1), tolerance);
      case Free:
        ToolFreedom(target, FrameOrientation.Free, tolerance);
      case Cone(axis, halfAngle):
        final unit = coneAxis(axis, halfAngle);
        // Rotate local Z onto the cone's axis, which is in the path frame.
        var qx = -unit[1];
        var qy = unit[0];
        var qw = 1.0 + unit[2];
        if (qw < 1e-12) {
          qx = 1.0;
          qy = 0.0;
          qw = 0.0;
        }
        final norm = Math.sqrt(qx * qx + qy * qy + qw * qw);
        ToolFreedom(Transform3(target.x, target.y, target.z, qx / norm, qy / norm, 0, qw / norm),
          Axis(0, 0, 1),
          halfAngle);
    };
  }

  public function options(tolerance:IkTolerance, ?preference:Transform3):IkOptions {
    final result = IkOptions(tolerance.position,
      orientationTolerance, tolerance.maxIterations, tolerance.damping).freedom(orientation);
    if (preference != null) {
      switch orientation {
        case Full:
        default:
          result.preferringOrientation(Quat(preference.qx, preference.qy, preference.qz, preference.qw));
      }
    }
    return result;
  }

  public static function isFull(policy:Null<OrientationPolicy>):Bool return policy == null || switch policy {
    case Fixed | Interpolated:
      true;
    default:
      false;
  };

  public static function orientationError(actual:Transform3, desired:Transform3, policy:OrientationPolicy):Float {
    final task = of(desired, policy, 0.0);
    return switch task.orientation {
      case Full:
        PoseMath.angle(actual, desired);
      case Free:
        0.0;
      case Axis(_, _, _):
        Math.max(0.0, axisAngle(toolAxis(actual), toolAxis(task.target)) - task.orientationTolerance);
    };
  }

  /** Rows that project a six-component twist onto the hard task at this pose. */
  public static function twistRows(actual:Transform3, policy:Null<OrientationPolicy>):Array<Array<Float>> {
    final task = of(actual, policy, 0.0);
    final rows = [[1.0, 0, 0, 0, 0, 0], [0.0, 1, 0, 0, 0, 0], [0.0, 0, 1, 0, 0, 0]];
    switch task.orientation {
      case Full:
        for (i in 0...3) rows.push([for (j in 0...6) j == i + 3 ? 1.0 : 0.0]);
      case Free:
      case Axis(_, _, _):
        final z = toolAxis(actual);
        // Choose the coordinate least aligned with the tool axis.
        final coordinate = if (Math.abs(z[0]) <= Math.abs(z[1])
          && Math.abs(z[0]) <= Math.abs(z[2])) 0 else if (Math.abs(z[1]) <= Math.abs(z[2])) 1 else 2;
        final basis = [for (i in 0...3)(i == coordinate ? 1.0 : 0.0) - z[coordinate] * z[i]];
        final length = Math.sqrt(basis[0] * basis[0] + basis[1] * basis[1] + basis[2] * basis[2]);
        for (i in 0...3) basis[i] /= length;
        final other = [
          z[1] * basis[2] - z[2] * basis[1],
          z[2] * basis[0] - z[0] * basis[2],
          z[0] * basis[1] - z[1] * basis[0]
        ];
        rows.push([0.0, 0, 0, basis[0], basis[1], basis[2]]);
        rows.push([0.0, 0, 0, other[0], other[1], other[2]]);
    }
    return rows;
  }

  /** Angular path rate that the hard task actually requires, in the path frame. */
  public static function requiredAngular(actual:Transform3,
      angular:ReadonlyArray<Float>, policy:Null<OrientationPolicy>):ReadonlyArray<Float> {
    if (isFull(policy)) return angular;
    if (policy is Cone(_, _)) {
      return [0.0, 0.0, 0.0]; // Its axis is constant in the path frame.
    }
    final required = [0.0, 0.0, 0.0];
    for (row in twistRows(actual, policy)) {
      var value = 0.0;
      for (axis in 0...3) value += row[axis + 3] * angular[axis];
      for (axis in 0...3) required[axis] += row[axis + 3] * value;
    }
    return required;
  }

  public static function toolAxis(pose:Transform3):Array<Float> return [
    2.0 * (pose.qx * pose.qz + pose.qw * pose.qy),
    2.0 * (pose.qy * pose.qz - pose.qw * pose.qx),
    1.0 - 2.0 * (pose.qx * pose.qx + pose.qy * pose.qy)
  ];

  static function axisAngle(a:Array<Float>, b:Array<Float>):Float {
    final x = a[1] * b[2] - a[2] * b[1];
    final y = a[2] * b[0] - a[0] * b[2];
    final z = a[0] * b[1] - a[1] * b[0];
    return Math.atan2(Math.sqrt(x * x + y * y + z * z), a[0] * b[0] + a[1] * b[1] + a[2] * b[2]);
  }

  static function coneAxis(axis:materia.motion.path.Direction3, halfAngle:Float):Array<Float> {
    if (axis == null || !Math.isFinite(halfAngle) || halfAngle < 0
      || halfAngle > Math.PI) {
      throw "Invalid orientation cone";
    }
    return axis.components();
  }
}
