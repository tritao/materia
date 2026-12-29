package materia.motion.robot;

import materia.kinematics.ClearanceMotionEnvelope;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.planner.JointPathPolynomial;
import materia.motion.planner.JointPathSamples;
import materia.robot.manipulation.KinematicGroup;

/** Continuous task bounds for the actual quintic, including native lowering.
 * The linearized FK residual is a Bernstein polynomial. Rigid-chain Taylor
 * remainders, authored arc curvature and lowering displacement bound the rest.
 * Unsupported primitives or an inconclusive bound retain dense checking. */
class JointCurveTask {
  final envelope:ClearanceMotionEnvelope;
  final lowering:Array<Float>;
  public private(set) var positionBound:Float = 0.0;
  public private(set) var orientationBound:Float = 0.0;
  public private(set) var positionTolerance:Float = Math.POSITIVE_INFINITY;
  public private(set) var queries:Int = 0;

  function new(final arm:KinematicGroup, final path:PosePath, final curve:JointPathSamples, tolerance:Array<Float>) {
    final lower = curve.q[0].copy();
    final upper = lower.copy();
    for (span in 0...curve.s.length - 1) {
      final controls = JointPathPolynomial.bernstein(JointPathPolynomial.coefficients(curve, span));
      for (j in 0...lower.length) {
        for (value in controls[j]) {
          lower[j] = Math.min(lower[j], value);
          upper[j] = Math.max(upper[j], value);
        }
      }
    }
    lowering = [for (value in tolerance) 1.01 * value];
    for (j in 0...lower.length) {
      lower[j] -= lowering[j];
      upper[j] += lowering[j];
    }
    envelope = ClearanceMotionEnvelope(arm.model,
      arm.stateOf([for (i in 0...lower.length) lower[i] + (upper[i] - lower[i]) * 0.5]),
      {dofs: [for (id in arm.group.jointIds) arm.model.dofIndex(id)], lower: lower, upper: upper},
      {bodies: [], corners: []},
      {
        flangeFrame: arm.model.frameIndex(arm.flangeFrame),
        tcpOffset: arm.flangeTTcp,
        workFrame: arm.workFrame == null ? -1 : arm.model.frameIndex(arm.workFrame)
      });
  }

  public static function prove(arm:KinematicGroup,
      path:PosePath, curve:JointPathSamples, tolerance:Array<Float>):Null<JointCurveTask> {
    if (tolerance == null || tolerance.length != curve.jointCount || tolerance.any(value -> !Math.isFinite(value)
      || value <= 0) || curve.jointCount != arm.group.count()
      || path.authoredGeometry != null || curve.s[0] != 0 || curve.end() != path.length()) {
      return null;
    }
    final allowed = path.primitives[0].startWaypoint().positionTolerance;
    for (primitive in path.primitives) {
      if (!(primitive is materia.motion.path.PoseLine) && !(primitive is materia.motion.path.PoseArc)) return null;
      if (primitive.startWaypoint().positionTolerance != allowed
        || primitive.endWaypoint().positionTolerance != allowed) {
        return null;
      }
    }
    final proof = JointCurveTask(arm, path, curve, tolerance);
    return proof.check() ? proof : null;
  }

  function check():Bool {
    var primitive = 0;
    var offset = 0.0;
    for (span in 0...curve.s.length - 1) {
      final start = curve.s[span];
      final end = curve.s[span + 1];
      while (primitive < path.primitives.length - 1 && start >= offset + path.primitives[primitive].length()) {
        offset += path.primitives[primitive].length();
        primitive++;
      }
      final authored = path.primitives[primitive];
      final length = authored.length();
      if (start < offset || end > offset + length) return false;
      final control = JointPathPolynomial.bernstein(JointPathPolynomial.coefficients(curve, span));
      if (!piece(authored, control, start - offset, Math.min(length, end - offset), 0)) return false;
    }
    return true;
  }

  function piece(primitive:PosePrimitive, control:Array<Array<Float>>, start:Float, end:Float, depth:Int):Bool {
    final halves = JointPathPolynomial.split(control);
    final q = [for (row in halves[0]) row[5]];
    final mid = (start + end) * 0.5;
    final width = end - start;
    final desired = primitive.waypointAt(mid);
    final rates = primitive.derivativesAt(mid);
    final actual = arm.tcpPose(q);
    final jacobian = arm.tcpJacobian(q);
    final n = q.length;
    final errors = [for (j in 0...n) {
      var error = 0.0;
      for (value in control[j]) error = Math.max(error, Math.abs(value - q[j]));
      error;
    }];
    var residual = 0.0;
    var numericScale = 1.0 + Math.abs(actual.x) + Math.abs(actual.y)
      + Math.abs(actual.z) + Math.abs(desired.pose.x) + Math.abs(desired.pose.y) + Math.abs(desired.pose.z);
    for (axis in 0...3) {
      for (j in 0...n) {
        var magnitude = Math.abs(q[j]);
        for (value in control[j]) magnitude = Math.max(magnitude, Math.abs(value));
        numericScale += Math.abs(jacobian[axis * n + j]) * magnitude;
      }
    }
    final roundoff = 1e-9 + 1e-12 * numericScale;
    for (k in 0...6) {
      var sum = 0.0;
      for (axis in 0...3) {
        var component = if (axis
          == 0) actual.x - desired.pose.x else if (axis == 1) actual.y - desired.pose.y else actual.z - desired.pose.z;
        for (j in 0...n) component += jacobian[axis * n + j] * (control[j][k] - q[j]);
        component -= rates.linear[axis] * width * (k / 5.0 - 0.5);
        sum += component * component;
      }
      residual = Math.max(residual, Math.sqrt(sum));
    }
    final curvature = (primitive is materia.motion.path.PoseArc)
      ? Math.sqrt(rates.linearSecond[0] * rates.linearSecond[0]
      + rates.linearSecond[1] * rates.linearSecond[1] + rates.linearSecond[2] * rates.linearSecond[2]) : 0.0;
    // Reserve endpoint-grid roundoff plus scale-dependent FK/Jacobian
    // arithmetic error. Large numerical scales fall back to dense checks.
    final position = residual
      + envelope.tcpLinearizationRemainder(errors) + curvature * width * width / 8 + envelope.tcp(lowering) + roundoff;
    final policy = primitive.orientationPolicy();
    final angularTravel = switch policy {
      case Fixed | Free | Cone(_, _):
        0.0;
      default:
        PoseMath.angle(primitive.startWaypoint().pose, primitive.endWaypoint().pose) * width / primitive.length();
    };
    // Twice the mean angular rate bounds both slerp and normalized lerp.
    final orientation = switch policy {
      case Free:
        0.0;
      default:
        ToolFreedom.orientationError(actual, desired.pose,
          policy) + envelope.angularBound([for (j in 0...n) errors[j] + lowering[j]]) + angularTravel + roundoff;
    };
    final posTolerance = Math.min(primitive.startWaypoint().positionTolerance,
      primitive.endWaypoint().positionTolerance);
    final rotTolerance = Math.min(primitive.startWaypoint().orientationTolerance,
      primitive.endWaypoint().orientationTolerance);
    queries++;
    if (position <= posTolerance && orientation <= rotTolerance) {
      positionBound = Math.max(positionBound, position);
      orientationBound = Math.max(orientationBound, orientation);
      positionTolerance = Math.min(positionTolerance, posTolerance);
      return true;
    }
    if (depth >= 8) return false;
    return piece(primitive, halves[0], start, mid, depth + 1) && piece(primitive, halves[1], mid, end, depth + 1);
  }
}
