package materia.component.commands;

import materia.cad.Shape;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.threads.Threads;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.commands.StandardFastenerBlueprints.StandardFastenerSize;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Which parts of the fastener stack to add beside the screw. */
struct BlueprintFastenerOptions {
  /** A flat washer under the head, and under the nut. */
  public final includeWashers:Bool = false;
  /** A hex nut on a stack of clearance holes only. */
  public final includeNuts:Bool = true;
  /** The head on a flat face: `auto` or `shcs`, `hex`, `countersunk`. A counterbore or countersink decides by itself. */
  public final headStyle:String = "auto";
  /** Mate the fasteners to the hole faces, so that they follow edits, instead of writing world coordinates. */
  public final parametricMates:Bool = true;
}

/** One screw chosen for a stack of coaxial holes. */
struct BlueprintFastenerMatch {
  /** Thread size, `M5`. */
  public final size:String;
  /** Screw length under the head, mm. */
  public final length:Float;
  /** The occurrences whose holes the screw passes, from the head. */
  public final occurrences:Array<String>;
  /** True for clearance holes only, which a nut closes. */
  public final through:Bool;
  /** `shcs`, `hex` or `countersunk`. */
  public final headStyle:String;
  /** True when the fastener is mated to the holes rather than placed in world coordinates. */
  public final parametricMate:Bool;

  public function designation():String return '${size}x${Math.round(length)}';
}

/** What `BlueprintFastenerPopulator` found and wrote. */
struct BlueprintFastenerPlan {
  public final matches:Array<BlueprintFastenerMatch>;
  /** Ids of the occurrences added: screws, washers and nuts. */
  public final insertedOccurrences:Array<String>;
  /** Hole stacks that already held a fastener. */
  public final skippedExisting:Int;
  public final warnings:Array<String>;
  public final updatedSource:String;

  /** `4x M5x16, 2x M6x25`. */
  public function summary():String {
    final counts = Map<String, Int>();
    for (match in matches) {
      final key = match.designation();
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    return [for (key => count in counts) '${count}x $key'].join(", ");
  }
}

/** What the head of a screw meets at one end of a hole, with its position along the bore axis. */
private enum HeadSeat {
  Flat;
  /** A wider recess, with its floor. */
  Counterbore(floor:Float);
  /** A 90 degree cone, with the surface it opens on and its diameter there. */
  Countersink(top:Float, diameter:Float);
}

/** One cylindrical hole of an occurrence, in world coordinates: the line `point + axis * t` over `[low, high]`. */
private struct FastenerBore {
  public final occurrence:String;
  /** The point of the axis closest to the origin. */
  public final point:Vec3;
  /** Unit axis, pointing up (+Z, else +Y, else +X). */
  public final axis:Vec3;
  public final diameter:Float;
  public final low:Float;
  public final high:Float;
  /** Area of the faces merged into this bore, mm2. */
  public final area:Float;
  /** 1 when the occurrence's own up direction of this axis is `axis` in the world, else -1. */
  public final localSign:Float;
  /** Persistent names of the faces reaching each end, where they have one. */
  public final lowFace:Null<String>;
  public final highFace:Null<String>;
  /** The size of the thread on the bore's faces, `M8`, or null for a plain bore. */
  public final thread:Null<String> = null;
  public final lowSeat:HeadSeat = HeadSeat.Flat;
  public final highSeat:HeadSeat = HeadSeat.Flat;

  public function seated(low:HeadSeat, high:HeadSeat):FastenerBore
    return FastenerBore(occurrence, point, axis, diameter, this.low, this.high, area, localSign, lowFace, highFace,
      thread, low, high);
}

/** A conical face opening a hole. */
private struct FastenerCone {
  public final point:Vec3;
  public final axis:Vec3;
  public final low:Float;
  public final high:Float;
}

/** The size a chain of holes takes, and which of its two ends is tapped (-1 for none). */
private struct FastenerFit {
  public final size:String;
  public final tappedIndex:Int;
}

/** A matched chain of holes, still in the frame of its first bore. */
private struct FastenerStack {
  public final bores:Array<FastenerBore>;
  public final fit:FastenerFit;
}

/**
 * Finds coaxial holes across the occurrences of an assembly and adds the ISO screw, washer and nut that fasten them, as
 * `component` blocks mated to the hole faces (or placed in world coordinates). A threaded face fixes the size of its
 * hole; a counterbore or countersink fixes the screw head. The components are those of `StandardFastenerBlueprints`; to
 * open the edited `.assembly.hxon` elsewhere, its registry needs them too (`StandardFastenersExtension` adds them).
 */
class BlueprintFastenerPopulator {
  public static inline final SCREW_ID = StandardFastenerBlueprints.SCREW_ID;
  public static inline final WASHER_ID = StandardFastenerBlueprints.WASHER_ID;
  public static inline final NUT_ID = StandardFastenerBlueprints.NUT_ID;
  public static inline final HEX_BOLT_ID = StandardFastenerBlueprints.HEX_BOLT_ID;
  public static inline final COUNTERSUNK_ID = StandardFastenerBlueprints.COUNTERSUNK_ID;

  static final LENGTHS:ReadonlyArray<Float> = [
    6.0, 8.0, 10.0, 12.0, 16.0, 20.0, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 60.0, 70.0, 80.0
  ];
  static final FASTENER_IDS:ReadonlyArray<String> = [
    "machinekit:socket-head-cap-screw",
    "machinekit:flat-washer",
    "machinekit:hex-nut",
    "machinekit:hex-bolt",
    "machinekit:countersunk-screw",
    "machinekit.standard.socket-head-cap-screw",
    "machinekit.standard.hex-bolt",
    "machinekit.standard.hex-flange-bolt",
    "machinekit.standard.flat-washer",
    "machinekit.standard.hex-nut"
  ];

  static inline final AXIS_TOLERANCE = 0.25;
  static inline final PARALLEL_DOT = 0.999;
  static inline final MAX_GAP = 2.0;
  static inline final MAX_OVERLAP = 0.5;
  static inline final DIAMETER_TOLERANCE = 0.05;
  /** A recess or countersink counts as a head seat from this multiple of the bore diameter; a deburr chamfer is less. */
  static inline final SEAT_RATIO = 1.4;
  static final HEAD_STYLES:ReadonlyArray<String> = ["auto", "shcs", "hex", "countersunk"];

  /** `StandardFastenerBlueprints.register`: add the components the plan writes to `registry`; safe to call again. */
  public static function register(registry:ComponentRegistry):Result<Void, String>
    return StandardFastenerBlueprints.register(registry);

  /** Open and compile `source`, then `plan` it. Every solid made here is closed before the call returns. */
  public static function populateSource(source:String, registry:ComponentRegistry,
      ?options:BlueprintFastenerOptions):Result<BlueprintFastenerPlan, String> {
    _ = try register(registry);
    final assembly = try ComponentAssembly.open(source, registry);
    scoped var compiled = try BlueprintCompiler.compileAssembly(assembly, registry);
    return plan(source, registry, compiled.assembly, compiled.children, options);
  }

  /**
   * Plan the fasteners of `assembly`, whose `source` this is, and write them into it. `compiled` holds the solid of each
   * occurrence in its own frame, by occurrence id; the solids are borrowed.
   */
  public static function plan(source:String, registry:ComponentRegistry, assembly:EvaluatedAssembly,
      compiled:Map<String, CompiledBlueprint>,
      ?options:BlueprintFastenerOptions):Result<BlueprintFastenerPlan, String> {
    _ = try register(registry);
    final chosen = options ?? BlueprintFastenerOptions();
    if (!HEAD_STYLES.contains(chosen.headStyle))
      return Err('Unknown head style "${chosen.headStyle}" (expected: ${HEAD_STYLES.join(", ")})');
    final warnings:Array<String> = [];
    final bores:Array<FastenerBore> = [];
    for (occurrence in assembly.resolved) {
      if (FASTENER_IDS.contains(occurrence.componentId)) continue;
      final solid = compiled.get(occurrence.id);
      if (solid == null) {
        warnings.push('Occurrence #${occurrence.id} has no compiled solid; its holes were not checked');
        continue;
      }
      for (bore in boresOf(occurrence, solid.part.shape, warnings)) bores.push(bore);
    }

    final sizes = StandardFastenerBlueprints.sizeTable();
    final existing =
      [for (occurrence in assembly.resolved) if (FASTENER_IDS.contains(occurrence.componentId)) occurrence];
    final matches:Array<BlueprintFastenerMatch> = [];
    final inserted:Array<String> = [];
    var skipped = 0;
    var updated = source;

    for (stack in stacks(bores, sizes)) {
      final size = sizes.get(stack.fit.size);
      if (size == null) continue;
      if (occupied(stack, size, existing)) {
        skipped++;
        continue;
      }
      final axis = stack.bores[0].axis;
      final base = stack.bores[0].point;
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      for (bore in stack.bores) {
        final span = spanAlong(bore, base, axis);
        low = Math.min(low, span.low);
        high = Math.max(high, span.high);
      }

      final tapped = stack.fit.tappedIndex;
      final through = tapped < 0;
      final first = stack.bores[0];
      final last = stack.bores[stack.bores.length - 1];
      // The head sits on the far end of the clearance holes, away from a tapped one; a through stack is screwed from
      // above, unless only the lower end is recessed for a head.
      final headAtHigh = through
        ? !(first.lowSeat != HeadSeat.Flat && last.highSeat == HeadSeat.Flat) : tapped == 0;
      final drive = headAtHigh ? -1.0 : 1.0;
      final headBore = headAtHigh ? last : first;
      final farBore = headAtHigh ? first : last;
      final seat = headAtHigh ? headBore.highSeat : headBore.lowSeat;
      final mouth = headAtHigh ? high : low;
      final headSurface = switch seat {
        // The head rests on the cone: flush where the two are as wide, sunk in a wider countersink.
        case Countersink(top, wide): pointAt(headBore,
          top).sub(base).dot(axis) + drive * (wide - size.flatHeadDiameter) / 2;
        default: mouth;
      };
      final label = '${size.name} holes of ${[for (bore in stack.bores) "#" + bore.occurrence].join(", ")}';
      final style = switch seat {
        case Counterbore(_): "shcs";
        case Countersink(_, _): "countersunk";
        case Flat: chosen.headStyle == "auto" ? "shcs" : chosen.headStyle;
      };
      if (chosen.headStyle != "auto" && chosen.headStyle != style)
        warnings.push('The $label are recessed for a $style head, so it was used instead of ${chosen.headStyle}');
      if (seat == HeadSeat.Flat && style == "countersunk")
        warnings.push('The $label have no countersink: the flat head sinks into the face');
      // A countersunk head takes no washer.
      final washer = chosen.includeWashers && style != "countersunk" ? size.washerThickness : 0.0;
      final nut = through && chosen.includeNuts;
      final farWasher = nut && chosen.includeWashers ? size.washerThickness : 0.0;

      var required = 0.0;
      var longest = Math.POSITIVE_INFINITY;
      var shortest = 0.0;
      if (through) {
        final far = headAtHigh ? low : high;
        required = Math.abs(headSurface - far) + washer + (nut ? size.nutHeight + farWasher : 0.0) + 2.0;
      } else {
        final span = spanAlong(stack.bores[tapped], base, axis);
        final entry = headAtHigh ? span.high : span.low;
        final grip = Math.abs(headSurface - entry) + washer;
        final depth = span.high - span.low;
        required = grip + Math.min(1.5 * size.diameter, depth);
        longest = grip + depth;
        shortest = grip + Math.min(size.diameter, depth);
      }

      var length = LENGTHS.find(candidate -> candidate >= required - 1e-6);
      if (length == null) {
        warnings.push('No standard screw is long enough for the $label (needs ${required.roundTo(2)} mm)');
        continue;
      }
      if (length > longest + 1e-6) {
        // The next size up would bottom out in the tapped hole.
        var fitting:Null<Float> = null;
        for (candidate in LENGTHS) {
          if (candidate <= longest + 1e-6) fitting = candidate;
        }
        if (fitting == null || fitting < shortest - 1e-6) {
          warnings.push('No standard screw fits the $label without bottoming out');
          continue;
        }
        length = fitting;
      }
      if (through && !chosen.includeNuts) warnings.push('The $label have no thread and no nut was added');

      // Mates need a named face at the head end, and at the nut end where there is a nut.
      final headFace = headAtHigh ? headBore.highFace : headBore.lowFace;
      final farFace = headAtHigh ? farBore.lowFace : farBore.highFace;
      final parametric = chosen.parametricMates && headFace != null && (!nut || farFace != null)
        && !stack.bores.any(bore -> bore.occurrence.contains("."));
      final outward = axis.scale(-drive);

      function insert(componentId:String, name:String, inputs:Map<String, Value>,
          placement:InsertComponentOptions):Result<String, String> {
        final added = try ComponentAssembly.insertComponent(updated, registry, componentId, name, placement);
        updated = added.source;
        inserted.push(added.id);
        return Ok(added.id);
      }
      /** Add a component in world coordinates, its +Z along `facing`. */
      function place(componentId:String, name:String, inputs:Map<String, Value>, at:Vec3,
          facing:Vec3):Result<String, String> {
        final turn = facingEuler(at, facing);
        return insert(componentId, name, inputs, InsertComponentOptions(x: clean(at.x), y: clean(at.y),
          z: clean(at.z), yaw: clean(turn.yaw), pitch: clean(turn.pitch), roll: clean(turn.roll), inputs:));
      }
      /** Add a component and mate its seat to `port` of `from`, `offset` along that port's Z. */
      function mated(componentId:String, name:String, inputs:Map<String, Value>, from:String, port:String,
          align:String, offset:Float):Result<String, String> {
        final id = try insert(componentId, name, inputs, InsertComponentOptions(inputs:));
        final mate = try ComponentAssembly.addMate(updated, from, port, id, "seat",
          {align: align, offset: [0.0, 0.0, clean(offset)]});
        updated = mate.source;
        return Ok(id);
      }
      /** The face port at one end of `bore`, and how a part facing `facing` mates to it. */
      function anchor(bore:FastenerBore, atHigh:Bool, face:String,
          facing:Vec3):{port:String, align:String, sign:Float} {
        final localHigh = (bore.localSign > 0) == atHigh;
        return {
          port: (localHigh ? "face-max:" : "face-min:") + face,
          align: facing.dot(bore.axis) * bore.localSign > 0 ? "coincident" : "face_to_face",
          sign: bore.localSign
        };
      }

      var screwId = SCREW_ID;
      var kindName = "socket head cap screw";
      if (style == "hex") {
        screwId = HEX_BOLT_ID;
        kindName = "hex bolt";
      } else if (style == "countersunk") {
        screwId = COUNTERSUNK_ID;
        kindName = "countersunk screw";
      }
      final screwName = '${size.name}x${Math.round(length)} $kindName';
      final screwInputs:Map<String, Value> = ["size" => Text(size.name), "length" => Number(length, "length")];
      final sizeInput:Map<String, Value> = ["size" => Text(size.name)];
      final washerName = '${size.name} flat washer';

      if (parametric && headFace != null) {
        final head = anchor(headBore, headAtHigh, headFace, outward);
        // How far the seating surface lies beyond the end of the bore, which edits of the part keep.
        final recess = (headSurface - mouth) * head.sign;
        if (washer > 0) {
          final under = try mated(WASHER_ID, washerName, sizeInput, headBore.occurrence, head.port, head.align, recess);
          _ = try mated(screwId, screwName, screwInputs, under, "seat", "coincident", washer);
        } else {
          _ = try mated(screwId, screwName, screwInputs, headBore.occurrence, head.port, head.align, recess);
        }
        if (nut && farFace != null) {
          final far = anchor(farBore, !headAtHigh, farFace, axis.scale(drive));
          if (farWasher > 0) {
            final under = try mated(WASHER_ID, washerName, sizeInput, farBore.occurrence, far.port, far.align, 0.0);
            _ = try mated(NUT_ID, '${size.name} hex nut', sizeInput, under, "seat", "coincident", farWasher);
          } else {
            _ = try mated(NUT_ID, '${size.name} hex nut', sizeInput, farBore.occurrence, far.port, far.align, 0.0);
          }
        }
      } else {
        final headPoint = base.add(axis.scale(headSurface));
        _ = try place(screwId, screwName, screwInputs, headPoint.add(outward.scale(washer)), outward);
        if (washer > 0) _ = try place(WASHER_ID, washerName, sizeInput, headPoint, outward);
        if (nut) {
          final farPoint = base.add(axis.scale(headAtHigh ? low : high));
          final away = axis.scale(drive);
          if (farWasher > 0) _ = try place(WASHER_ID, washerName, sizeInput, farPoint, away);
          _ = try place(NUT_ID, '${size.name} hex nut', sizeInput, farPoint.add(away.scale(farWasher)), away);
        }
      }
      final order = [for (bore in stack.bores) bore.occurrence];
      if (headAtHigh) order.reverse();
      matches.push(BlueprintFastenerMatch(size.name, length, order, through, style, parametric));
    }

    if (inserted.length > 0) _ = try ComponentAssembly.open(updated, registry);
    return Ok(BlueprintFastenerPlan(matches, inserted, skipped, warnings, updated));
  }

  // ---- Hole detection ----

  static function boresOf(occurrence:ResolvedOccurrence, shape:Shape,
      warnings:Array<String>):Array<FastenerBore> {
    final found:Array<FastenerBore> = [];
    final cones:Array<FastenerCone> = [];
    final pose = occurrence.pose;
    final threads = threadsOf(occurrence.id, shape, warnings);
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final surface = face.surfaceKind();
      if (surface != CadKit.SurfaceKind.Cylinder && surface != CadKit.SurfaceKind.Cone) continue;
      final axis = face.faceAxis();
      final radius = axis.get_radius();
      final round = surface == CadKit.SurfaceKind.Cylinder;
      if (round && (radius < 1.0 - 1e-6 || radius > 12.0 + 1e-6)) continue;
      final origin = vector(axis.get_origin());
      final direction = vector(axis.get_direction()).normalized();

      // A hole's face normal points at its axis. The normal is taken mid-way round the face, where a partial face has
      // its centroid and a whole one is opposite the reference direction.
      final offset = vector(face.center()).sub(origin);
      final across = offset.sub(direction.scale(offset.dot(direction)));
      final radial = across.length() > 0.2 * radius
        ? across.normalized() : vector(axis.get_reference()).normalized().scale(-1.0);
      final normal = vector(face.faceNormal()).normalized();
      if (normal.dot(radial) >= 0.0) continue;

      final extent = Threads.extent(face);
      final worldOrigin = pose.transformPoint(origin.x, origin.y, origin.z);
      final turned = pose.transformVector(direction.x, direction.y, direction.z);
      var line = Vec3(turned.x, turned.y, turned.z).normalized();
      final sign = pointsUp(line) ? 1.0 : -1.0;
      line = line.scale(sign);
      final localSign = pointsUp(direction) ? sign : -sign;
      final start = Vec3(worldOrigin.x, worldOrigin.y, worldOrigin.z);
      final along = start.dot(line);
      final a = along + sign * extent.minimum;
      final b = along + sign * extent.maximum;
      final point = start.sub(line.scale(along));
      if (round) {
        final name = BlueprintCompiler.stableFaceName(shape, index);
        merge(found, FastenerBore(occurrence.id, point, line, radius * 2, Math.min(a, b), Math.max(a, b),
          face.faceArea(), localSign, name, name, threads.get(index)));
      } else {
        // The angle between a cone's normal and its axis is what its side makes with the plane across the axis.
        final halfAngle = Math.asin(Math.min(1.0, Math.abs(normal.dot(direction)))) * 180.0 / Math.PI;
        if (Math.abs(halfAngle - 45.0) > 5.0) continue;
        cones.push(FastenerCone(point, line, Math.min(a, b), Math.max(a, b)));
      }
    }

    // Faces that do not go all the way round are slots and inside corners, not holes.
    final whole = [
      for (bore in found) if (bore.area >= 0.75 * Math.PI * bore.diameter * (bore.high - bore.low)) bore
    ];
    // A counterbore is not a hole of its own: the screw head sits where the narrow hole ends.
    final holes = [
      for (bore in whole) if (!whole.any(other -> other.diameter < bore.diameter - 0.01 && coaxial(other, bore)
        && gapBetween(other, bore) <= 0.05)) bore
    ];
    return [for (bore in holes) bore.seated(seatAt(bore, false, whole, cones), seatAt(bore, true, whole, cones))];
  }

  /** The head seat opening the upper (`atHigh`) or lower end of `bore`. */
  static function seatAt(bore:FastenerBore, atHigh:Bool, whole:Array<FastenerBore>,
      cones:Array<FastenerCone>):HeadSeat {
    final end = atHigh ? bore.high : bore.low;
    for (cone in cones) {
      if (Math.abs(cone.axis.dot(bore.axis)) < PARALLEL_DOT
        || radialDistance(cone.point, bore.point, bore.axis) > AXIS_TOLERANCE) {
        continue;
      }
      final a = cone.point.add(cone.axis.scale(cone.low)).sub(bore.point).dot(bore.axis);
      final b = cone.point.add(cone.axis.scale(cone.high)).sub(bore.point).dot(bore.axis);
      final low = Math.min(a, b);
      final high = Math.max(a, b);
      if (Math.abs((atHigh ? low : high) - end) > 0.05) continue;
      // At 90 degrees the cone widens by twice its depth.
      final wide = bore.diameter + 2 * (high - low);
      if (wide >= SEAT_RATIO * bore.diameter - 1e-6) return HeadSeat.Countersink(atHigh ? high : low, wide);
    }
    for (other in whole) {
      if (other.diameter < SEAT_RATIO * bore.diameter - 1e-6 || !coaxial(bore, other)) continue;
      final span = spanAlong(other, bore.point, bore.axis);
      if (Math.abs((atHigh ? span.low : span.high) - end) <= 0.05) return HeadSeat.Counterbore(end);
    }
    return HeadSeat.Flat;
  }

  /** The thread size on each threaded face of `shape`, by face index. */
  static function threadsOf(occurrence:String, shape:Shape, warnings:Array<String>):Map<Int, String> {
    final result = Map<Int, String>();
    for (thread in shape.threadedFaces()) {
      final spec = thread.spec;
      final designation = spec.designation.trim().toUpperCase().split("X")[0].trim();
      var size:Null<String> = StandardFastenerBlueprints.SIZES.contains(designation) ? designation : null;
      if (size == null) {
        final sizes = StandardFastenerBlueprints.sizeTable();
        size = StandardFastenerBlueprints.SIZES
          .find(name -> Math.abs((sizes.get(name)?.diameter ?? 0.0) - spec.majorDiameter)
          <= DIAMETER_TOLERANCE);
      }
      if (size == null) warnings.push('No fastener for the thread ${spec.designation} of #$occurrence');
      // A thread without a catalog size still makes its hole a tapped one, which no other screw may pass.
      for (index in Threads.boundFaces(shape, thread.faceName)) result.set(index, size ?? spec.designation);
    }
    return result;
  }

  /** Add `bore`, joining the pieces of a hole that was split into several faces. */
  static function merge(found:Array<FastenerBore>, bore:FastenerBore):Void {
    for (index in 0...found.length) {
      final other = found[index];
      if (Math.abs(other.diameter - bore.diameter) > 0.01 || !coaxial(other, bore)
        || gapBetween(other, bore) > 0.05) {
        continue;
      }
      found[index] = FastenerBore(other.occurrence, other.point, other.axis, other.diameter,
        Math.min(other.low, bore.low), Math.max(other.high, bore.high), other.area + bore.area, other.localSign,
        bore.low < other.low ? bore.lowFace : other.lowFace, bore.high > other.high ? bore.highFace : other.highFace,
        other.thread ?? bore.thread);
      return;
    }
    found.push(bore);
  }

  static function pointAt(bore:FastenerBore, along:Float):Vec3 return bore.point.add(bore.axis.scale(along));

  static function pointsUp(axis:Vec3):Bool {
    if (Math.abs(axis.z) > 1e-6) return axis.z > 0;
    if (Math.abs(axis.y) > 1e-6) return axis.y > 0;
    return axis.x > 0;
  }

  static function spanAlong(bore:FastenerBore, base:Vec3, axis:Vec3):{low:Float, high:Float} {
    final a = bore.point.add(bore.axis.scale(bore.low)).sub(base).dot(axis);
    final b = bore.point.add(bore.axis.scale(bore.high)).sub(base).dot(axis);
    return {low: Math.min(a, b), high: Math.max(a, b)};
  }

  static function radialDistance(point:Vec3, base:Vec3, axis:Vec3):Float {
    final offset = point.sub(base);
    return offset.sub(axis.scale(offset.dot(axis))).length();
  }

  static function coaxial(a:FastenerBore, b:FastenerBore):Bool {
    if (Math.abs(a.axis.dot(b.axis)) < PARALLEL_DOT) return false;
    return radialDistance(b.point.add(b.axis.scale((b.low + b.high) / 2)), a.point, a.axis) <= AXIS_TOLERANCE;
  }

  /** The empty length between two coaxial bores, negative where they overlap. */
  static function gapBetween(a:FastenerBore, b:FastenerBore):Float {
    final span = spanAlong(b, a.point, a.axis);
    return Math.max(a.low, span.low) - Math.min(a.high, span.high);
  }

  // ---- Matching ----

  /** Group the bores by axis line, and cut each line into chains of touching holes that one screw size fits. */
  static function stacks(bores:Array<FastenerBore>, sizes:Map<String, StandardFastenerSize>):Array<FastenerStack> {
    final lines:Array<Array<FastenerBore>> = [];
    for (bore in bores) {
      final line = lines.find(candidate -> coaxial(candidate[0], bore));
      if (line == null) lines.push([bore]);
      else line.push(bore);
    }
    final result:Array<FastenerStack> = [];
    for (line in lines) {
      final base = line[0];
      line.sort((a, b) -> std.Comparison.compare(spanAlong(a, base.point, base.axis).low,
        spanAlong(b, base.point, base.axis).low));
      var chain:Array<FastenerBore> = [];
      var fit:Null<FastenerFit> = null;
      var end = 0.0;
      function finish():Void {
        final found = fit;
        if (chain.length > 1 && found != null) result.push(FastenerStack(chain, found));
      }
      for (bore in line) {
        final span = spanAlong(bore, base.point, base.axis);
        final gap = span.low - end;
        if (chain.length > 0 && gap <= MAX_GAP && gap >= -MAX_OVERLAP
          && !chain.any(other -> other.occurrence == bore.occurrence)) {
          final longer = chain.concat([bore]);
          final next = fitOf(longer, sizes);
          if (next != null) {
            chain = longer;
            fit = next;
            end = span.high;
            continue;
          }
        }
        finish();
        chain = [bore];
        fit = null;
        end = span.high;
      }
      finish();
    }
    return result;
  }

  /**
   * A tapped hole at one end with clearance holes above it, or else clearance holes only. A threaded face says which hole
   * is tapped and its size; diameters decide only for plain bores.
   */
  static function fitOf(chain:Array<FastenerBore>, sizes:Map<String, StandardFastenerSize>):Null<FastenerFit> {
    final threaded = [for (i in 0...chain.length) if (chain[i].thread != null) i];
    if (threaded.length > 0) {
      final tapped = threaded[0];
      final name = chain[tapped].thread ?? "";
      final size = sizes.get(name);
      if (size == null || threaded.length > 1 || (tapped != 0 && tapped != chain.length - 1)) return null;
      for (i in 0...chain.length) {
        if (i != tapped && !clears(chain[i].diameter, size)) return null;
      }
      return FastenerFit(name, tapped);
    }
    for (name in StandardFastenerBlueprints.SIZES) {
      final size = sizes.get(name);
      if (size == null) continue;
      for (tapped in [0, chain.length - 1]) {
        if (Math.abs(chain[tapped].diameter - size.tapDrill) > DIAMETER_TOLERANCE) continue;
        var others = true;
        for (i in 0...chain.length) {
          if (i != tapped && !clears(chain[i].diameter, size)) others = false;
        }
        if (others) return FastenerFit(name, tapped);
      }
    }
    for (name in StandardFastenerBlueprints.SIZES) {
      final size = sizes.get(name);
      if (size != null && chain.all(bore -> clears(bore.diameter, size))) return FastenerFit(name, -1);
    }
    return null;
  }

  static function clears(diameter:Float, size:StandardFastenerSize):Bool
    return diameter >= size.clearanceMin - DIAMETER_TOLERANCE && diameter <= size.clearanceMax + DIAMETER_TOLERANCE;

  /** Whether a fastener already stands on the axis of `stack`. */
  static function occupied(stack:FastenerStack, size:StandardFastenerSize, existing:Array<ResolvedOccurrence>):Bool {
    final first = stack.bores[0];
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (bore in stack.bores) {
      final span = spanAlong(bore, first.point, first.axis);
      low = Math.min(low, span.low);
      high = Math.max(high, span.high);
    }
    final reach = size.headHeight + size.nutHeight + 2 * size.washerThickness + MAX_GAP;
    return existing.any(occurrence -> {
      final at = Vec3(occurrence.pose.ox, occurrence.pose.oy, occurrence.pose.oz);
      final along = at.sub(first.point).dot(first.axis);
      return radialDistance(at, first.point, first.axis) < size.diameter / 2 * 1.5
        && along >= low - reach && along <= high + reach;
    });
  }

  // ---- Placement ----

  /** Yaw, pitch and roll that turn a component's +Z to `facing`. */
  static function facingEuler(at:Vec3, facing:Vec3):{yaw:Float, pitch:Float, roll:Float} {
    final z = facing.normalized();
    final seed = Math.abs(z.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0);
    final x = seed.sub(z.scale(seed.dot(z))).normalized();
    final y = z.cross(x);
    return BlueprintPose(at.x, at.y, at.z, x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z).toEulerDeg();
  }

  static function clean(value:Float):Float {
    final rounded = value.roundTo(6);
    return Math.abs(rounded) < 1e-6 ? 0.0 : rounded;
  }

  static function vector(value:CadKit.Vec3):Vec3 return Vec3(value.get_x(), value.get_y(), value.get_z());
}
