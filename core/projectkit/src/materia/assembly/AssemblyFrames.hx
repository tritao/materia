package materia.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;

/** Rigid-frame arithmetic shared by CAD generators and project consumers. */
class AssemblyFrames {
  public static function identity():AssemblyFrame return AssemblyFrame(0, 0, 0, 0, 0, 0, 1);

  /** Right-handed section frame with local Z along a declared unit normal. */
  public static function sectionFrame(direction:{x:Float, y:Float, z:Float}, sourceId:String):AssemblyFrame {
    if (direction == null) throw "Missing section direction: " + sourceId;
    final n = direction, length = Math.sqrt(n.x * n.x + n.y * n.y + n.z * n.z);
    if (!Math.isFinite(length) || Math.abs(length - 1) > 1e-7) throw "Invalid section direction: " + sourceId;
    var x = Math.abs(n.z) < 0.9 ? {
      x: -n.y, y: n.x, z: 0.0
    }
      : {x: n.z, y: 0.0, z: -n.x};
    final scale = Math.sqrt(x.x * x.x + x.y * x.y + x.z * x.z);
    x = {x: x.x / scale, y: x.y / scale, z: x.z / scale};
    var y = {x: n.y * x.z - n.z * x.y, y: n.z * x.x - n.x * x.z, z: n.x * x.y - n.y * x.x};
    final yScale = Math.sqrt(y.x * y.x + y.y * y.y + y.z * y.z);
    y = {x: y.x / yScale, y: y.y / yScale, z: y.z / yScale};
    return fromRotationMatrix(0, 0, 0, [x.x, y.x, n.x, x.y, y.y, n.y, x.z, y.z, n.z]);
  }

  public static function translation(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrame(x, y, z, 0, 0, 0,
    1);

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
    if (matrix == null || matrix.length != 9) throw "Assembly rotation matrix must have nine values";
    for (value in matrix) {
      if (!Math.isFinite(value)) throw "Assembly rotation matrix must be finite";
    }
    final m00 = matrix[0];
    final m01 = matrix[1];
    final m02 = matrix[2];
    final m10 = matrix[3];
    final m11 = matrix[4];
    final m12 = matrix[5];
    final m20 = matrix[6];
    final m21 = matrix[7];
    final m22 = matrix[8];
    var departure = 0.0;
    for (i in 0...3) {
      for (j in 0...3) {
        final dot = matrix[i] * matrix[j] + matrix[3 + i] * matrix[3 + j] + matrix[6 + i] * matrix[6 + j];
        departure = Math.max(departure, Math.abs(dot - (i == j ? 1.0 : 0.0)));
      }
    }
    final determinant = m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20);
    if (departure > ROTATION_TOLERANCE || determinant
      < 0) {
      throw 'Assembly rotation matrix [${matrix.join(", ")}] is not a rotation: its columns are $departure from orthonormal'
        + ' and its determinant is $determinant';
    }
    var qx:Float;
    var qy:Float;
    var qz:Float;
    var qw:Float;
    final trace = m00 + m11 + m22;
    if (trace > 0) {
      final s = Math.sqrt(trace + 1) * 2;
      qw = s / 4;
      qx = (m21 - m12) / s;
      qy = (m02 - m20) / s;
      qz = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
      final s = Math.sqrt(1 + m00 - m11 - m22) * 2;
      qw = (m21 - m12) / s;
      qx = s / 4;
      qy = (m01 + m10) / s;
      qz = (m02 + m20) / s;
    } else if (m11 > m22) {
      final s = Math.sqrt(1 + m11 - m00 - m22) * 2;
      qw = (m02 - m20) / s;
      qx = (m01 + m10) / s;
      qy = s / 4;
      qz = (m12 + m21) / s;
    } else {
      final s = Math.sqrt(1 + m22 - m00 - m11) * 2;
      qw = (m10 - m01) / s;
      qx = (m02 + m20) / s;
      qy = (m12 + m21) / s;
      qz = s / 4;
    }
    final norm = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    if (!Math.isFinite(norm) || norm < 1e-12) throw "Assembly rotation matrix has no valid quaternion";
    final result:AssemblyFrame = AssemblyFrame(x, y, z, qx / norm, qy / norm, qz / norm, qw / norm);
    AssemblyCodec.validateFrame(result);
    return result;
  }

  /** Row-major 3x3 matrix corresponding to the frame's rotation. */
  public static function toRotationMatrix(frame:AssemblyFrame):Array<Float> {
    AssemblyCodec.validateFrame(frame);
    final norm = Math.sqrt(frame.qx * frame.qx + frame.qy * frame.qy + frame.qz * frame.qz + frame.qw * frame.qw);
    final x = frame.qx / norm;
    final y = frame.qy / norm;
    final z = frame.qz / norm;
    final w = frame.qw / norm;
    return [
      1 - 2 * (y * y + z * z),
      2 * (x * y - z * w),
      2 * (x * z + y * w),
      2 * (x * y + z * w),
      1 - 2 * (x * x + z * z),
      2 * (y * z - x * w),
      2 * (x * z - y * w),
      2 * (y * z + x * w),
      1 - 2 * (x * x + y * y)
    ];
  }

  public static function turnX(radians:Float):AssemblyFrame {
    if (!Math.isFinite(radians)) throw "Assembly angle must be finite";
    return AssemblyFrame(0, 0, 0, Math.sin(radians / 2), 0, 0, Math.cos(radians / 2));
  }

  public static function turnY(radians:Float):AssemblyFrame {
    if (!Math.isFinite(radians)) throw "Assembly angle must be finite";
    return AssemblyFrame(0, 0, 0, 0, Math.sin(radians / 2), 0, Math.cos(radians / 2));
  }

  /** Motion transform for a joint axis expressed in its parent connector frame. */
  public static function axisMotion(type:AssemblyJointType, axis:AssemblyVector, coordinate:Float):AssemblyFrame {
    if (!Math.isFinite(axis.x) || !Math.isFinite(axis.y)
      || !Math.isFinite(axis.z) || !Math.isFinite(coordinate)) {
      throw "Assembly joint motion must be finite";
    }
    final length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (!Math.isFinite(length) || length < 1e-9) throw "Assembly joint axis has zero length";
    final x = axis.x / length;
    final y = axis.y / length;
    final z = axis.z / length;
    if (type == AssemblyJointType.Fixed) return identity();
    if (type == AssemblyJointType.Prismatic) return translation(x * coordinate, y * coordinate, z * coordinate);
    if (type == AssemblyJointType.Revolute || type == AssemblyJointType.Continuous) {
      final sine = Math.sin(coordinate / 2);
      return AssemblyFrame(0, 0, 0, x * sine, y * sine, z * sine, Math.cos(coordinate / 2));
    }
    throw 'Unsupported assembly joint type "$type"';
  }

  /** Frame at a point whose local Y axis (a joint's axis) points along +Z: the axis of a part drawn along Z. */
  public static function axial(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, 1);

  /** Frame at a point whose local Y axis points along -Z: back from a panel device's face, the way wires leave its rear terminals. */
  public static function rearward(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, -1);

  /** Frame whose local Y axis points along the supplied vector. */
  public static function alongY(x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):AssemblyFrame {
    final length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (!Math.isFinite(length) || length < 1e-9) throw "Assembly axis has zero length";
    final ux = dx / length;
    final uy = dy / length;
    final uz = dz / length;
    if (uy < -0.999999) return AssemblyFrame(x, y, z, 1, 0, 0, 0);
    final factor = Math.sqrt(2 * (1 + uy));
    return AssemblyFrame(x, y, z, uz / factor, 0, -ux / factor, factor / 2);
  }

  public static function compose(parent:AssemblyFrame, child:AssemblyFrame):AssemblyFrame {
    final x = child.x;
    final y = child.y;
    final z = child.z;
    final tx = 2 * (parent.qy * z - parent.qz * y);
    final ty = 2 * (parent.qz * x - parent.qx * z);
    final tz = 2 * (parent.qx * y - parent.qy * x);
    return AssemblyFrame(x + parent.qw * tx + parent.qy * tz - parent.qz * ty + parent.x, y + parent.qw * ty
      + parent.qz * tx - parent.qx * tz + parent.y, z + parent.qw * tz + parent.qx * ty - parent.qy * tx + parent.z,
      parent.qw * child.qx + parent.qx * child.qw + parent.qy * child.qz - parent.qz * child.qy,
      parent.qw * child.qy - parent.qx * child.qz + parent.qy * child.qw + parent.qz * child.qx,
      parent.qw * child.qz + parent.qx * child.qy - parent.qy * child.qx + parent.qz * child.qw,
      parent.qw * child.qw - parent.qx * child.qx - parent.qy * child.qy - parent.qz * child.qz);
  }

  /** Return a copy of `frame` translated by `(dx, dy, dz)` in the same parent frame. */
  public static function translated(frame:AssemblyFrame, dx:Float, dy:Float,
      dz:Float):AssemblyFrame return AssemblyFrame(frame.x + dx, frame.y + dy, frame.z + dz, frame.qx, frame.qy,
    frame.qz, frame.qw);

  /** Return a copy of `frame` with its translation replaced by `(x, y, z)`. */
  public static function withTranslation(frame:AssemblyFrame, x:Float, y:Float,
      z:Float):AssemblyFrame return AssemblyFrame(x, y, z, frame.qx, frame.qy, frame.qz, frame.qw);

  public static function inverse(frame:AssemblyFrame):AssemblyFrame {
    final x = -frame.x;
    final y = -frame.y;
    final z = -frame.z;
    final qx = -frame.qx;
    final qy = -frame.qy;
    final qz = -frame.qz;
    final qw = frame.qw;
    final tx = 2 * (qy * z - qz * y);
    final ty = 2 * (qz * x - qx * z);
    final tz = 2 * (qx * y - qy * x);
    return AssemblyFrame(x + qw * tx + qy * tz - qz * ty, y + qw * ty + qz * tx - qx * tz,
      z + qw * tz + qx * ty - qy * tx, qx, qy, qz, qw);
  }

  public static function transformPoint(frame:AssemblyFrame,
      x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final tx = 2 * (frame.qy * z - frame.qz * y);
    final ty = 2 * (frame.qz * x - frame.qx * z);
    final tz = 2 * (frame.qx * y - frame.qy * x);
    return {
      x: x + frame.qw * tx + frame.qy * tz - frame.qz * ty + frame.x,
      y: y + frame.qw * ty + frame.qz * tx - frame.qx * tz + frame.y,
      z: z + frame.qw * tz + frame.qx * ty - frame.qy * tx + frame.z
    };
  }

  public static function transformVector(frame:AssemblyFrame,
      x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final tx = 2 * (frame.qy * z - frame.qz * y);
    final ty = 2 * (frame.qz * x - frame.qx * z);
    final tz = 2 * (frame.qx * y - frame.qy * x);
    return {
      x: x + frame.qw * tx + frame.qy * tz - frame.qz * ty,
      y: y + frame.qw * ty + frame.qz * tx - frame.qx * tz,
      z: z + frame.qw * tz + frame.qx * ty - frame.qy * tx
    };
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

  /** Convert a wire `AssemblyFrame` to a `spatialkit.Transform3`, scaling translation by `metresPerUnit`. */
  public static function toTransform(frame:AssemblyFrame, metresPerUnit:Float = 1.0):Transform3 {
    if (!Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0.0) {
      throw "Invalid assembly frame transform conversion";
    }
    return Transform3(frame.x * metresPerUnit,
      frame.y * metresPerUnit,
      frame.z * metresPerUnit,
      frame.qx,
      frame.qy,
      frame.qz,
      frame.qw);
  }

  /** Convert a `spatialkit.Transform3` to a wire `AssemblyFrame`, scaling translation by `unitsPerMetre`. */
  public static function fromTransform(transform:Transform3, unitsPerMetre:Float = 1.0):AssemblyFrame {
    if (!Math.isFinite(unitsPerMetre) || unitsPerMetre <= 0.0) throw "Invalid assembly frame unit scale";
    return AssemblyFrame(transform.x * unitsPerMetre, transform.y * unitsPerMetre, transform.z * unitsPerMetre,
      transform.qx, transform.qy, transform.qz, transform.qw);
  }
}
