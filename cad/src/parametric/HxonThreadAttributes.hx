package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.ir.FeatureGraphLowerer.LoweredHoleFace;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.ResolvedThreadSpec;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHole;
import materia.cad.parametric.DocumentHxonSchema.HxonPartThread;
import materia.cad.standards.IsoFastenerCatalog;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace;
import materia.cad.threads.Threads;
import materia.project.ThreadSpecData.ThreadHand;
import materia.spatial.Millimetres;

/** Nominal metric dimensions of a thread designation, mm. */
typedef MetricThreadSize = {major:Float, pitch:Float}

/** A thread to put on the cylindrical faces of a finished solid. */
typedef ThreadMark = {
  spec:ThreadSpec,
  placement:ThreadPlacement
}

/**
 * Where a thread runs, in the units of the shape: from `origin` along `axis` for `length`, or the whole face without one.
 * `reach` is how far along the axis its faces lie, `length` unless given.
 */
typedef ThreadPlacement = {
  origin:Vector,
  axis:Vector,
  length:Null<Float>,
  majorDiameter:Float,
  minorDiameter:Float,
  ?reach:Float
}

/**
 * The semantic threads a `.part.hxon` document puts on its faces (`Shape.threadedFaces`): those of tapped holes and of
 * cosmetic `thread` blocks. A modeled thread has none: its groove leaves only weakly named pieces of the face, which
 * `Threads` does not bind to.
 */
class HxonThreadAttributes {
  /**
   * Whether a part has a cosmetic `thread` block or a tapped hole. Those are face attributes, which the native `FeatureGraph`
   * run does not carry: whoever takes its solids puts them on (`FeatureGraphCheckpoints.threaded`).
   */
  public static function required(part:HxonPart):Bool {
    if (part.thread.any(thread -> thread.cosmetic) || part.hole.any(tapped)) return true;
    return part.body.any(body -> body.thread.any(thread -> thread.cosmetic) || body.hole.any(tapped));
  }

  public static function tapped(hole:HxonPartHole):Bool return hole.thread != null || hole.style == "tapped";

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
   * The geometry of a `thread` block and, for a cosmetic one, the thread it names on its faces. `sideWritten` tells an
   * authored `side` from its default. `mmPerUnit` is the length unit the result is in.
   */
  public static function blockThread(data:HxonPartThread, sideWritten:Bool,
      mmPerUnit:Float):{
        spec:ResolvedThreadSpec,
        mark:ThreadSpec
      } {
    final label = HxonPartGraph.labelOf(data.header);
    function length(value:Millimetres):Float return value.value / mmPerUnit;
    function optional(value:Null<Millimetres>):Null<Float> return value == null ? null : length(value);
    final sideIsInternal = switch data.side.trim().toLowerCase() {
      case "external": false;
      case "internal": true;
      case other: throw ParametricError('thread "$label": unknown side "$other" (expected external or internal)');
    };
    final isInternal = data.is_internal ?? sideIsInternal;
    if (data.is_internal != null && sideWritten && isInternal != sideIsInternal) {
      throw ParametricError('thread "$label": conflicting side="${data.side}" and is_internal=$isInternal');
    }
    final spec = switch PartFeatureSemantics.resolveThreadSpec({
      majorDiameter: optional(data.major_diameter),
      diameter: optional(data.diameter),
      nominalDiameter: optional(data.nominal_diameter),
      minorDiameter: optional(data.minor_diameter),
      pitch: length(data.pitch),
      length: length(data.length),
      internal: isInternal,
      explicitLeftHanded: data.left_handed,
      cosmetic: data.cosmetic,
      startAngleDeg: data.start_angle.value * (180.0 / Math.PI),
      segmentsPerTurn: data.segments_per_turn,
      starts: data.starts,
      leadInChamfer: length(data.lead_in_chamfer)
    }) {
      case Ok(value): value;
      case Err(reason): throw ParametricError('thread "$label": $reason');
    };
    // The block label names the thread when it is a metric designation of this size; the dimensions are in mm.
    final majorMm = spec.majorDiameter * mmPerUnit;
    final pitchMm = spec.pitch * mmPerUnit;
    final named = metricSize(label);
    final labelled = named != null && Math.abs(named.major - majorMm) < 1e-6
      && Math.abs(named.pitch - pitchMm) < 1e-6;
    final mark = ThreadSpec(labelled ? label : 'M${majorMm}x$pitchMm', majorMm, pitchMm, {
      starts: spec.starts,
      hand: spec.leftHanded ? ThreadHand.LeftHand : ThreadHand.RightHand,
      internal: spec.internal
    });
    return {spec: spec, mark: mark};
  }

  /**
   * The threads of a tapped hole drilled into `face`, one per bore, placed as `HoleFeature` places its tool, so that both
   * put the same attribute on the bore. In mm. Fails where `DocumentHxon` rejects the hole.
   */
  public static function holeMarks(data:HxonPartHole, face:LoweredHoleFace):Result<Array<ThreadMark>, String> {
    final owner = 'hole "${HxonPartGraph.labelOf(data.header)}"';
    final designation = data.thread;
    if (designation == null) return Err('$owner: a tapped hole needs thread = "M..."');
    final spec = try {
      internalSpec(designation, owner);
    } catch (error:Exception) {
      return Err(error.message);
    };
    final diameter = data.diameter.value;
    if (diameter >= spec.majorDiameter) {
      return Err('$owner: the tap drill diameter must be below that of ${spec.designation}');
    }
    final through = data.through_all || data.mode == "through-all";
    final threadDepth = data.thread_depth?.value;
    if (threadDepth != null && (!(threadDepth > 0) || (!through && threadDepth > data.depth.value))) {
      return Err('$owner: thread_depth must be positive and fit the bore');
    }
    final boltCircle = switch PartFeatureSemantics.resolveBoltCircle(data.bolt_circle_diameter?.value,
      data.bolt_circle_radius?.value, data.count == null ? null : (data.count:Float),
      data.start_angle.value * (180.0 / Math.PI), data.span_angle.value * (180.0 / Math.PI)) {
        case Ok(value): value;
        case Err(reason): return Err('$owner: $reason');
      };
    final centers = boltCircle == null
      ? [{x: data.x.value, y: data.y.value}]
      : PartFeatureSemantics.boltCircleHoleCenters(data.x.value, data.y.value, boltCircle);
    final plane = face.plane;
    final normal = Vector(plane.nx, plane.ny, plane.nz);
    final margin = 1e-7 * Math.max(1.0, face.span);
    return Ok([for (center in centers) {
      spec: spec,
      placement: {
        origin: Vector(plane.ox + plane.xx * center.x + plane.yx * center.y + plane.nx * margin,
          plane.oy + plane.xy * center.x + plane.yy * center.y + plane.ny * margin,
          plane.oz + plane.xz * center.x + plane.yz * center.y + plane.nz * margin),
        axis: normal.scale(-1),
        length: threadDepth == null ? null : threadDepth + margin,
        reach: through ? face.span + margin : data.depth.value + margin,
        majorDiameter: diameter,
        minorDiameter: diameter
      }
    }]);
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
      final end = start + sense * (placement.reach ?? placement.length ?? 0.0);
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
