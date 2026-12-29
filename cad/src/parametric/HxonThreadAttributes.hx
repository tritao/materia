package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHole;
import materia.cad.standards.IsoFastenerCatalog;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace;
import materia.cad.threads.Threads;

/** Nominal metric dimensions of a thread designation, mm. */
typedef MetricThreadSize = {major:Float, pitch:Float}

/** Where a `thread` block's thread runs, in the units of the shape: from `origin` along `axis` for `length`. */
typedef ThreadPlacement = {
  origin:Vector,
  axis:Vector,
  length:Float,
  majorDiameter:Float,
  minorDiameter:Float
}

/**
 * The semantic threads a `.part.hxon` document puts on its faces (`Shape.threadedFaces`): those of tapped holes and of
 * cosmetic `thread` blocks. A modeled thread has none: its groove leaves only weakly named pieces of the face, which
 * `Threads` does not bind to.
 */
class HxonThreadAttributes {
  /**
   * Whether a part has a cosmetic `thread` block or a tapped hole. Those are face attributes, which the native `FeatureGraph`
   * run does not carry, so such a part is evaluated by the document.
   */
  public static function required(part:HxonPart):Bool {
    if (part.thread.any(thread -> thread.cosmetic) || part.hole.any(tapped)) return true;
    return part.body.any(body -> body.thread.any(thread -> thread.cosmetic) || body.hole.any(tapped));
  }

  static function tapped(hole:HxonPartHole):Bool return hole.thread != null || hole.style == "tapped";

  /** `M8` (ISO coarse pitch, from the fastener catalog) or `M8x1`; null when the text is neither. */
  public static function metricSize(designation:String):Null<MetricThreadSize> {
    if (!designation.startsWith("M")) return null;
    final parts = designation.split("x");
    if (parts.length > 2) return null;
    final major = switch Float.parse(parts[0].replace("M", "")) {
      case Ok(value): value;
      case Err(_): return null;
    };
    if (parts.length == 2) {
      return switch Float.parse(parts[1]) {
        case Ok(pitch): {major: major, pitch: pitch};
        case Err(_): null;
      };
    }
    for (row in IsoFastenerCatalog.builtIn().socketHeadCapScrew) {
      if (row.header.labels[0] == designation) {
        return {major: major, pitch: IsoFastenerCatalog.mm(row.pitch)};
      }
    }
    return null;
  }

  /** The internal thread of a tapped hole authored as `thread = designation`. */
  public static function internalSpec(designation:String, owner:String):ThreadSpec {
    final size = metricSize(designation)
      ?? throw ParametricError('$owner: unknown thread "$designation" (expected a coarse size such as M8, or M8x1)');
    return ThreadSpec(designation, size.major, size.pitch, {internal: true});
  }

  /**
   * A copy of `shape` with `spec` on the cylindrical faces the thread runs on: those coaxial with it, between its minor
   * and major radius and within its length. Null when the shape has no such face.
   */
  public static function markCylinders(shape:Shape, spec:ThreadSpec, placement:ThreadPlacement):Null<Shape> {
    final axis = placement.axis.normalized();
    final major = placement.majorDiameter / 2;
    final minor = placement.minorDiameter / 2;
    final tolerance = 1e-6 * Math.max(1.0, major);
    // An external thread is cut into a shaft of the major diameter, an internal one into a bore of the minor diameter.
    final nominal = spec.internal ? minor : major;
    final found:Array<{attribute:ThreadedFace, miss:Float}> = [];
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      final faceAxis = face.faceAxis();
      final radius = faceAxis.get_radius();
      if (radius < minor - tolerance || radius > major + tolerance) continue;
      final direction = Vector.fromNative(faceAxis.get_direction());
      final along = direction.dot(axis);
      final shift = placement.origin.subtract(Vector.fromNative(faceAxis.get_origin()));
      if (Math.abs(Math.abs(along) - 1) > 1e-9
        || shift.subtract(direction.scale(shift.dot(direction))).length() > tolerance) {
        continue;
      }
      final start = shift.dot(direction);
      final sense = along > 0 ? 1 : -1;
      final end = start + sense * placement.length;
      final span = Threads.extent(face);
      if (Math.min(span.maximum, Math.max(start, end)) - Math.max(span.minimum, Math.min(start, end)) <= tolerance) {
        continue;
      }
      found.push({
        attribute: ThreadedFace(shape.elementName(CadKit.ShapeKind.Face, index), spec, start, sense, placement.length),
        miss: Math.abs(radius - nominal)
      });
    }
    if (found.length == 0) return null;
    var best = found[0].miss;
    for (candidate in found) best = Math.min(best, candidate.miss);
    final attributes = shape.faceAttributes().copy();
    for (candidate in found) {
      if (candidate.miss <= best + tolerance) attributes.push(candidate.attribute);
    }
    final result = shape.cloneShape();
    result.setThreadedFaces(attributes);
    return result;
  }
}
