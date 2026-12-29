package materia.machine.robotics;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.PartRecordings;

/** Geometry for OffsetGripperFinger; coordinates are the shared closed-jaw interface frame. */
class OffsetFingerGeometry {
  public static final CENTRE_X = OffsetFingerSpec.CENTRE_X;
  public static final CENTRE_Z = OffsetFingerSpec.CENTRE_Z;
  public static final MOUNT_Y = OffsetFingerSpec.MOUNT_Y;
  static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Part
    return PartRecordings.evaluate(b -> b.boxBetween(x0, x1, y0, y1, z0, z1));
  public static function blank():Part return box(CENTRE_X - 30, CENTRE_X + 30, 30, 90, CENTRE_Z - 10, CENTRE_Z + 10);
  public static function contact(left:Bool):Part {
    final b = collisionBoxes(left)[2];
    return box(b[0], b[1], b[2], b[3], b[4], b[5]);
  }
  /** Construction bounds [x0,x1,y0,y1,z0,z1] before bores and the root-radius cut remove material. */
  public static function collisionBoxes(left:Bool, variant:String = "cnc-aluminium"):Array<Array<Float>> {
    final sls = variant == "sls-pa12";
    if (!sls && variant != "cnc-aluminium") throw "Unknown finger manufacturing variant";
    final halfHeight = sls ? 9.0 : 7.0;
    final extra = sls ? 4.0 : 2.0;
    final x0 = left ? 183.003081202068 : 186.003081202068;
    final z = CENTRE_Z + (left ? -13.2 : 13.2);
    final rootX = left ? CENTRE_X - 13 : CENTRE_X + 13;
    final r = sls ? 3.0 : 2.0;
    return [
      [x0 - extra, x0 + 20 + extra, MOUNT_Y, 20, z - halfHeight, z + halfHeight],
      [
        if (left) CENTRE_X - (if (sls) 21 else 19) else x0 - extra,
        if (left) x0 + 20 + extra else CENTRE_X + (if (sls) 21 else 19),
        12,
        20,
        z - halfHeight,
        z + halfHeight
      ],
      [
        if (left) CENTRE_X - (if (sls) 21 else 19) else CENTRE_X + 13,
        if (left) CENTRE_X - 13 else CENTRE_X + (if (sls) 21 else 19),
        16,
        50,
        if (left) CENTRE_Z - (if (sls) 22.2 else 20.2) else CENTRE_Z - 10,
        if (left) CENTRE_Z + 10 else CENTRE_Z + (if (sls) 22.2 else 20.2)
      ],
      [left ? rootX : rootX - r, left ? rootX + r : rootX, 20, 20 + r, z - halfHeight, z + halfHeight]
    ];
  }
  /** The finger, recorded in `b`: base, bridge and pad, an explicit R2 root in the XY section, and two counterbored M4 holes. */
  public static function record(b:materia.cad.parametric.recording.DocumentBuilder, left:Bool,
      variant:String = "cnc-aluminium"):materia.cad.parametric.Feature {
    final sls = variant == "sls-pa12";
    if (!sls && variant != "cnc-aluminium") throw "Unknown finger manufacturing variant";
    final halfHeight = sls ? 9.0 : 7.0;
    final x0 = left ? 183.003081202068 : 186.003081202068;
    final mountZ = CENTRE_Z + (left ? -13.2 : 13.2);
    final bounds = collisionBoxes(left, variant);
    function piece(i:Int, label:String):materia.cad.parametric.Feature {
      final k = bounds[i];
      return b.label(b.boxBetween(k[0], k[1], k[2], k[3], k[4], k[5]), label);
    }
    final body = b.label(b.unionAll([piece(0, "Base"), piece(1, "Bridge"), piece(2, "Pad")]), "Finger");
    // Explicit R2 root in the XY section; avoids relying on a fillet across union seams.
    final rootX = left ? CENTRE_X - 13 : CENTRE_X + 13;
    final r = sls ? 3 : 2;
    final root = b.cutAll(piece(3, "Root"),
      [b.cylinderZ(r, mountZ - halfHeight - 1, mountZ + halfHeight + 1, left ? rootX + r : rootX - r, 20 + r)],
      ["Root round"]);
    final result = b.label(b.unionAll([body, root]), "Rooted finger");
    final tools:Array<materia.cad.parametric.Feature> = [];
    var labels:Array<String> = [];
    for (k => x in [x0 + 5, x0 + 15]) {
      // Existing M4 screws: bearing face is 4.5 mm ahead of the mounting plane.
      tools.push(b.cylinderAlong(Vector(x, 0, mountZ), Vector.Y(), sls ? 3.1 : 2.25, MOUNT_Y - 1, 25));
      tools.push(b.cylinderAlong(Vector(x, 0, mountZ), Vector.Y(), sls ? 5.1 : 3.75, MOUNT_Y + (sls ? 3.5 : 4.5),
        25));
      labels = labels.concat(['Bolt ${k + 1}', 'Counterbore ${k + 1}']);
    }
    return b.label(b.cutAll(result, tools, labels), "Drilled finger");
  }
}
