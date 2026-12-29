package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertSpec.InsertBodyCodec;
import materia.machine.component.PartRecordings;

/** Realize insert-only retention geometry separately from design-cut primitives. */
class InsertBodies {
  /**
   * Realized bodies by their record: sizing places the same steel (a lofted socket tail among them) in every layout and
   * candidate it tries. The caller owns the copy it gets.
   */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final realized = materia.machine.cache.Memos.parts("insert-bodies", 256);

  public static function part(body:InsertBody):Part {
    InsertBodyCodec.validate(body);
    return realized.get(InsertBodyCodec.encode(body), () -> PartRecordings.evaluate(b -> record(b, body)));
  }

  public static function record(b:DocumentBuilder, body:InsertBody):Feature {
    InsertBodyCodec.validate(body);
    return switch body {
      case Primitive(solid):
        CastingSolids.record(b, solid);
      case CrimpedSocket(mouth, tail):
        switch mouth {
          case Cylinder(diameter, height):
            recordCrimped(b, diameter, height + tail.length, tail);
          default:
            throw "Crimped socket mouth must be cylindrical";
        }
    };
  }

  static function recordCrimped(b:DocumentBuilder, diameter:Float, height:Float,
      tail:materia.casting.InsertSpec.InsertCrimpedTail):Feature {
    final radius = diameter / 2;
    final wide = tail.width / 2;
    final thin = tail.thickness / 2;
    final span = tail.length;
    final sections:Array<Feature> = [for (s in [
      [0.0, wide, thin, 0.0],
      [span * 0.25, wide, thin, tail.wave],
      [span * 0.60, wide * 0.92, thin, -tail.wave],
      [span - tail.blend, radius, radius, 0.0],
      [span + tail.blend, radius, radius, 0.0]
    ]) b.polyline([for (i in 0...24) {
      final angle = 2 * Math.PI * i / 24;
      Vector(s[1] * Math.cos(angle), s[2] * Math.sin(angle) + s[3], s[0]);
    }], true)];
    return b.unionAll([b.loft(sections, true), b.cylinderZ(radius, span, height)]);
  }
}
