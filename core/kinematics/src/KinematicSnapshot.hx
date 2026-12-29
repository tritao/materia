package materia.kinematics;

import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.units.Angle;
import std.units.Length;

/**
 * World poses of every body and frame, and every movable joint's world
 * origin and axis, for one `KinematicState`. `evaluate` reuses its arrays,
 * so one snapshot serves any number of states without allocating. Repeated
 * evaluations reuse the result when DOF values and immutable root poses match.
 */
class KinematicSnapshot {
  /** Joint values after couplings, per joint. */
  final values:Array<Float>;
  /** World pose per body, seven floats each. */
  final poses:Array<Float>;
  /** World origin and unit axis per joint (valid for movable joints), three floats each. */
  final origins:Array<Float>;
  final axes:Array<Float>;
  final scratch:Array<Float> = [for (_ in 0...21) 0.0];
  var evaluated = false;
  final roots:Array<Int>;
  /** Flat cache of previous root poses (seven floats per root) to avoid allocations. */
  final previousRoots:Array<Float>;

  public function new(public final model:KinematicModel) {
    if (model == null) throw "Kinematic snapshot requires a model";
    roots = [for (body in model.bodyOrder) if (model.bodyParentJoint[body] < 0) body];
    previousRoots = [for (_ in 0...roots.length * 7) 0.0];
    values = [for (_ in 0...model.jointCount()) 0.0];
    poses = [for (_ in 0...model.bodyCount() * 7) 0.0];
    origins = [for (_ in 0...model.jointCount() * 3) 0.0];
    axes = [for (_ in 0...model.jointCount() * 3) 0.0];
  }

  /** Convenience: a new snapshot evaluated at `state`. */
  public static function of(state:KinematicState):KinematicSnapshot {
    final snapshot = KinematicSnapshot(state.model);
    snapshot.evaluate(state);
    return snapshot;
  }

  public function evaluate(state:KinematicState):Void {
    if (state == null || state.model != model) throw "Kinematic snapshot requires a state of its own model";
    if (state.q.length
      != model.dofCount()) {
      throw 'Kinematic snapshot requires ${model.dofCount()} DOF values, got ${state.q.length}';
    }
    var same = evaluated;
    // Driving joints retain the evaluated DOF values, independent of the
    // caller's mutable q array. Reuse them rather than copying another key.
    if (same) {
      for (i in 0...model.dofCount()) {
        if (state.q[i] != values[model.dofJoint[i]]) {
          same = false;
          break;
        }
      }
    }
    if (same) {
      for (i in 0...roots.length) {
        final root = state.rootPose(roots[i]);
        final o = i * 7;
        if (root.x != previousRoots[o] || root.y != previousRoots[o + 1] || root.z != previousRoots[o + 2]
          || root.qx != previousRoots[o + 3] || root.qy != previousRoots[o + 4] || root.qz != previousRoots[o + 5]
          || root.qw != previousRoots[o + 6]) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    evaluated = false;
    evaluateValues(state.q);
    for (body in roots) {
      final root = state.rootPose(body);
      final o = body * 7;
      poses[o] = root.x;
      poses[o + 1] = root.y;
      poses[o + 2] = root.z;
      poses[o + 3] = root.qx;
      poses[o + 4] = root.qy;
      poses[o + 5] = root.qz;
      poses[o + 6] = root.qw;
    }
    final parentTJoint = model.jointParentTJoint;
    final jointTChild = model.jointJointTChild;
    final jointAxis = model.jointAxis;
    for (joint in model.jointOrder) {
      final parentOffset = model.jointParent[joint] * 7;
      final childOffset = model.jointChild[joint] * 7;
      // scratch[0..6]: world joint frame; scratch[7..13]: motion; scratch[14..20]: frame after motion.
      Transform3.composeFlat(poses, parentOffset, parentTJoint, joint * 7, scratch, 0);
      final kind = model.jointKind[joint];
      if (kind == JointKind.Fixed) {
        Transform3.composeFlat(scratch, 0, jointTChild, joint * 7, poses, childOffset);
        continue;
      }
      final a = joint * 3;
      final ax = jointAxis[a];
      final ay = jointAxis[a + 1];
      final az = jointAxis[a + 2];
      origins[a] = scratch[0];
      origins[a + 1] = scratch[1];
      origins[a + 2] = scratch[2];
      Transform3.rotateFlat(scratch, 0, ax, ay, az, axes, a);
      final value = values[joint];
      if (kind == JointKind.Revolute) {
        final s = Math.sin(value * 0.5);
        scratch[7] = 0.0;
        scratch[8] = 0.0;
        scratch[9] = 0.0;
        scratch[10] = ax * s;
        scratch[11] = ay * s;
        scratch[12] = az * s;
        scratch[13] = Math.cos(value * 0.5);
      } else {
        scratch[7] = ax * value;
        scratch[8] = ay * value;
        scratch[9] = az * value;
        scratch[10] = 0.0;
        scratch[11] = 0.0;
        scratch[12] = 0.0;
        scratch[13] = 1.0;
      }
      Transform3.composeFlat(scratch, 0, scratch, 7, scratch, 14);
      Transform3.composeFlat(scratch, 14, jointTChild, joint * 7, poses, childOffset);
    }
    for (i in 0...roots.length) state.rootPose(roots[i]).writeFlat(previousRoots, i * 7);
    evaluated = true;
  }

  function evaluateValues(q:Array<Float>):Void {
    if (q.length
      != model.dofCount()) {
      throw 'Kinematic snapshot requires ${model.dofCount()} DOF values, got ${q.length}';
    }
    for (joint in model.jointValueOrder) {
      final source = model.jointSource[joint];
      if (source >= 0) values[joint] = values[source] * model.jointRatio[joint] + model.jointOffset[joint];
      else if (source == KinematicModel.COMBINED) {
        var sum = model.jointConstant[joint];
        for (term in model.jointTermStart[joint]...model.jointTermStart[joint
          + 1]) {
          sum += model.jointTermScale[term] * q[model.jointTermDof[term]];
        }
        values[joint] = sum;
      } else {
        final dof = model.jointDof[joint];
        values[joint] = dof < 0 ? 0.0 : q[dof];
      }
    }
  }

  public function jointValue(joint:Int):Float {
    requireEvaluated();
    return values[joint];
  }

  /** Evaluated coordinate of a revolute joint (including coupled joints) as a typed `Angle`. */
  public function jointAngle(joint:Int):Result<Angle, String> {
    if (!evaluated) return Err("Kinematic snapshot has not been evaluated");
    if (joint < 0 || joint >= model.jointCount()) return Err('Kinematic joint index $joint is out of range');
    if (model.jointKind[joint] != JointKind.Revolute)
      return Err('Kinematic joint "${model.jointIds[joint]}" is not revolute');
    return Ok(Angle.rad(values[joint]));
  }

  /** Evaluated travel of a prismatic joint (including coupled joints) as a typed `Length`. */
  public function jointLength(joint:Int):Result<Length, String> {
    if (!evaluated) return Err("Kinematic snapshot has not been evaluated");
    if (joint < 0 || joint >= model.jointCount()) return Err('Kinematic joint index $joint is out of range');
    if (model.jointKind[joint] != JointKind.Prismatic)
      return Err('Kinematic joint "${model.jointIds[joint]}" is not prismatic');
    return Ok(Length.m(values[joint]));
  }

  /** Evaluated coordinate of a movable joint (including coupled joints) as a typed `JointValue`. */
  public function jointQuantity(joint:Int):Result<JointValue, String> {
    if (!evaluated) return Err("Kinematic snapshot has not been evaluated");
    if (joint < 0 || joint >= model.jointCount()) return Err('Kinematic joint index $joint is out of range');
    return switch model.jointKind[joint] {
      case JointKind.Revolute: Ok(JointValue.Revolute(Angle.rad(values[joint])));
      case JointKind.Prismatic: Ok(JointValue.Prismatic(Length.m(values[joint])));
      case JointKind.Fixed: Err('Kinematic joint "${model.jointIds[joint]}" is fixed');
    };
  }

  public function bodyPose(body:Int):Transform3 {
    requireEvaluated();
    return Transform3.readFlat(poses, body * 7);
  }

  public function framePose(frame:Int):Transform3 {
    requireEvaluated();
    Transform3.composeFlat(poses, model.frameBody[frame] * 7, model.frameOffset, frame * 7, scratch, 0);
    return Transform3.readFlat(scratch, 0);
  }

  /** Writes a body's world pose (seven floats) into `out` at `offset`. */
  public function bodyPoseInto(body:Int, out:Array<Float>, offset:Int):Void {
    requireEvaluated();
    final o = body * 7;
    for (i in 0...7) out[offset + i] = poses[o + i];
  }

  /** Writes the world pose of `body · bodyTPoint` (seven floats at `pointOffset`) into `out` at `offset`. */
  public function attachedPoseInto(body:Int,
      bodyTPoint:Array<Float>, pointOffset:Int, out:Array<Float>, offset:Int):Void {
    requireEvaluated();
    Transform3.composeFlat(poses, body * 7, bodyTPoint, pointOffset, out, offset);
  }

  /** World origin of a movable joint's frame (its position before its own motion). */
  public function jointOrigin(joint:Int):Vec3 {
    requireEvaluated();
    final a = joint * 3;
    return Vec3(origins[a], origins[a + 1], origins[a + 2]);
  }

  /** World direction of a movable joint's axis. */
  public function jointWorldAxis(joint:Int):Vec3 {
    requireEvaluated();
    final a = joint * 3;
    return Vec3(axes[a], axes[a + 1], axes[a + 2]);
  }

  /**
   * Geometric Jacobian, 6 x dofCount, row-major (rows 0..2 linear velocity of
   * the frame origin, rows 3..5 angular velocity), in world coordinates.
   * Writes into `out` when given (resized as needed) and returns it.
   */
  public function frameJacobian(frame:Int, ?out:Array<Float>):Array<Float> {
    requireEvaluated();
    Transform3.composeFlat(poses, model.frameBody[frame] * 7, model.frameOffset, frame * 7, scratch, 0);
    return pointJacobian(model.frameBody[frame], scratch[0], scratch[1], scratch[2], out);
  }

  /** As `frameJacobian`, at a body's own origin. */
  public function bodyJacobian(body:Int, ?out:Array<Float>):Array<Float> {
    requireEvaluated();
    final o = body * 7;
    return pointJacobian(body, poses[o], poses[o + 1], poses[o + 2], out);
  }

  /** As `frameJacobian`, for a world point `(px, py, pz)` moving rigidly with `body`. */
  public function pointJacobian(body:Int, px:Float, py:Float, pz:Float, ?out:Array<Float>):Array<Float> {
    requireEvaluated();
    final n = model.dofCount();
    final result = out ?? [];
    final size = 6 * n;
    if (result.length != size) result.resize(size);
    for (i in 0...size) result[i] = 0.0;
    for (joint in model.bodyChain[body]) {
      final a = joint * 3;
      final ax = axes[a];
      final ay = axes[a + 1];
      final az = axes[a + 2];
      final prismatic = model.jointKind[joint] == JointKind.Prismatic;
      final rx = px - origins[a];
      final ry = py - origins[a + 1];
      final rz = pz - origins[a + 2];
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
        final dof = model.jointTermDof[term];
        final scale = model.jointTermScale[term];
        if (prismatic) {
          result[dof] += scale * ax;
          result[n + dof] += scale * ay;
          result[2 * n + dof] += scale * az;
        } else {
          result[dof] += scale * (ay * rz - az * ry);
          result[n + dof] += scale * (az * rx - ax * rz);
          result[2 * n + dof] += scale * (ax * ry - ay * rx);
          result[3 * n + dof] += scale * ax;
          result[4 * n + dof] += scale * ay;
          result[5 * n + dof] += scale * az;
        }
      }
    }
    return result;
  }

  /**
   * As `pointJacobian`, but only for the DOFs in `layout`: writes 6 rows of
   * `layout.width` columns into `out` (which must hold 6 x width values).
   * Allocates nothing.
   */
  public function pointJacobianColumns(body:Int,
      px:Float, py:Float, pz:Float, layout:JacobianLayout, out:Array<Float>):Void {
    requireEvaluated();
    final w = layout.width;
    for (i in 0...6 * w) out[i] = 0.0;
    for (joint in model.bodyChain[body]) {
      final a = joint * 3;
      final ax = axes[a];
      final ay = axes[a + 1];
      final az = axes[a + 2];
      final prismatic = model.jointKind[joint] == JointKind.Prismatic;
      final rx = px - origins[a];
      final ry = py - origins[a + 1];
      final rz = pz - origins[a + 2];
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
        final column = layout.columnOfDof[model.jointTermDof[term]];
        if (column < 0) continue;
        final scale = model.jointTermScale[term];
        if (prismatic) {
          out[column] += scale * ax;
          out[w + column] += scale * ay;
          out[2 * w + column] += scale * az;
        } else {
          out[column] += scale * (ay * rz - az * ry);
          out[w + column] += scale * (az * rx - ax * rz);
          out[2 * w + column] += scale * (ax * ry - ay * rx);
          out[3 * w + column] += scale * ax;
          out[4 * w + column] += scale * ay;
          out[5 * w + column] += scale * az;
        }
      }
    }
    // A moving root: the world twist about the root's origin moves the point by v + ω × (p − o).
    final root = model.bodyRoot[body];
    final block = layout.blockOfRoot[root];
    if (block < 0) return;
    final c = layout.rootColumns[block];
    final o = root * 7;
    final rx = px - poses[o];
    final ry = py - poses[o + 1];
    final rz = pz - poses[o + 2];
    if (layout.rootModes[block] == RootMotion.Planar) {
      out[c] = 1.0;
      out[w + c + 1] = 1.0;
      out[c + 2] = -ry;
      out[w + c + 2] = rx;
      out[5 * w + c + 2] = 1.0;
    } else {
      for (axis in 0...3) out[axis * w + c + axis] = 1.0;
      // ω along x, y, z: linear e × r, angular e.
      out[w + c + 3] = -rz;
      out[2 * w + c + 3] = ry;
      out[3 * w + c + 3] = 1.0;
      out[c + 4] = rz;
      out[2 * w + c + 4] = -rx;
      out[4 * w + c + 4] = 1.0;
      out[c + 5] = -ry;
      out[w + c + 5] = rx;
      out[5 * w + c + 5] = 1.0;
    }
  }

  function requireEvaluated():Void {
    if (!evaluated) throw "Kinematic snapshot has not been evaluated";
  }
}
