package materia.cad.sheetmetal;

import materia.cad.sheetmetal.SheetFlange.FlangeTarget;

/** Return hems edit an isolated sheet graph and derive their bend from the authored hem dimensions. */
class SheetHem {
  public static function add(source:Sheet,
      target:FlangeTarget,
      type:HemType,
      length:Float,
      gap:Float = 0,
      side:SheetSide = A,
      ?radius:Float):Sheet {
    // A hem is not an air bend, so its bulb takes the authored default radius even under a process.
    final bulb = type == Teardrop && radius == null ? source.material.defaultRadius(Math.PI) : radius;
    final dimensions = HemGeometry.derive(type, length, gap, source.thickness(), bulb);
    return SheetFlange.add(source,
      target,
      length,
      side == A ? dimensions.angle : -dimensions.angle,
      dimensions.radius);
  }
}
