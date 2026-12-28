package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingPrism;

/** Disjoint convex envelope pieces for the supported planar body family. */
class CastingEnvelope {
  public static function build(width:Float, depth:Float, height:Float, chamfer:Float = 0):Array<CastingPrism> {
    final x = width / 2;
    final y = depth / 2;
    final c = chamfer;
    final profile = c == 0 ? [{x: -x, y: -y}, {x: x, y: -y}, {x: x, y: y}, {x: -x, y: y}] : [
      {x: -x + c, y: -y},
      {x: x - c, y: -y},
      {x: x, y: -y + c},
      {x: x, y: y - c},
      {x: x - c, y: y},
      {x: -x + c, y: y},
      {x: -x, y: y - c},
      {x: -x, y: -y + c}
    ];
    return [{id: "body", profile: profile, height: height, pose: F.identity()}];
  }
}
