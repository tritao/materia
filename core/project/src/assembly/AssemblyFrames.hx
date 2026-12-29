package materia.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Rigid-frame wire helpers backed by canonical `materia.spatial.Transform3`. */
class AssemblyFrames {
  public static function identity():AssemblyFrame return fromTransform(Transform3.identity());

  /** Right-handed section frame with local Z along a declared unit normal. */
  public static function sectionFrame(direction:{x:Float, y:Float, z:Float}, sourceId:String):AssemblyFrame {
    if (direction == null) throw "Missing section direction: " + sourceId;
    final length = Vec3(direction.x, direction.y, direction.z).length();
    if (!Math.isFinite(length) || Math.abs(length - 1.0) > 1e-7) throw "Invalid section direction: " + sourceId;
    final result = fromTransform(Transform3.fromAxisZ(Vec3.zero(), Vec3(direction.x, direction.y, direction.z)));
    AssemblyCodec.validateFrame(result);
    return result;
  }

  public static function translation(x:Float, y:Float, z:Float):AssemblyFrame
    return fromTransform(Transform3.fromTranslation(x, y, z));

  /**
    How far a rotation matrix may be from orthonormal (the largest entry of RᵀR − I) and still be taken as a
    rotation: the rounding of entries written to six decimal places. Computed matrices are within 1e-15.
   */
  public static inline final ROTATION_TOLERANCE:Float = 1e-6;

  /**
    Build a frame from a row-major 3x3 rotation matrix and an origin. The matrix must be a proper rotation
    (orthonormal columns, determinant +1, within `ROTATION_TOLERANCE`): a singular or scaled matrix has a
    quaternion, but not one that means anything, so it is refused rather than normalized into some turn.
   */
  public static function fromRotationMatrix(x:Float, y:Float, z:Float, matrix:Array<Float>):AssemblyFrame {
    final result = fromTransform(Transform3.fromRowMajorMatrix(x, y, z, matrix, ROTATION_TOLERANCE));
    AssemblyCodec.validateFrame(result);
    return result;
  }

  /** Row-major 3x3 matrix corresponding to the frame's rotation. */
  public static function toRotationMatrix(frame:AssemblyFrame):Array<Float> {
    AssemblyCodec.validateFrame(frame);
    return toTransform(frame).toRowMajorMatrix();
  }

  public static function turnX(radians:Float):AssemblyFrame {
    if (!Math.isFinite(radians)) throw "Assembly angle must be finite";
    return fromTransform(Transform3.axisAngle(1.0, 0.0, 0.0, radians));
  }

  public static function turnY(radians:Float):AssemblyFrame {
    if (!Math.isFinite(radians)) throw "Assembly angle must be finite";
    return fromTransform(Transform3.axisAngle(0.0, 1.0, 0.0, radians));
  }

  /** Motion transform for a joint axis expressed in its parent connector frame. */
  public static function axisMotion(type:AssemblyJointType, axis:AssemblyVector, coordinate:Float):AssemblyFrame {
    if (!Math.isFinite(axis.x) || !Math.isFinite(axis.y)
      || !Math.isFinite(axis.z) || !Math.isFinite(coordinate)) {
      throw "Assembly joint motion must be finite";
    }
    final vec = Vec3(axis.x, axis.y, axis.z);
    final length = vec.length();
    if (!Math.isFinite(length) || length < 1e-9) throw "Assembly joint axis has zero length";
    final unit = vec.scale(1.0 / length);
    if (type == AssemblyJointType.Fixed) return identity();
    if (type == AssemblyJointType.Prismatic) {
      return fromTransform(Transform3.fromTranslation(unit.x * coordinate, unit.y * coordinate, unit.z * coordinate));
    }
    if (type == AssemblyJointType.Revolute || type == AssemblyJointType.Continuous) {
      return fromTransform(Transform3.axisAngle(unit.x, unit.y, unit.z, coordinate));
    }
    throw 'Unsupported assembly joint type "$type"';
  }

  /** Frame at a point whose local Y axis (a joint's axis) points along +Z: the axis of a part drawn along Z. */
  public static function axial(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, 1);

  /** Frame at a point whose local Y axis points along -Z: back from a panel device's face, the way wires leave its rear terminals. */
  public static function rearward(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, -1);

  /** Frame whose local Y axis points along the supplied vector. */
  public static function alongY(x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):AssemblyFrame
    return fromTransform(Transform3.fromAxisY(Vec3(x, y, z), Vec3(dx, dy, dz)));

  public static function compose(parent:AssemblyFrame, child:AssemblyFrame):AssemblyFrame
    return fromTransform(toTransform(parent).compose(toTransform(child)));

  /** Return a copy of `frame` translated by `(dx, dy, dz)` in the same parent frame. */
  public static function translated(frame:AssemblyFrame, dx:Float, dy:Float, dz:Float):AssemblyFrame
    return fromTransform(toTransform(frame).translated(dx, dy, dz));

  /** Return a copy of `frame` with its translation replaced by `(x, y, z)`. */
  public static function withTranslation(frame:AssemblyFrame, x:Float, y:Float, z:Float):AssemblyFrame
    return fromTransform(toTransform(frame).withTranslation(x, y, z));

  public static function inverse(frame:AssemblyFrame):AssemblyFrame
    return fromTransform(toTransform(frame).inverse());

  public static function transformPoint(frame:AssemblyFrame, x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final p = toTransform(frame).transformPoint(x, y, z);
    return {x: p.x, y: p.y, z: p.z};
  }

  public static function transformVector(frame:AssemblyFrame, x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final v = toTransform(frame).transformVector(x, y, z);
    return {x: v.x, y: v.y, z: v.z};
  }

  /**
    A plain record of `frame`, for a field of an anonymous record. A struct stored straight into such a field does not
    survive on HashLink: the runtime keeps the address of the value's box where a read expects the value.
   */
  public static function record(frame:AssemblyFrame):{
    x:Float,
    y:Float,
    z:Float,
    qx:Float,
    qy:Float,
    qz:Float,
    qw:Float
  } return {
    x: frame.x,
    y: frame.y,
    z: frame.z,
    qx: frame.qx,
    qy: frame.qy,
    qz: frame.qz,
    qw: frame.qw
  };

  /** Convert a wire `AssemblyFrame` to a `materia.spatial.Transform3`, scaling translation by `metresPerUnit`. */
  public static function toTransform(frame:AssemblyFrame, metresPerUnit:Float = 1.0):Transform3 {
    if (!Math.isFinite(metresPerUnit) || metresPerUnit <= 0.0) {
      throw "Invalid assembly frame transform conversion";
    }
    return Transform3(frame.x * metresPerUnit, frame.y * metresPerUnit, frame.z * metresPerUnit, frame.qx, frame.qy,
      frame.qz, frame.qw);
  }

  /** Convert a `materia.spatial.Transform3` to a wire `AssemblyFrame`, scaling translation by `unitsPerMetre`. */
  public static function fromTransform(transform:Transform3, unitsPerMetre:Float = 1.0):AssemblyFrame {
    if (!Math.isFinite(unitsPerMetre) || unitsPerMetre <= 0.0) throw "Invalid assembly frame unit scale";
    return AssemblyFrame(transform.x * unitsPerMetre, transform.y * unitsPerMetre, transform.z * unitsPerMetre,
      transform.qx, transform.qy, transform.qz, transform.qw);
  }
}
