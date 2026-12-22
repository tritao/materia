package materia.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;

/** Rigid-frame arithmetic shared by CAD generators and project consumers. */
class AssemblyFrames {
  public static function identity():AssemblyFrame return {x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1};

  /** Right-handed section frame with local Z along a declared unit normal. */
  public static function sectionFrame(direction:{x:Float, y:Float, z:Float}, sourceId:String):AssemblyFrame {
    if (direction == null) throw "Missing section direction: " + sourceId;
    var n = direction, length = Math.sqrt(n.x * n.x + n.y * n.y + n.z * n.z);
    if (!Math.isFinite(length) || Math.abs(length - 1) > 1e-7) throw "Invalid section direction: " + sourceId;
    var x = Math.abs(n.z) < 0.9 ? {
      x: -n.y, y: n.x, z: 0.0
    }
      : {x: n.z, y: 0.0, z: -n.x};
    var scale = Math.sqrt(x.x * x.x + x.y * x.y + x.z * x.z);
    x = {x: x.x / scale, y: x.y / scale, z: x.z / scale};
    var y = {x: n.y * x.z - n.z * x.y, y: n.z * x.x - n.x * x.z, z: n.x * x.y - n.y * x.x};
    var yScale = Math.sqrt(y.x * y.x + y.y * y.y + y.z * y.z);
    y = {x: y.x / yScale, y: y.y / yScale, z: y.z / yScale};
    return fromRotationMatrix(0, 0, 0, [x.x, y.x, n.x, x.y, y.y, n.y, x.z, y.z, n.z]);
  }

  public static function translation(x:Float, y:Float, z:Float):AssemblyFrame return {
    x: x,
    y: y,
    z: z,
    qx: 0,
    qy: 0,
    qz: 0,
    qw: 1
  };

  /**
		How far a rotation matrix may be from orthonormal (the largest entry of RᵀR − I) and still be taken as a
		rotation: the rounding of entries written to six decimal places. Computed matrices are within 1e-15.
	*/
  public static inline var ROTATION_TOLERANCE:Float = 1e-6;

  /**
		Build a frame from a row-major 3x3 rotation matrix and an origin. The matrix must be a proper rotation
		(orthonormal columns, determinant +1, within `ROTATION_TOLERANCE`): a singular or scaled matrix has a
		quaternion, but not one that means anything, so it is refused rather than normalized into some turn.
	*/
  public static function fromRotationMatrix(x:Float, y:Float, z:Float, matrix:Array<Float>):AssemblyFrame {
    if (matrix == null || matrix.length != 9) throw "Assembly rotation matrix must have nine values";
    for (value in matrix) if (!Math.isFinite(value)) throw "Assembly rotation matrix must be finite";
    var m00 = matrix[0], m01 = matrix[1], m02 = matrix[2];
    var m10 = matrix[3], m11 = matrix[4], m12 = matrix[5];
    var m20 = matrix[6], m21 = matrix[7], m22 = matrix[8];
    var departure = 0.0;
    for (i in 0...3) for (j in 0...3) {
      var dot = matrix[i] * matrix[j] + matrix[3 + i] * matrix[3 + j] + matrix[6 + i] * matrix[6 + j];
      departure = Math.max(departure, Math.abs(dot - (i == j ? 1.0 : 0.0)));
    }
    var determinant = m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20);
    if (departure > ROTATION_TOLERANCE || determinant
      < 0)
      throw 'Assembly rotation matrix [${matrix.join(", ")}] is not a rotation: its columns are $departure from orthonormal'
        + ' and its determinant is $determinant';
    var qx:Float, qy:Float, qz:Float, qw:Float;
    var trace = m00 + m11 + m22;
    if (trace > 0) {
      var s = Math.sqrt(trace + 1) * 2;
      qw = s / 4;
      qx = (m21 - m12) / s;
      qy = (m02 - m20) / s;
      qz = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
      var s = Math.sqrt(1 + m00 - m11 - m22) * 2;
      qw = (m21 - m12) / s;
      qx = s / 4;
      qy = (m01 + m10) / s;
      qz = (m02 + m20) / s;
    } else if (m11 > m22) {
      var s = Math.sqrt(1 + m11 - m00 - m22) * 2;
      qw = (m02 - m20) / s;
      qx = (m01 + m10) / s;
      qy = s / 4;
      qz = (m12 + m21) / s;
    } else {
      var s = Math.sqrt(1 + m22 - m00 - m11) * 2;
      qw = (m10 - m01) / s;
      qx = (m02 + m20) / s;
      qy = (m12 + m21) / s;
      qz = s / 4;
    }
    var norm = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    if (!Math.isFinite(norm) || norm < 1e-12) throw "Assembly rotation matrix has no valid quaternion";
    var result:AssemblyFrame = {x: x, y: y, z: z, qx: qx / norm, qy: qy / norm, qz: qz / norm, qw: qw / norm};
    AssemblyCodec.validateFrame(result);
    return result;
  }

  /** Row-major 3x3 matrix corresponding to the frame's rotation. */
  public static function toRotationMatrix(frame:AssemblyFrame):Array<Float> {
    AssemblyCodec.validateFrame(frame);
    var norm = Math.sqrt(frame.qx * frame.qx + frame.qy * frame.qy + frame.qz * frame.qz + frame.qw * frame.qw);
    var x = frame.qx / norm, y = frame.qy / norm, z = frame.qz / norm, w = frame.qw / norm;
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
    return {x: 0, y: 0, z: 0, qx: Math.sin(radians / 2), qy: 0, qz: 0, qw: Math.cos(radians / 2)};
  }

  public static function turnY(radians:Float):AssemblyFrame {
    if (!Math.isFinite(radians)) throw "Assembly angle must be finite";
    return {x: 0, y: 0, z: 0, qx: 0, qy: Math.sin(radians / 2), qz: 0, qw: Math.cos(radians / 2)};
  }

  /** Motion transform for a joint axis expressed in its parent connector frame. */
  public static function axisMotion(type:AssemblyJointType, axis:AssemblyVector, coordinate:Float):AssemblyFrame {
    if (axis == null || !Math.isFinite(axis.x) || !Math.isFinite(axis.y)
      || !Math.isFinite(axis.z) || !Math.isFinite(coordinate)) throw "Assembly joint motion must be finite";
    var length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (!Math.isFinite(length) || length < 1e-9) throw "Assembly joint axis has zero length";
    var x = axis.x / length, y = axis.y / length, z = axis.z / length;
    if (type == AssemblyJointType.Fixed) return identity();
    if (type == AssemblyJointType.Prismatic) return translation(x * coordinate, y * coordinate, z * coordinate);
    if (type == AssemblyJointType.Revolute || type == AssemblyJointType.Continuous) {
      var sine = Math.sin(coordinate / 2);
      return {x: 0, y: 0, z: 0, qx: x * sine, qy: y * sine, qz: z * sine, qw: Math.cos(coordinate / 2)};
    }
    throw 'Unsupported assembly joint type "$type"';
  }

  /** Frame at a point whose local Y axis (a joint's axis) points along +Z: the axis of a part drawn along Z. */
  public static function axial(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, 1);

  /** Frame at a point whose local Y axis points along -Z: back from a panel device's face, the way wires leave its rear terminals. */
  public static function rearward(x:Float, y:Float, z:Float):AssemblyFrame return alongY(x, y, z, 0, 0, -1);

  /** Frame whose local Y axis points along the supplied vector. */
  public static function alongY(x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):AssemblyFrame {
    var length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (!Math.isFinite(length) || length < 1e-9) throw "Assembly axis has zero length";
    var ux = dx / length, uy = dy / length, uz = dz / length;
    if (uy < -0.999999) return {x: x, y: y, z: z, qx: 1, qy: 0, qz: 0, qw: 0};
    var factor = Math.sqrt(2 * (1 + uy));
    return {x: x, y: y, z: z, qx: uz / factor, qy: 0, qz: -ux / factor, qw: factor / 2};
  }

  public static function compose(parent:AssemblyFrame, child:AssemblyFrame):AssemblyFrame {
    var x = child.x, y = child.y, z = child.z;
    var tx = 2 * (parent.qy * z - parent.qz * y);
    var ty = 2 * (parent.qz * x - parent.qx * z);
    var tz = 2 * (parent.qx * y - parent.qy * x);
    return {
      x: x + parent.qw * tx + parent.qy * tz - parent.qz * ty + parent.x,
      y: y + parent.qw * ty + parent.qz * tx - parent.qx * tz + parent.y,
      z: z + parent.qw * tz + parent.qx * ty - parent.qy * tx + parent.z,
      qx: parent.qw * child.qx + parent.qx * child.qw + parent.qy * child.qz - parent.qz * child.qy,
      qy: parent.qw * child.qy - parent.qx * child.qz + parent.qy * child.qw + parent.qz * child.qx,
      qz: parent.qw * child.qz + parent.qx * child.qy - parent.qy * child.qx + parent.qz * child.qw,
      qw: parent.qw * child.qw - parent.qx * child.qx - parent.qy * child.qy - parent.qz * child.qz
    };
  }

  /** Return a copy of `frame` translated by `(dx, dy, dz)` in the same parent frame. */
  public static function translated(frame:AssemblyFrame, dx:Float, dy:Float, dz:Float):AssemblyFrame return {
    x: frame.x + dx,
    y: frame.y + dy,
    z: frame.z + dz,
    qx: frame.qx,
    qy: frame.qy,
    qz: frame.qz,
    qw: frame.qw
  };

  /** Return a copy of `frame` with its translation replaced by `(x, y, z)`. */
  public static function withTranslation(frame:AssemblyFrame, x:Float, y:Float, z:Float):AssemblyFrame return {
    x: x,
    y: y,
    z: z,
    qx: frame.qx,
    qy: frame.qy,
    qz: frame.qz,
    qw: frame.qw
  };

  public static function inverse(frame:AssemblyFrame):AssemblyFrame {
    var x = -frame.x, y = -frame.y, z = -frame.z;
    var qx = -frame.qx, qy = -frame.qy, qz = -frame.qz, qw = frame.qw;
    var tx = 2 * (qy * z - qz * y);
    var ty = 2 * (qz * x - qx * z);
    var tz = 2 * (qx * y - qy * x);
    return {
      x: x + qw * tx + qy * tz - qz * ty,
      y: y + qw * ty + qz * tx - qx * tz,
      z: z + qw * tz + qx * ty - qy * tx,
      qx: qx,
      qy: qy,
      qz: qz,
      qw: qw
    };
  }

  /** Writes the rigid inverse into caller-owned storage (retained for app callers). */
  public static function inverseInto(frame:AssemblyFrame, target:AssemblyFrame):Void {
    var x = -frame.x, y = -frame.y, z = -frame.z;
    target.qx = -frame.qx;
    target.qy = -frame.qy;
    target.qz = -frame.qz;
    target.qw = frame.qw;
    var tx = 2 * (target.qy * z - target.qz * y);
    var ty = 2 * (target.qz * x - target.qx * z);
    var tz = 2 * (target.qx * y - target.qy * x);
    target.x = x + target.qw * tx + target.qy * tz - target.qz * ty;
    target.y = y + target.qw * ty + target.qz * tx - target.qx * tz;
    target.z = z + target.qw * tz + target.qx * ty - target.qy * tx;
  }

  public static function transformPoint(frame:AssemblyFrame,
      x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    var result = {x: 0.0, y: 0.0, z: 0.0};
    transformPointInto(frame, x, y, z, result);
    return result;
  }

  /** Writes a transformed point into caller-owned storage. */
  public static function transformPointInto(frame:AssemblyFrame,
      x:Float,
      y:Float,
      z:Float,
      target:{x:Float, y:Float, z:Float}):Void {
    var tx = 2 * (frame.qy * z - frame.qz * y);
    var ty = 2 * (frame.qz * x - frame.qx * z);
    var tz = 2 * (frame.qx * y - frame.qy * x);
    target.x = x + frame.qw * tx + frame.qy * tz - frame.qz * ty + frame.x;
    target.y = y + frame.qw * ty + frame.qz * tx - frame.qx * tz + frame.y;
    target.z = z + frame.qw * tz + frame.qx * ty - frame.qy * tx + frame.z;
  }

  public static function transformVector(frame:AssemblyFrame,
      x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    var tx = 2 * (frame.qy * z - frame.qz * y);
    var ty = 2 * (frame.qz * x - frame.qx * z);
    var tz = 2 * (frame.qx * y - frame.qy * x);
    return {
      x: x + frame.qw * tx + frame.qy * tz - frame.qz * ty,
      y: y + frame.qw * ty + frame.qz * tx - frame.qx * tz,
      z: z + frame.qw * tz + frame.qx * ty - frame.qy * tx
    };
  }

  /** Convert a wire `AssemblyFrame` to a `spatialkit.Transform3`, scaling translation by `metresPerUnit`. */
  public static function toTransform(frame:AssemblyFrame, metresPerUnit:Float = 1.0):Transform3 {
    if (frame == null || !Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0.0) throw "Invalid assembly frame transform conversion";
    return new Transform3(frame.x * metresPerUnit,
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
    return {
      x: transform.x * unitsPerMetre,
      y: transform.y * unitsPerMetre,
      z: transform.z * unitsPerMetre,
      qx: transform.qx,
      qy: transform.qy,
      qz: transform.qz,
      qw: transform.qw
    };
  }
}
