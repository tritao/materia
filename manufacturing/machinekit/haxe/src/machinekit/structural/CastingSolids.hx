package machinekit.structural;

import cadkit.modeling.Part;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.PartRecordings;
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

  @:allow(machinekit.structural) @:allow(machinekit.tooling)
  static function record(b:DocumentBuilder, body:CastingSolid):Feature {
    CastingSolidCodec.validate(body);
    return switch body {
      case Box(width, depth, height):
        b.block(width, depth, height);
      case Cylinder(diameter, height):
        b.cylinderZ(diameter / 2, 0, height);
    };
  }
}
