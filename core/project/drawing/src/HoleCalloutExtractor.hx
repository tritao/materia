package materia.project.drawing;

import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;

/** Kernel-free 3D hole feature metadata extracted read-only from `.part.hxon` or `FeatureGraph`. */
typedef DrawingHoleFeature = {
  final name:String;
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final nx:Float;
  final ny:Float;
  final nz:Float;
  final diameter:Float;
  final throughAll:Bool;
  final depth:Float;
  /** `"plain"`, `"counterbore"`, or `"countersink"`. */
  final style:String;
  final recessDiameter:Float;
  final recessDepth:Float;
  final countersinkAngleDeg:Float;
  final boltCircleDiameter:Float;
  final boltCircleCount:Int;
}

/** Kernel-free 3D parametric thread feature metadata extracted read-only from `.part.hxon`. */
typedef DrawingThreadFeature = {
  final name:String;
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final nx:Float;
  final ny:Float;
  final nz:Float;
  final majorDiameter:Float;
  final pitch:Float;
  final length:Float;
  final internal:Bool;
  final leftHanded:Bool;
}

/** Rigid 3D pose `(o, X, Y, Z)` for transforming local drawing feature metadata into world space. */
typedef DrawingRigidPose = {
  ox:Float,
  oy:Float,
  oz:Float,
  xx:Float,
  xy:Float,
  xz:Float,
  yx:Float,
  yy:Float,
  yz:Float,
  zx:Float,
  zy:Float,
  zz:Float
}

/** Aggregated kernel-free 3D hole and thread metadata for 2D engineering drawing callout enrichment. */
typedef DrawingFeatureMetadata = {
  final holes:Array<DrawingHoleFeature>;
  final threads:Array<DrawingThreadFeature>;
}

/**
 * Pure read-only extractor that parses `.part.hxon` `hole` and `thread` blocks via
 * `std.document.Document` and `std.expression.Evaluator` (zero CAD kernel dependency)
 * so 2D engineering drawings can emit ISO/ASME counterbore, countersink, through-all,
 * bolt-circle, and ISO metric thread callouts without touching `DocumentHxonCompiler`.
 */
class HoleCalloutExtractor {
  /** Empty feature metadata container. */
  public static function empty():DrawingFeatureMetadata {
    return {holes: [], threads: []};
  }

  /** True when `meta` contains at least one hole or thread feature. */
  public static function hasFeatures(meta:Null<DrawingFeatureMetadata>):Bool {
    return meta != null && (meta.holes.length > 0 || meta.threads.length > 0);
  }

  /**
   * Read-only parse of `.part.hxon` source text (with optional parameter overrides in mm/deg)
   * extracting all active `hole` (including expanded bolt-circle patterns) and `thread` features.
   */
  public static function extractFromHxonPart(source:String,
      ?paramOverrides:Map<String, Value>):DrawingFeatureMetadata {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return empty();
    };
    if (doc.roots.length == 0) return empty();
    final root = doc.roots[0];
    if (root.kind != "part") return empty();

    final bindings = Map<String, Expression>();
    final aliases = Map<String, String>();
    final blockPrefixes = Map<Block, String>();
    final usedKeys = Map<String, Int>();

    for (child in root.children) {
      final base = HxonPath.blockPath(child);
      final existingCount = usedKeys.get(base);
      final prefix = if (existingCount == null) {
        usedKeys.set(base, 1);
        base;
      } else {
        final next = existingCount + 1;
        usedKeys.set(base, next);
        '$base#$next';
      };
      blockPrefixes.set(child, prefix);
      final id = child.id;
      if (id != null && id != "") aliases.set(id, prefix);
      for (field in child.fields) {
        bindings.set(prefix + "." + field.name, field.expression);
      }
    }

    // Apply optional parameter overrides onto matching `param` blocks before evaluating feature fields.
    if (paramOverrides != null) {
      for (child in root.children) {
        if (child.kind != "param") continue;
        final label = child.labels.length > 0 ? child.labels[0] : (child.id ?? "");
        final slug = HxonPath.slug(label);
        final overrideVal = paramOverrides.get(slug) ?? paramOverrides.get(label);
        if (overrideVal == null) continue;
        final prefix = blockPrefixes.get(child);
        if (prefix == null) continue;
        final expr = valueToExpression(overrideVal);
        if (expr != null) {
          bindings.set(prefix + ".value", expr);
          if (child.field("number") != null) bindings.set(prefix + ".number", expr);
        }
      }
    }

    final eval = Evaluator(Units.metricMm(), bindings, aliases);
    final holes:Array<DrawingHoleFeature> = [];
    final threads:Array<DrawingThreadFeature> = [];

    for (child in root.children) {
      final prefix = blockPrefixes.get(child);
      if (prefix == null) continue;
      if (child.kind == "hole") {
        extractHoleBlock(child, prefix, eval, holes);
      } else if (child.kind == "thread") {
        extractThreadBlock(child, prefix, eval, threads);
      }
    }
    return {holes: holes, threads: threads};
  }

  /** Transform local-space feature metadata by a rigid 3D pose `(o, X, Y, Z)` into world space. */
  public static function transformMetadata(meta:DrawingFeatureMetadata,
      pose:DrawingRigidPose):DrawingFeatureMetadata {
    final holes:Array<DrawingHoleFeature> = [];
    for (h in meta.holes) {
      holes.push({
        name: h.name,
        cx: pose.ox + pose.xx * h.cx + pose.yx * h.cy + pose.zx * h.cz,
        cy: pose.oy + pose.xy * h.cx + pose.yy * h.cy + pose.zy * h.cz,
        cz: pose.oz + pose.xz * h.cx + pose.yz * h.cy + pose.zz * h.cz,
        nx: pose.xx * h.nx + pose.yx * h.ny + pose.zx * h.nz,
        ny: pose.xy * h.nx + pose.yy * h.ny + pose.zy * h.nz,
        nz: pose.xz * h.nx + pose.yz * h.ny + pose.zz * h.nz,
        diameter: h.diameter,
        throughAll: h.throughAll,
        depth: h.depth,
        style: h.style,
        recessDiameter: h.recessDiameter,
        recessDepth: h.recessDepth,
        countersinkAngleDeg: h.countersinkAngleDeg,
        boltCircleDiameter: h.boltCircleDiameter,
        boltCircleCount: h.boltCircleCount
      });
    }
    final threads:Array<DrawingThreadFeature> = [];
    for (t in meta.threads) {
      threads.push({
        name: t.name,
        cx: pose.ox + pose.xx * t.cx + pose.yx * t.cy + pose.zx * t.cz,
        cy: pose.oy + pose.xy * t.cx + pose.yy * t.cy + pose.zy * t.cz,
        cz: pose.oz + pose.xz * t.cx + pose.yz * t.cy + pose.zz * t.cz,
        nx: pose.xx * t.nx + pose.yx * t.ny + pose.zx * t.nz,
        ny: pose.xy * t.nx + pose.yy * t.ny + pose.zy * t.nz,
        nz: pose.xz * t.nx + pose.yz * t.ny + pose.zz * t.nz,
        majorDiameter: t.majorDiameter,
        pitch: t.pitch,
        length: t.length,
        internal: t.internal,
        leftHanded: t.leftHanded
      });
    }
    return {holes: holes, threads: threads};
  }

  /** Merge multiple feature metadata records into a single assembly-wide list. */
  public static function merge(items:Array<DrawingFeatureMetadata>):DrawingFeatureMetadata {
    final holes:Array<DrawingHoleFeature> = [];
    final threads:Array<DrawingThreadFeature> = [];
    for (item in items) {
      for (h in item.holes) holes.push(h);
      for (t in item.threads) threads.push(t);
    }
    return {holes: holes, threads: threads};
  }

  static function extractHoleBlock(block:Block, prefix:String, eval:Evaluator,
      out:Array<DrawingHoleFeature>):Void {
    final active = resolveBool(eval, block, prefix, "active", true);
    final cut = resolveBool(eval, block, prefix, "cut", true);
    if (!active || !cut) return;

    final dia = resolveLengthMm(eval, block, prefix, "diameter");
    if (dia == null || !Math.isFinite(dia) || dia <= 1e-4) return;

    final name = block.labels.length > 0 ? block.labels[0] : (block.id ?? "Hole");
    final x = resolveLengthMm(eval, block, prefix, "x") ?? 0.0;
    final y = resolveLengthMm(eval, block, prefix, "y") ?? 0.0;
    final axis = resolveUnitVec3(eval, block, prefix, "face_axis", 0.0, 0.0, 1.0);

    final hasThroughAll = block.field("through_all") != null;
    final throughAllField = resolveBool(eval, block, prefix, "through_all", false);
    final modeStr = (resolveString(eval, block, prefix, "mode") ?? "through-all").trim().toLowerCase();
    final throughAll = hasThroughAll ? throughAllField : (modeStr != "blind");
    final depth = throughAll ? 0.0 : (resolveLengthMm(eval, block, prefix, "depth") ?? 0.0);

    final rawStyle = (resolveString(eval, block, prefix, "style") ?? "plain").trim().toLowerCase();
    final cbDia = resolveLengthMm(eval, block, prefix, "counterbore_diameter");
    final cbRad = resolveLengthMm(eval, block, prefix, "counterbore_radius");
    final cbDepth = resolveLengthMm(eval, block, prefix, "counterbore_depth");
    final csDia = resolveLengthMm(eval, block, prefix, "countersink_diameter");
    final csRad = resolveLengthMm(eval, block, prefix, "countersink_radius");
    final csAngle = resolveAngleDeg(eval, block, prefix, "countersink_angle");
    final recessDiaField = resolveLengthMm(eval, block, prefix, "recess_diameter");
    final recessDepthField = resolveLengthMm(eval, block, prefix, "recess_depth");
    final includedAngleField = resolveAngleDeg(eval, block, prefix, "included_angle");

    var style = "plain";
    var recessDia = 0.0;
    var recessDepth = 0.0;
    var csAngleDeg = 90.0;

    if (cbDia != null || cbRad != null || rawStyle == "counterbore") {
      style = "counterbore";
      recessDia = cbDia ?? (if (cbRad != null) cbRad * 2.0 else (recessDiaField ?? 0.0));
      recessDepth = cbDepth ?? (recessDepthField ?? 0.0);
    } else if (csDia != null || csRad != null || rawStyle == "countersink") {
      style = "countersink";
      recessDia = csDia ?? (if (csRad != null) csRad * 2.0 else (recessDiaField ?? 0.0));
      csAngleDeg = csAngle ?? (includedAngleField ?? 90.0);
    }

    // Build orthonormal hole workplane basis matching `DocumentHxon.holeXDirection`.
    final hx = Math.abs(axis.z) < 0.9 ? 0.0 : 1.0;
    final hy = 0.0;
    final hz = Math.abs(axis.z) < 0.9 ? 1.0 : 0.0;
    final hDot = hx * axis.x + hy * axis.y + hz * axis.z;
    final rx = hx - axis.x * hDot;
    final ry = hy - axis.y * hDot;
    final rz = hz - axis.z * hDot;
    final rLen = Math.sqrt(rx * rx + ry * ry + rz * rz);
    final ux = rLen > 1e-9 ? rx / rLen : 1.0;
    final uy = rLen > 1e-9 ? ry / rLen : 0.0;
    final uz = rLen > 1e-9 ? rz / rLen : 0.0;
    final vx = axis.y * uz - axis.z * uy;
    final vy = axis.z * ux - axis.x * uz;
    final vz = axis.x * uy - axis.y * ux;

    final bcd = resolveLengthMm(eval, block, prefix, "bolt_circle_diameter");
    final bcr = resolveLengthMm(eval, block, prefix, "bolt_circle_radius");
    final bcRadius = bcr ?? (if (bcd != null) bcd * 0.5 else 0.0);
    final rawCount = resolveNumber(eval, block, prefix, "count");
    final bcCount = rawCount != null && Math.isFinite(rawCount) ? Math.round(rawCount) : 0;

    if (bcRadius > 1e-4 && bcCount >= 1) {
      final startDeg = resolveAngleDeg(eval, block, prefix, "start_angle") ?? 0.0;
      final rawSpan = resolveAngleDeg(eval, block, prefix, "span_angle") ?? 360.0;
      final spanDeg = rawSpan > 360.0 ? 360.0 : rawSpan;
      final fullCircle = Math.abs(spanDeg - 360.0) <= 1e-6 || spanDeg >= 360.0;
      final stepDeg = if (bcCount <= 1) 0.0 else if (fullCircle) 360.0 / bcCount else spanDeg / (bcCount - 1);
      for (k in 0...bcCount) {
        final rad = (startDeg + stepDeg * k) * Math.PI / 180.0;
        final lx = x + bcRadius * Math.cos(rad);
        final ly = y + bcRadius * Math.sin(rad);
        out.push({
          name: name,
          cx: lx * ux + ly * vx,
          cy: lx * uy + ly * vy,
          cz: lx * uz + ly * vz,
          nx: axis.x,
          ny: axis.y,
          nz: axis.z,
          diameter: dia,
          throughAll: throughAll,
          depth: depth,
          style: style,
          recessDiameter: recessDia,
          recessDepth: recessDepth,
          countersinkAngleDeg: csAngleDeg,
          boltCircleDiameter: bcRadius * 2.0,
          boltCircleCount: bcCount
        });
      }
      return;
    }

    out.push({
      name: name,
      cx: x * ux + y * vx,
      cy: x * uy + y * vy,
      cz: x * uz + y * vz,
      nx: axis.x,
      ny: axis.y,
      nz: axis.z,
      diameter: dia,
      throughAll: throughAll,
      depth: depth,
      style: style,
      recessDiameter: recessDia,
      recessDepth: recessDepth,
      countersinkAngleDeg: csAngleDeg,
      boltCircleDiameter: 0.0,
      boltCircleCount: 0
    });
  }

  static function extractThreadBlock(block:Block, prefix:String, eval:Evaluator,
      out:Array<DrawingThreadFeature>):Void {
    final active = resolveBool(eval, block, prefix, "active", true);
    if (!active) return;

    final pitch = resolveLengthMm(eval, block, prefix, "pitch");
    final majorDia = resolveLengthMm(eval, block, prefix, "major_diameter")
      ?? resolveLengthMm(eval, block, prefix, "diameter")
      ?? resolveLengthMm(eval, block, prefix, "nominal_diameter");
    if (pitch == null || majorDia == null || !Math.isFinite(pitch) || !Math.isFinite(majorDia)
      || pitch <= 1e-4 || majorDia <= 1e-4) {
      return;
    }

    final name = block.labels.length > 0 ? block.labels[0] : (block.id ?? "Thread");
    final length = resolveLengthMm(eval, block, prefix, "length") ?? 0.0;
    final ox = resolveLengthMm(eval, block, prefix, "origin_x") ?? 0.0;
    final oy = resolveLengthMm(eval, block, prefix, "origin_y") ?? 0.0;
    final oz = resolveLengthMm(eval, block, prefix, "origin_z") ?? 0.0;
    final axis = resolveUnitVec3(eval, block, prefix, "axis", 0.0, 0.0, 1.0);
    final sideStr = (resolveString(eval, block, prefix, "side") ?? "external").trim().toLowerCase();
    final internal = block.field("is_internal") != null
      ? resolveBool(eval, block, prefix, "is_internal", sideStr == "internal")
      : sideStr == "internal";
    final leftHanded = resolveBool(eval, block, prefix, "left_handed", false);

    out.push({
      name: name,
      cx: ox + axis.x * (length * 0.5),
      cy: oy + axis.y * (length * 0.5),
      cz: oz + axis.z * (length * 0.5),
      nx: axis.x,
      ny: axis.y,
      nz: axis.z,
      majorDiameter: majorDia,
      pitch: pitch,
      length: length,
      internal: internal,
      leftHanded: leftHanded
    });
  }

  static function valueToExpression(value:Value):Null<Expression> return switch value {
    case Number(v, dim):
      final suffix = switch dim {
        case "length": "mm";
        case "angle": "rad";
        default: "";
      };
      Decimal('$v', suffix);
    case Text(s):
      Text(s);
    case Boolean(b):
      Boolean(b);
    default:
      null;
  };

  static function resolveLengthMm(eval:Evaluator, block:Block, prefix:String, field:String):Null<Float> {
    if (block.field(field) == null) return null;
    return switch eval.resolve(prefix + "." + field) {
      case Ok(Number(v, _)) if (Math.isFinite(v)): v;
      default: null;
    };
  }

  static function resolveAngleDeg(eval:Evaluator, block:Block, prefix:String, field:String):Null<Float> {
    if (block.field(field) == null) return null;
    return switch eval.resolve(prefix + "." + field) {
      case Ok(Number(v, dim)) if (Math.isFinite(v)):
        dim == "angle" ? v * 180.0 / Math.PI : v;
      default: null;
    };
  }

  static function resolveNumber(eval:Evaluator, block:Block, prefix:String, field:String):Null<Float> {
    if (block.field(field) == null) return null;
    return switch eval.resolve(prefix + "." + field) {
      case Ok(Number(v, _)) if (Math.isFinite(v)): v;
      default: null;
    };
  }

  static function resolveBool(eval:Evaluator, block:Block, prefix:String, field:String, fallback:Bool):Bool {
    if (block.field(field) == null) return fallback;
    return switch eval.resolve(prefix + "." + field) {
      case Ok(Boolean(b)): b;
      default: fallback;
    };
  }

  static function resolveString(eval:Evaluator, block:Block, prefix:String, field:String):Null<String> {
    if (block.field(field) == null) return null;
    return switch eval.resolve(prefix + "." + field) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function resolveUnitVec3(eval:Evaluator, block:Block, prefix:String, field:String,
      fx:Float, fy:Float, fz:Float):{
        x:Float,
        y:Float,
        z:Float
      } {
    if (block.field(field) == null) return {x: fx, y: fy, z: fz};
    return switch eval.resolve(prefix + "." + field) {
      case Ok(List(items)) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          switch item {
            case Number(v, _) if (Math.isFinite(v)): nums.push(v);
            default: return {x: fx, y: fy, z: fz};
          }
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        len > 1e-9 ? {x: nums[0] / len, y: nums[1] / len, z: nums[2] / len} : {x: fx, y: fy, z: fz};
      default: {x: fx, y: fy, z: fz};
    };
  }
}
