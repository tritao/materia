package materia.kinematics;

import materia.kinematics.JointKind;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Triangle-inequality motion bounds on compiled link geometry, including
 * affine multi-source followers and joints outside the planning group. */
class ClearanceMotionBounds {
  final state:KinematicState;
  final tcpOffset:Transform3;
  final values:Array<Float>;
  final errors:Array<Float>;
  public function new(final model:KinematicModel,
      dofs:Array<Int>,
      state:KinematicState,
      error:Array<Float>,
      final flangeFrame:Int,
      tcpOffset:Transform3,
      final workFrame:Int = -1) {
    if (model == null || state == null || state.model != model || error == null || error.length
      != dofs.length) {
      throw "Motion bounds require one finite neighborhood per coordinate and a state of their model";
    }
    this.state = state.copy();
    this.tcpOffset = Transform3.checked(tcpOffset, "Motion bounds TCP offset");
    if (flangeFrame < 0 || flangeFrame >= model.frameCount()
      || workFrame < -1 || workFrame >= model.frameCount()) {
      throw "Invalid motion bound frame";
    }
    for (i in 0...error.length) {
      if (dofs[i] < 0 || dofs[i] >= model.dofCount() || dofs.indexOf(dofs[i]) != i) throw "Invalid motion bound DOFs";
      if (!Math.isFinite(state.q[dofs[i]])
        || !Math.isFinite(error[i]) || error[i] < 0) {
        throw "Motion neighborhoods must be finite and nonnegative";
      }
    }
    values = [];
    errors = [];
    for (j in 0...model.jointCount()) {
      var value = model.jointConstant[j];
      var bound = 0.0;
      for (t in model.jointTermStart[j]...model.jointTermStart[j + 1]) {
        final d = model.jointTermDof[t];
        final scale = model.jointTermScale[t];
        final i = dofs.indexOf(d);
        value += scale * state.q[d];
        if (i >= 0) bound += Math.abs(scale) * error[i];
      }
      values.push(value);
      errors.push(bound);
    }
  }
  static function norm(values:Array<Float>, at:Int):Float return Math.sqrt(values[at]
    * values[at] + values[at + 1] * values[at + 1] + values[at + 2] * values[at + 2]);

  /** Every point within radius of this link origin moves by at most this much. */
  public function point(link:Int, radius:Float):Float {
    if (!Math.isFinite(radius) || radius < 0) throw "Motion radius must be finite and nonnegative";
    final m = model;
    var body = link;
    var bound = 0.0;
    if (body < 0 || body >= m.bodyCount()) throw "Motion bound link is not in the compiled model";
    while (m.bodyParentJoint[body] >= 0) {
      final j = m.bodyParentJoint[body];
      radius += norm(m.jointJointTChild, 7 * j);
      switch m.jointKind[j] {
        case Revolute:
          bound += radius * errors[j];
        case Prismatic:
          bound += errors[j];
          radius += Math.abs(values[j]) + errors[j];
        case Fixed:
      }
      radius += norm(m.jointParentTJoint, 7 * j);
      body = m.jointParent[j];
    }
    return bound;
  }

  /** Every corner of a hull rigidly attached to `link` (corners in its frame,
   * x y z triples) moves by at most this much. As `point`, except that the
   * first rotary joint below the hull's fixed attachments uses the corners'
   * perpendicular lever to its axis: a shaft's axial length is no lever.
   * The same rule as `ClearanceMotionEnvelope`'s hulls. */
  public function hull(link:Int, corners:Array<Float>):Float {
    if (corners == null || corners.length % 3 != 0) throw "Hull corners must be x y z triples";
    final m = model;
    var body = link;
    var radius = 0.0;
    if (body < 0 || body >= m.bodyCount()) throw "Motion bound link is not in the compiled model";
    var points = [
      for (i in 0...(corners.length / 3).toInt()) Vec3(corners[3 * i], corners[3 * i + 1], corners[3 * i + 2])
    ];
    for (p in points) radius = Math.max(radius, Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z));
    final bound = point(link, radius);
    while (m.bodyParentJoint[body] >= 0) {
      final j = m.bodyParentJoint[body];
      final at = 7 * j;
      radius += norm(m.jointJointTChild, at);
      final child = transform(m.jointJointTChild, at);
      points = [for (p in points) child.transformPoint(p.x, p.y, p.z)];
      switch m.jointKind[j] {
        case Revolute:
          var ax = m.jointAxis[3 * j];
          var ay = m.jointAxis[3 * j + 1];
          var az = m.jointAxis[3 * j + 2];
          final an = Math.sqrt(ax * ax + ay * ay + az * az);
          var lever = 0.0;
          ax /= an;
          ay /= an;
          az /= an;
          for (p in points) {
            final cx = p.y * az - p.z * ay;
            final cy = p.z * ax - p.x * az;
            final cz = p.x * ay - p.y * ax;
            lever = Math.max(lever, Math.sqrt(cx * cx + cy * cy + cz * cz));
          }
          return Math.max(0.0, bound - Math.max(0.0, radius - lever) * errors[j]);
        case Prismatic:
          return bound; // Its descendants travel; keep the generic bound.
        case Fixed:
      }
      final parent = transform(m.jointParentTJoint, at);
      points = [for (p in points) parent.transformPoint(p.x, p.y, p.z)];
      radius += norm(m.jointParentTJoint, at);
      body = m.jointParent[j];
    }
    return bound;
  }

  static function transform(v:Array<Float>, i:Int):Transform3 return Transform3.readFlat(v, i);

  function angular(link:Int):Float {
    final m = model;
    var body = link;
    var bound = 0.0;
    while (m.bodyParentJoint[body] >= 0) {
      final j = m.bodyParentJoint[body];
      if (m.jointKind[j] == JointKind.Revolute) bound += errors[j];
      body = m.jointParent[j];
    }
    return bound;
  }
  /** Includes translation of the moving work frame and rotation of its axes. */
  public function tcp():Float {
    final m = model;
    final frame = flangeFrame;
    final link = m.frameBody[frame];
    final tipRadius = norm(m.frameOffset,
      7 * frame) + Math.sqrt(tcpOffset.x * tcpOffset.x + tcpOffset.y * tcpOffset.y + tcpOffset.z * tcpOffset.z);
    final flange = point(link, tipRadius);
    if (workFrame < 0) return flange;
    final reference = workFrame;
    final workLink = m.frameBody[reference];
    final work = point(workLink, norm(m.frameOffset, 7 * reference));
    // The reference rotation acts on the flange-reference difference.
    final snapshot = KinematicSnapshot.of(state);
    final pose = snapshot.framePose(reference).inverse().compose(snapshot.framePose(frame)).compose(tcpOffset);
    return flange
      + work + angular(workLink) * (Math.sqrt(pose.x * pose.x + pose.y * pose.y + pose.z * pose.z) + flange + work);
  }
}
