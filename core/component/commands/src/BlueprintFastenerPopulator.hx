package materia.component.commands;

import materia.cad.Shape;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.threads.Threads;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.InputSpec;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Quantity;

/** Which parts of the fastener stack to add beside the screw. */
struct BlueprintFastenerOptions {
  /** A flat washer under the head, and under the nut. */
  public final includeWashers:Bool = false;
  /** A hex nut on a stack of clearance holes only. */
  public final includeNuts:Bool = true;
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

@:Block("size")
private struct IsoFastenerRow {
  public final header:BlockHeader;
  @:Quantity("length", "mm")
  public final diameter:Float;
  @:Quantity("length", "mm")
  public final tapDrill:Float;
  @:Quantity("length", "mm")
  public final clearanceMin:Float;
  @:Quantity("length", "mm")
  public final clearanceMax:Float;
  @:Quantity("length", "mm")
  public final headDiameter:Float;
  @:Quantity("length", "mm")
  public final headHeight:Float;
  @:Quantity("length", "mm")
  public final socketSize:Float;
  @:Quantity("length", "mm")
  public final socketDepth:Float;
  @:Quantity("length", "mm")
  public final washerInner:Float;
  @:Quantity("length", "mm")
  public final washerOuter:Float;
  @:Quantity("length", "mm")
  public final washerThickness:Float;
  @:Quantity("length", "mm")
  public final nutAcrossFlats:Float;
  @:Quantity("length", "mm")
  public final nutHeight:Float;
}

@:Block("iso_fasteners")
private struct IsoFastenerCatalog {
  public final header:BlockHeader;
  public final size:Array<IsoFastenerRow>;
}

private struct FastenerSize {
  public final name:String;
  public final diameter:Float;
  public final tapDrill:Float;
  public final clearanceMin:Float;
  public final clearanceMax:Float;
  public final headDiameter:Float;
  public final headHeight:Float;
  public final socketSize:Float;
  public final socketDepth:Float;
  public final washerInner:Float;
  public final washerOuter:Float;
  public final washerThickness:Float;
  public final nutAcrossFlats:Float;
  public final nutHeight:Float;
}

/**
 * Finds coaxial holes across the occurrences of an assembly and adds the ISO screw, washer and nut that fasten them, as
 * `component` blocks placed in world coordinates. The three components are pure data with native geometry, sized from
 * `FastenerCatalog`, so the edited `.assembly.hxon` compiles with no external solid provider once `register` has run
 * on its registry (`ExtensionCatalog.registerBlueprints` does).
 *
 * The screw is drawn at tap drill (core) diameter, so a seated screw does not register as a clash with its tapped hole.
 */
class BlueprintFastenerPopulator {
  public static inline final SCREW_ID = "machinekit:socket-head-cap-screw";
  public static inline final WASHER_ID = "machinekit:flat-washer";
  public static inline final NUT_ID = "machinekit:hex-nut";
  static inline final VERSION = "1";

  static final SIZES:ReadonlyArray<String> = ["M3", "M4", "M5", "M6", "M8", "M10", "M12"];
  static final LENGTHS:ReadonlyArray<Float> = [
    6.0, 8.0, 10.0, 12.0, 16.0, 20.0, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 60.0, 70.0, 80.0
  ];
  static final FASTENER_IDS:ReadonlyArray<String> = [
    "machinekit:socket-head-cap-screw",
    "machinekit:flat-washer",
    "machinekit:hex-nut",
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

  /** Add the screw, washer and nut components to `registry`; safe to call again. */
  public static function register(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in [screwDescriptor(), washerDescriptor(), nutDescriptor()]) {
      if (registry.has(descriptor.id, descriptor.version)) continue;
      _ = try registry.register(descriptor);
    }
    return Ok();
  }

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
    final warnings:Array<String> = [];
    final bores:Array<FastenerBore> = [];
    for (occurrence in assembly.resolved) {
      if (FASTENER_IDS.contains(occurrence.componentId)) continue;
      final solid = compiled.get(occurrence.id);
      if (solid == null) {
        warnings.push('Occurrence #${occurrence.id} has no compiled solid; its holes were not checked');
        continue;
      }
      for (bore in boresOf(occurrence, solid.part.shape)) bores.push(bore);
    }

    final sizes = sizeTable();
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
      // The head sits on the far end of the clearance holes, away from a tapped one; a through stack is screwed from above.
      final headAtHigh = through || tapped == 0;
      final drive = headAtHigh ? -1.0 : 1.0;
      final headSurface = headAtHigh ? high : low;
      final washer = chosen.includeWashers ? size.washerThickness : 0.0;
      final nut = through && chosen.includeNuts;

      var required = 0.0;
      var longest = Math.POSITIVE_INFINITY;
      var shortest = 0.0;
      if (through) {
        required = high - low + washer + (nut ? size.nutHeight + washer : 0.0) + 2.0;
      } else {
        final span = spanAlong(stack.bores[tapped], base, axis);
        final mouth = headAtHigh ? span.high : span.low;
        final grip = Math.abs(headSurface - mouth) + washer;
        final depth = span.high - span.low;
        required = grip + Math.min(1.5 * size.diameter, depth);
        longest = grip + depth;
        shortest = grip + Math.min(size.diameter, depth);
      }

      final label = '${size.name} holes of ${[for (bore in stack.bores) "#" + bore.occurrence].join(", ")}';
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

      final outward = axis.scale(-drive);
      final headPoint = base.add(axis.scale(headSurface));
      function insert(componentId:String, name:String, at:Vec3, facing:Vec3,
          inputs:Map<String, Value>):Result<Void, String> {
        final turn = facingEuler(at, facing);
        final added = try ComponentAssembly.insertComponent(updated, registry, componentId, name,
          InsertComponentOptions(x: clean(at.x), y: clean(at.y), z: clean(at.z), yaw: clean(turn.yaw),
          pitch: clean(turn.pitch), roll: clean(turn.roll), inputs:));
        updated = added.source;
        inserted.push(added.id);
        return Ok();
      }

      final sizeInput:Map<String, Value> = ["size" => Text(size.name)];
      _ = try insert(SCREW_ID, '${size.name}x${Math.round(length)} socket head cap screw',
        headPoint.add(outward.scale(washer)), outward,
        ["size" => Text(size.name), "length" => Number(length, "length")]);
      if (chosen.includeWashers) {
        _ = try insert(WASHER_ID, '${size.name} flat washer', headPoint, outward, sizeInput);
      }
      if (nut) {
        final farPoint = base.add(axis.scale(headAtHigh ? low : high));
        final away = axis.scale(drive);
        if (chosen.includeWashers) _ = try insert(WASHER_ID, '${size.name} flat washer', farPoint, away, sizeInput);
        _ = try insert(NUT_ID, '${size.name} hex nut', farPoint.add(away.scale(washer)), away, sizeInput);
      }
      final order = [for (bore in stack.bores) bore.occurrence];
      if (headAtHigh) order.reverse();
      matches.push(BlueprintFastenerMatch(size.name, length, order, through));
    }

    if (inserted.length > 0) _ = try ComponentAssembly.open(updated, registry);
    return Ok(BlueprintFastenerPlan(matches, inserted, skipped, warnings, updated));
  }

  // ---- Hole detection ----

  static function boresOf(occurrence:ResolvedOccurrence, shape:Shape):Array<FastenerBore> {
    final found:Array<FastenerBore> = [];
    final pose = occurrence.pose;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      final axis = face.faceAxis();
      final radius = axis.get_radius();
      if (radius < 1.0 - 1e-6 || radius > 12.0 + 1e-6) continue;
      final origin = vector(axis.get_origin());
      final direction = vector(axis.get_direction()).normalized();

      // A hole's face normal points at its axis. The normal is taken mid-way round the face, where a partial face has
      // its centroid and a whole one is opposite the reference direction.
      final offset = vector(face.center()).sub(origin);
      final across = offset.sub(direction.scale(offset.dot(direction)));
      final radial = across.length() > 0.2 * radius
        ? across.normalized() : vector(axis.get_reference()).normalized().scale(-1.0);
      if (vector(face.faceNormal()).dot(radial) >= 0.0) continue;

      final extent = Threads.extent(face);
      final worldOrigin = pose.transformPoint(origin.x, origin.y, origin.z);
      final turned = pose.transformVector(direction.x, direction.y, direction.z);
      var line = Vec3(turned.x, turned.y, turned.z).normalized();
      final sign = pointsUp(line) ? 1.0 : -1.0;
      line = line.scale(sign);
      final start = Vec3(worldOrigin.x, worldOrigin.y, worldOrigin.z);
      final along = start.dot(line);
      final a = along + sign * extent.minimum;
      final b = along + sign * extent.maximum;
      merge(found, FastenerBore(occurrence.id, start.sub(line.scale(along)), line, radius * 2,
        Math.min(a, b), Math.max(a, b), face.faceArea()));
    }

    // Faces that do not go all the way round are slots and inside corners, not holes.
    final whole = [
      for (bore in found) if (bore.area >= 0.75 * Math.PI * bore.diameter * (bore.high - bore.low)) bore
    ];
    // A counterbore is not a hole of its own: the screw head sits where the narrow hole ends.
    return [
      for (bore in whole) if (!whole.any(other -> other.diameter < bore.diameter - 0.01 && coaxial(other, bore)
        && gapBetween(other, bore) <= 0.05)) bore
    ];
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
        Math.min(other.low, bore.low), Math.max(other.high, bore.high), other.area + bore.area);
      return;
    }
    found.push(bore);
  }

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
  static function stacks(bores:Array<FastenerBore>, sizes:Map<String, FastenerSize>):Array<FastenerStack> {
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

  /** A tapped hole at one end with clearance holes above it, or else clearance holes only. */
  static function fitOf(chain:Array<FastenerBore>, sizes:Map<String, FastenerSize>):Null<FastenerFit> {
    for (name in SIZES) {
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
    for (name in SIZES) {
      final size = sizes.get(name);
      if (size != null && chain.all(bore -> clears(bore.diameter, size))) return FastenerFit(name, -1);
    }
    return null;
  }

  static function clears(diameter:Float, size:FastenerSize):Bool
    return diameter >= size.clearanceMin - DIAMETER_TOLERANCE && diameter <= size.clearanceMax + DIAMETER_TOLERANCE;

  /** Whether a fastener already stands on the axis of `stack`. */
  static function occupied(stack:FastenerStack, size:FastenerSize, existing:Array<ResolvedOccurrence>):Bool {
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

  // ---- Components ----

  static function sizeTable():Map<String, FastenerSize> {
    final catalog = Embed.hxon<IsoFastenerCatalog>("../iso-fasteners.hxon");
    final result = Map<String, FastenerSize>();
    for (row in catalog.size) {
      if (row.header.labels.length == 0) continue;
      final name = row.header.labels[0];
      result.set(name, FastenerSize(name, row.diameter, row.tapDrill, row.clearanceMin, row.clearanceMax,
        row.headDiameter, row.headHeight, row.socketSize, row.socketDepth, row.washerInner, row.washerOuter,
        row.washerThickness, row.nutAcrossFlats, row.nutHeight));
    }
    return result;
  }

  static function screwDescriptor():ComponentDescriptor
    return descriptor(SCREW_ID, "Socket head cap screw (ISO 4762)", [
      sizeSpec(),
      InputSpec("length", "quantity:length", Number(16, "length"), "mm", ParameterHints([], 1, null, false), "", false)
    ], (size, inputs) -> {
      final length = switch inputs.get("length") {
        case Number(value, _): value;
        default: 16.0;
      };
      if (!(length > 0)) return Err("A screw needs a positive length");
      final features = [
        cylinder("head", size.headDiameter, 0, size.headHeight),
        cylinder("shank", size.tapDrill, -length, 0),
        boolean("body", "fuse", "head", "shank"),
        cylinder("socket", size.socketSize, size.headHeight - size.socketDepth, size.headHeight + 1),
        boolean("screw", "cut", "body", "socket")
      ];
      return Ok(part(SCREW_ID, features, 'ISO4762-${size.name}x${Math.round(length)}',
        'Socket head cap screw ${size.name} x ${Math.round(length)}', "ISO 4762"));
    });

  static function washerDescriptor():ComponentDescriptor
    return descriptor(WASHER_ID, "Flat washer (ISO 7089)", [sizeSpec()], (size, _) -> Ok(part(WASHER_ID, [
      cylinder("disc", size.washerOuter, 0, size.washerThickness),
      cylinder("bore", size.washerInner, -1, size.washerThickness + 1),
      boolean("washer", "cut", "disc", "bore")
    ], 'ISO7089-${size.name}', 'Flat washer ${size.name}', "ISO 7089")));

  static function nutDescriptor():ComponentDescriptor
    return descriptor(NUT_ID, "Hex nut (ISO 4032)", [sizeSpec()], (size, _) -> {
      final corner = size.nutAcrossFlats / Math.sqrt(3);
      final points:Array<Value> = [
        for (i in 0...6) List([
          Number(corner * Math.cos(i * Math.PI / 3), "length"),
          Number(corner * Math.sin(i * Math.PI / 3), "length")
        ])
      ];
      return Ok(part(NUT_ID, [
        BlueprintFeature("body", "extrude", ["points" => List(points), "height" => Number(size.nutHeight, "length")]),
        cylinder("bore", size.tapDrill, -1, size.nutHeight + 1),
        boolean("nut", "cut", "body", "bore")
      ], 'ISO4032-${size.name}', 'Hex nut ${size.name}', "ISO 4032"));
    });

  static function descriptor(id:String, label:String, specs:Array<InputSpec>,
      build:(FastenerSize, Map<String, Value>) -> Result<Blueprint, String>):ComponentDescriptor
    return ComponentDescriptor({id: id, label: label, version: VERSION, sourceKind: Code}, specs, [],
      (resolved, _host) -> {
        final name = switch resolved.get("size") {
          case Text(value): value;
          default: "M5";
        };
        final size = sizeTable().get(name);
        if (size == null) return Err('No fastener size "$name" (expected: ${SIZES.join(", ")})');
        return build(size, resolved);
      });

  static function sizeSpec():InputSpec
    return InputSpec("size", "String", Text("M5"), null, ParameterHints([for (name in SIZES) name], null, null, false),
      "Thread size", false);

  static function part(id:String, features:Array<BlueprintFeature>, partNumber:String,
      description:String, standard:String):Blueprint {
    final facets = [
      BlueprintFacet("machinekit.purchasing", [
        "partNumber" => Text(partNumber),
        "designation" => Text(partNumber),
        "description" => Text(description),
        "policy" => Text("buy"),
        "standard" => Text(standard)
      ]),
      BlueprintFacet("materialkit.material", ["id" => Text("steel-s355")])
    ];
    final ports = [BlueprintPort.datum("seat", "machinekit.face", BlueprintPose.identity(), [])];
    return Blueprint(id, VERSION, Blueprint.featuresBody(features), ports, facets, []);
  }

  static function cylinder(id:String, diameter:Float, from:Float, to:Float):BlueprintFeature
    return BlueprintFeature(id, "cylinder", [
      "diameter" => Number(diameter, "length"),
      "from" => Number(from, "length"),
      "to" => Number(to, "length")
    ]);

  static function boolean(id:String, kind:String, first:String, second:String):BlueprintFeature
    return BlueprintFeature(id, kind, ["first" => Text(first), "second" => Text(second)]);
}
