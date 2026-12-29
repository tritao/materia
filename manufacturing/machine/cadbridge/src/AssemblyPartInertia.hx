package materia.cadbridge;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;

/** Centroidal CAD inertia in local body axes, with an explicit body-origin offset. SI output. */
class AssemblyPartInertia {
  public static function resolve(part:AssemblyPhysicalPart,
      scale:Float,
      mass:Float,
      origin:Array<Float>):{
        center:Array<Float>,
        tensor:Array<Float>
      } {
    if (part == null || !Math.isFinite(scale) || scale <= 0 || !Math.isFinite(mass) || mass <= 0
      || !Math.isFinite(part.volume) || part.volume <= 0 || part.centerOfMass == null || part.centerOfMass.length != 3
      || origin == null || origin.length != 3) {
      throw "CAD body inertia needs valid mass, units, volume and origin";
    }
    final physicalInertia = part.physicalInertiaKgM2;
    final source = physicalInertia ?? part.inertia;
    if (source == null || source.length != 9) throw "CAD body inertia needs a centroidal tensor";
    var factor = mass / part.volume * scale * scale;
    if (physicalInertia != null) {
      final resolved = part.physicalMassKg;
      if (resolved != null && (!Math.isFinite(resolved) || resolved <= 0))
        throw "CAD body inertia has an invalid reference mass";
      factor = resolved == null ? 1.0 : mass / resolved;
    }
    final center = [for (i in 0...3)(part.centerOfMass[i] - origin[i]) * scale];
    final tensor = [for (value in source) value * factor];
    for (value in center) {
      if (!Math.isFinite(value)) throw "CAD body centre must be finite";
    }
    for (value in tensor) {
      if (!Math.isFinite(value)) throw "CAD body inertia must be finite";
    }
    return {center: center, tensor: tensor};
  }
}
