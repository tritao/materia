package materia.cam.additive;

import materia.cad.modeling.Axis;
import materia.cad.modeling.Part;

/**
 * Parts to print for testing, built in code so tests need no files. Millimetres, standing on z = 0 and
 * centred on the origin; the caller closes them.
 */
class TestParts {
  /**
   * A 20 mm square block `height` millimetres tall (a cube at the default 20) with a 6 mm hole through it along z, off
   * centre by (2, -1): for dimensional checks.
   */
  public static function calibrationCube(height:Float = 20.0):Part {
    final cube = Part.box(20, 20, height);
    final hole = Part.cylinderSpan(3, -1, height + 1, 2, -1);
    final part = cube.subtract(hole);
    cube.close();
    hole.close();
    return part;
  }

  /**
   * 20 x 20 x 12 mm: a block with a 45 degree chamfer round its top edges, a round boss on it, and a
   * hole through both with a counterbore in the boss. It has arcs, an island, and sloped and flat skins.
   */
  public static function testTower():Part {
    final block = Part.box(20, 20, 8);
    final top = block.edges().extreme(Axis.Z(), true);
    final chamfered = block.chamfer(top, 1.5);
    top.close();
    final boss = Part.cylinderSpan(5, 7.5, 12);
    final body = chamfered.combine(boss);
    final bore = Part.cylinderSpan(2, -1, 13);
    final counterbore = Part.cylinderSpan(4, 10, 13);
    final part = body.subtractAll([bore, counterbore]);
    for (piece in [block, chamfered, boss, body, bore, counterbore]) piece.close();
    return part;
  }

  /** 10 x 10 x 1.2 mm, six layers at 0.2 mm: the fast test. */
  public static function smallTab():Part return Part.box(10, 10, 1.2);
}
