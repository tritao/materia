package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.PartRecordings;
import materia.casting.CastingSolid;
import materia.casting.CastingSolid.CastingSolidCodec;

/** Source and tooling realize the same neutral exterior in the insert frame.
 * These are solid exteriors; drilling is applied separately from source holes.
 */
class CastingSolids {
  public static function part(body:CastingSolid):Part {
    CastingSolidCodec.validate(body);
    return PartRecordings.evaluate(b -> record(b, body));
  }

  public static function record(b:DocumentBuilder, body:CastingSolid):Feature {
    CastingSolidCodec.validate(body);
    return switch body {
      case Box(width, depth, height):
        b.block(width, depth, height);
      case Cylinder(diameter, height):
        b.cylinderZ(diameter / 2, 0, height);
    };
  }
}
