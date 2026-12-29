package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.machine.welding.WeldProbeGeometry.WeldProbeFace;

/** Conservative plane-intersection uncertainty in the CAD model's length unit. */
class WeldProbeRegionBounds {
  public function new(public final halfU:Float, public final halfV:Float, public final normalTravel:Float,
      public final tiltU:Float, public final tiltV:Float) {}
}

/** Parking error rotates about the chassis origin, not about the workpiece or the arm mount. */
class WeldProbeParkingBounds implements WeldProbeUncertainty {
  final workInRoot:AssemblyFrame;

  public function new(final rootInWork:AssemblyFrame, final translation:Vector, final yaw:Float) {
    if (rootInWork == null || translation == null
      || translation.x < 0 || translation.y < 0 || translation.z < 0 || !Math.isFinite(yaw) || yaw < 0 || yaw >= Math.PI
      / 2) {
      throw "Probe parking uncertainty needs a nominal chassis frame, nonnegative translation and yaw below 90 degrees";
    }
    final values = [
      rootInWork.x,
      rootInWork.y,
      rootInWork.z,
      rootInWork.qx,
      rootInWork.qy,
      rootInWork.qz,
      rootInWork.qw
    ];
    for (value in values) {
      if (!Math.isFinite(value)) throw "Probe parking frame must be finite";
    }
    final norm = rootInWork.qx
      * rootInWork.qx + rootInWork.qy * rootInWork.qy + rootInWork.qz * rootInWork.qz + rootInWork.qw * rootInWork.qw;
    if (Math.abs(norm - 1) > 1e-6) throw "Probe parking frame needs a unit rotation";
    workInRoot = AssemblyFrames.inverse(rootInWork);
  }

  function rootDirection(direction:Vector):Vector {
    final result = AssemblyFrames.transformVector(workInRoot, direction.x, direction.y, direction.z);
    return Vector(result.x, result.y, result.z);
  }

  /** Exact extrema of the yaw displacement projected on an arbitrary axis. */
  function yawProjection(point:Vector, axis:Vector):Float {
    final a = axis.x * point.x + axis.y * point.y;
    final b = -axis.x * point.y + axis.y * point.x;
    function magnitude(angle:Float):Float return Math.abs(a * (Math.cos(angle) - 1) + b * Math.sin(angle));
    var bound = Math.max(magnitude(-yaw), magnitude(yaw));
    final critical = Math.atan2(b, a);
    for (turn in -2...3) {
      final angle = critical + turn * Math.PI;
      if (angle >= -yaw && angle <= yaw) bound = Math.max(bound, magnitude(angle));
    }
    return bound;
  }

  function projected(point:Vector, axis:Vector):Float return Math.abs(axis.x)
    * translation.x + Math.abs(axis.y) * translation.y + Math.abs(axis.z) * translation.z + yawProjection(point,
    axis);

  public function region(face:WeldProbeFace, point:Vector):WeldProbeRegionBounds {
    if (face == null || point == null) throw "Probe uncertainty needs a nominal face and point";
    final local = AssemblyFrames.transformPoint(workInRoot, point.x, point.y, point.z);
    final p = Vector(local.x, local.y, local.z);
    final normal = rootDirection(face.normal);
    final u = rootDirection(face.u);
    final v = rootDirection(face.v);
    // The tilted search ray meets the nominal plane with at least cos(yaw) normal projection.
    final depth = projected(p, normal) / Math.cos(yaw);
    return WeldProbeRegionBounds(projected(p, u) + depth * yawProjection(normal, u),
      projected(p, v) + depth * yawProjection(normal, v),
      depth,
      yawProjection(normal, u),
      yawProjection(normal, v));
  }

  public function fits(face:WeldProbeFace, point:Vector, inset:Float = 1):Bool {
    final bounds = region(face, point);
    return face.containsRegion(point, bounds.halfU, bounds.halfV, inset);
  }
}
