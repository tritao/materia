package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import std.document.Block;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;

/** Internal datum axis representation used during `.part.hxon` lowering. */
typedef HxonDatumAxis = {
  origin:Vec3,
  direction:Vec3
}

/** Internal lowered 3D sweep/rib path anchored on a workplane. */
typedef HxonLoweredPath3D = {
  final plane:LoweredPlane3D;
  final points2d:Array<LoweredPoint2D>;
  final points:Array<Vec3>;
  final closed:Bool;
  /** The tag of the path's sketch, then the curve each segment lies on. Set by the exact geometry only. */
  final ?curves:Array<String>;
  /** The path as the document's ribs follow it, which may be the other way round. */
  final ?web:Array<LoweredPoint2D>;
}

/** Tracked circular hole projected onto a tracked box face for subsequent hole centroid updates. */
typedef HxonFaceHoleRecord = {
  final u:Float;
  final v:Float;
  final r:Float;
}

/** Tracked axis-aligned box bounds and face-hole metadata for `.part.hxon` hole placement. */
typedef HxonBoxTrackMeta = {
  final xmin:Float;
  final xmax:Float;
  final ymin:Float;
  final ymax:Float;
  final zmin:Float;
  final zmax:Float;
  final faceHoles:Map<String, Array<HxonFaceHoleRecord>>;
}

/** Tracked cylinder metadata (origin, unit axis, axial range, radius, cap-face holes) for `.part.hxon` hole placement. */
typedef HxonCylTrackMeta = {
  final origin:Vec3;
  final axis:Vec3;
  final from:Float;
  final to:Float;
  final radius:Float;
  final faceHoles:Map<String, Array<HxonFaceHoleRecord>>;
}

/** Tracked planar extruded-polygon cap metadata for `.part.hxon` hole placement on extruded sketches. */
typedef HxonExtrudeCapMeta = {
  final origin:Vec3;
  final xDir:Vec3;
  final yDir:Vec3;
  final normal:Vec3;
  final from:Float;
  final to:Float;
  final outer:Array<LoweredPoint2D>;
  final holes:Array<Array<LoweredPoint2D>>;
  final centroidU:Float;
  final centroidV:Float;
  final area:Float;
  final faceHoles:Map<String, Array<HxonFaceHoleRecord>>;
}

/** Indexed `.part.hxon` feature block entry. */
typedef HxonBlockEntry = {
  final node:Block;
  final prefix:String;
  final blockPath:String;
  /** Name of the `body` block around it, or null at part level. */
  final ?enclosingBody:String;
}

/**
 * Internal expression evaluation, parameter override, datum plane/axis resolution,
 * and 3D vector/box-face helpers for `FeatureGraphLowerer`.
 */
class HxonLowererValues {
  public static function applyParamOverrides(root:Block, prefixOf:Map<Block, String>, params:Map<String, Value>,
      ctx:Context, bindings:Map<String, Expression>, aliases:Map<String, String>):Void {
    final baseEval = Evaluator(ctx, bindings, aliases);
    for (child in root.children) {
      if (child.kind != "param") continue;
      final prefix = prefixOf.get(child) ?? HxonPath.blockPath(child);
      final slug = blockLabelSlug(child);
      var rawVal:Null<Value> = params.get(slug);
      if (rawVal == null && child.id != null) rawVal = params.get(child.id);
      if (rawVal == null) continue;

      final fieldName = if (child.field("value") != null) "value" else if (child.field("number") != null) "number"
        else "value";
      var origDim = "";
      if (baseEval.hasBinding('$prefix.$fieldName')) {
        if (baseEval.resolve('$prefix.$fieldName') is Ok(Number(_, dim))) {
          origDim = dim;
        }
      }
      final expr = valueToExpression(rawVal, origDim, ctx);
      if (expr != null) bindings.set('$prefix.$fieldName', expr);
    }
  }

  public static function valueToExpression(value:Value, fallbackDim:String, ctx:Context):Null<Expression> {
    return switch value {
      case Number(n, dim) if (Math.isFinite(n)):
        final effDim = dim != "" ? dim : fallbackDim;
        final suffix = effDim == "" ? "" : (Units.canonicalSuffix(ctx, effDim) ?? "");
        if (n < 0.0) Negative(Decimal('${-n}', suffix)) else Decimal('$n', suffix);
      case Text(s):
        Text(s);
      case Boolean(b):
        Boolean(b);
      case Nil:
        Nil;
      default:
        null;
    };
  }

  public static function blockLabelSlug(block:Block):String {
    final label = block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
    return HxonPath.slug(label);
  }

  public static function resolveSketchPlane(name:String, x:Float, y:Float, z:Float):Null<LoweredPlane3D> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    return switch PartFeatureSemantics.resolvePlaneBasis(name) {
      case Ok(b): LoweredPlane3D(x, y, z, b.xx, b.xy, b.xz, b.yx, b.yy, b.yz, b.nx, b.ny, b.nz);
      case Err(_): null;
    };
  }

  public static function resolveDatumPlaneBlock(eval:Evaluator, node:Block, prefix:String,
      datumPlaneByRef:(String) -> Null<LoweredPlane3D>,
      supportPlane:(Block) -> Null<LoweredPlane3D>):Null<LoweredPlane3D> {
    final mode = resolveText(eval, '$prefix.mode', "offset");
    final flipped = resolveBool(eval, '$prefix.flipped', false);
    var result:LoweredPlane3D;
    if (mode == "threePoint") {
      final p0 = resolveRawVec3(eval, '$prefix.origin');
      final p1 = resolveRawVec3(eval, '$prefix.x_point');
      final p2 = resolveRawVec3(eval, '$prefix.y_point');
      if (p0 == null || p1 == null || p2 == null) return null;
      final vx = FeatureGraphCurveOps.sub3(p1, p0);
      final vy = FeatureGraphCurveOps.sub3(p2, p0);
      final normal = FeatureGraphCurveOps.cross3(vx, vy);
      if (Math.sqrt(FeatureGraphCurveOps.dot3(vx, vx)) < 1e-12
        || Math.sqrt(FeatureGraphCurveOps.dot3(normal, normal)) < 1e-12) {
        return null;
      }
      result = LoweredPlane3D.fromOriginXNormal(p0, vx, normal);
    } else {
      final base:Null<LoweredPlane3D> = if (node.field("support") != null) {
        supportPlane(node);
      } else if (node.field("from") != null) {
        final fromRef = fieldRefId(node, "from");
        fromRef == null ? null : datumPlaneByRef(fromRef);
      } else {
        resolveSketchPlane(resolveText(eval, '$prefix.base', "XY"), 0.0, 0.0, 0.0);
      };
      if (base == null) return null;
      final offset = resolveNum(eval, '$prefix.offset', 0.0);
      if (!Math.isFinite(offset)) return null;
      result = switch mode {
        case "offset":
          base.offsetAlongNormal(offset);
        case "midplane":
          final second = resolveNum(eval, '$prefix.second_offset', 0.0);
          if (!Math.isFinite(second)) return null;
          base.offsetAlongNormal((offset + second) * 0.5);
        case "angle":
          final rotAxis:Null<Vec3> = eval.hasBinding('$prefix.axis')
            ? resolveUnitVec3(eval, '$prefix.axis', {x: base.xx, y: base.xy, z: base.xz})
            : {x: base.xx, y: base.xy, z: base.xz};
          if (rotAxis == null) return null;
          final shifted = base.offsetAlongNormal(offset);
          final angleDeg = resolveAngleDeg(eval, '$prefix.angle', 0.0);
          if (!Math.isFinite(angleDeg)) return null;
          final theta = angleDeg * (Math.PI / 180.0);
          final newNormal = FeatureGraphCurveOps.norm3(rotateAround({x: shifted.nx, y: shifted.ny, z: shifted.nz},
            rotAxis, theta));
          final newX = FeatureGraphCurveOps.norm3(rotateAround({x: shifted.xx, y: shifted.xy, z: shifted.xz},
            rotAxis, theta));
          LoweredPlane3D.fromOriginXNormal({x: shifted.ox, y: shifted.oy, z: shifted.oz}, newX, newNormal);
        default:
          return null;
      };
    }
    return flipped
      ? LoweredPlane3D.fromOriginXNormal({x: result.ox, y: result.oy, z: result.oz},
      {x: result.xx, y: result.xy, z: result.xz}, {x: -result.nx, y: -result.ny, z: -result.nz})
      : result;
  }

  public static function resolveDatumAxisBlock(eval:Evaluator, prefix:String):Null<HxonDatumAxis> {
    final dir = resolveUnitVec3(eval, '$prefix.direction', {x: 0.0, y: 0.0, z: 1.0});
    if (dir == null) return null;
    final ox = resolveNum(eval, '$prefix.origin_x', 0.0);
    final oy = resolveNum(eval, '$prefix.origin_y', 0.0);
    final oz = resolveNum(eval, '$prefix.origin_z', 0.0);
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return null;
    return {origin: {x: ox, y: oy, z: oz}, direction: dir};
  }

  /** The world position of a point of `plane`. */
  public static function onPlane(plane:LoweredPlane3D, point:LoweredPoint2D):Vec3 {
    return {
      x: plane.ox + plane.xx * point.x + plane.yx * point.y,
      y: plane.oy + plane.xy * point.x + plane.yy * point.y,
      z: plane.oz + plane.xz * point.x + plane.yz * point.y
    };
  }

  public static function encodePoint2DList(pts:Array<LoweredPoint2D>):Value {
    return List([for (pt in pts) List([Number(pt.x, "length"), Number(pt.y, "length")])]);
  }

  public static function hasAnyEntry(map:Map<String, Value>):Bool {
    for (_ in map.keys()) return true;
    return false;
  }

  public static function scaleOpt(v:Null<Float>, factor:Float):Null<Float> return v == null ? null : v * factor;
  public static function addOpt(v:Null<Float>, offset:Float):Null<Float> return v == null ? null : v + offset;

  public static function fieldRefId(block:Block, fieldName:String):Null<String> {
    final field = block.field(fieldName);
    if (field == null) return null;
    return switch field.expression {
      case Reference(id): id;
      case ReferencePath(id, _): id;
      case Text(id): id;
      default: null;
    };
  }

  public static function fieldRefList(block:Block, fieldName:String):Null<Array<String>> {
    final field = block.field(fieldName);
    if (field == null) return null;
    return switch field.expression {
      case Items(items):
        final out:Array<String> = [];
        for (item in items) {
          switch item {
            case Reference(id): out.push(id);
            case ReferencePath(id, _): out.push(id);
            case Text(id): out.push(id);
            default: return null;
          }
        }
        out;
      default: null;
    };
  }

  public static function resolveOptNum(eval:Evaluator, key:String):Null<Float> {
    if (!eval.hasBinding(key)) return null;
    return switch eval.resolve(key) {
      case Ok(Number(n, _)) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  public static function resolveNum(eval:Evaluator, key:String, fallback:Float):Float
    return resolveOptNum(eval, key) ?? fallback;

  public static function resolveAngleDeg(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Number(n, dim)) if (Math.isFinite(n)): dim == "angle" ? n * (180.0 / Math.PI) : n;
      default: fallback;
    };
  }

  public static function resolveBool(eval:Evaluator, key:String, fallback:Bool):Bool {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(Boolean(b))) return b;
    return fallback;
  }

  public static function resolveText(eval:Evaluator, key:String, fallback:String):String {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(Text(s))) return s;
    return fallback;
  }

  public static function resolveStringList(eval:Evaluator, key:String):Null<Array<String>> {
    if (!eval.hasBinding(key)) return null;
    if (eval.resolve(key) is Ok(List(items))) {
      final out:Array<String> = [];
      for (it in items) {
        if (it is Text(s)) out.push(s) else return null;
      }
      return out;
    }
    return null;
  }

  public static function resolveIntList(eval:Evaluator, key:String):Null<Array<Int>> {
    if (!eval.hasBinding(key)) return null;
    if (eval.resolve(key) is Ok(List(items))) {
      final out:Array<Int> = [];
      for (item in items) {
        switch item {
          case Number(n, _) if (Math.isFinite(n) && Math.floor(n) == n): out.push(Math.round(n));
          default: return null;
        }
      }
      return out;
    }
    return null;
  }

  public static function resolveRawVec3(eval:Evaluator, key:String):Null<Vec3> {
    if (!eval.hasBinding(key)) return null;
    if (eval.resolve(key) is Ok(List(items))) {
      if (items.length != 3) return null;
      final nums:Array<Float> = [];
      for (item in items) {
        if (item is Number(n, _)) {
          if (!Math.isFinite(n)) return null;
          nums.push(n);
        } else {
          return null;
        }
      }
      return {x: nums[0], y: nums[1], z: nums[2]};
    }
    return null;
  }

  public static function resolveUnitVec3(eval:Evaluator, key:String, fallback:Vec3):Null<Vec3> {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(List(items))) {
      if (items.length != 3) return null;
      final nums:Array<Float> = [];
      for (item in items) {
        if (item is Number(n, _)) {
          if (!Math.isFinite(n)) return null;
          nums.push(n);
        } else {
          return null;
        }
      }
      final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
      if (len < 1e-12) return null;
      return {x: nums[0] / len, y: nums[1] / len, z: nums[2] / len};
    }
    return null;
  }

  public static function cloneBoxMeta(meta:HxonBoxTrackMeta):HxonBoxTrackMeta {
    final copied = Map<String, Array<HxonFaceHoleRecord>>();
    for (k => list in meta.faceHoles) copied.set(k, list.copy());
    return {
      xmin: meta.xmin,
      xmax: meta.xmax,
      ymin: meta.ymin,
      ymax: meta.ymax,
      zmin: meta.zmin,
      zmax: meta.zmax,
      faceHoles: copied
    };
  }

  public static function cloneCylMeta(meta:HxonCylTrackMeta):HxonCylTrackMeta {
    final copied = Map<String, Array<HxonFaceHoleRecord>>();
    for (k => list in meta.faceHoles) copied.set(k, list.copy());
    return {
      origin: meta.origin,
      axis: meta.axis,
      from: meta.from,
      to: meta.to,
      radius: meta.radius,
      faceHoles: copied
    };
  }

  public static function cloneExtrudeCapMeta(meta:HxonExtrudeCapMeta):HxonExtrudeCapMeta {
    final copied = Map<String, Array<HxonFaceHoleRecord>>();
    for (k => list in meta.faceHoles) copied.set(k, list.copy());
    return {
      origin: meta.origin,
      xDir: meta.xDir,
      yDir: meta.yDir,
      normal: meta.normal,
      from: meta.from,
      to: meta.to,
      outer: meta.outer,
      holes: meta.holes,
      centroidU: meta.centroidU,
      centroidV: meta.centroidV,
      area: meta.area,
      faceHoles: copied
    };
  }

  /** Compute exact area and 2D centroid of a CCW outer polygon minus CW inner hole loops. */
  public static function polygonRegionAreaCentroid(outer:Array<LoweredPoint2D>,
      holes:Array<Array<LoweredPoint2D>>):Null<{
        area:Float,
        cx:Float,
        cy:Float
      }> {
    var totalTwiceArea = 0.0;
    var totalSixAx = 0.0;
    var totalSixAy = 0.0;
    function accumulate(loop:Array<LoweredPoint2D>):Void {
      final n = loop.length;
      for (i in 0...n) {
        final a = loop[i];
        final b = loop[(i + 1) % n];
        final cross = a.x * b.y - b.x * a.y;
        totalTwiceArea += cross;
        totalSixAx += (a.x + b.x) * cross;
        totalSixAy += (a.y + b.y) * cross;
      }
    }
    accumulate(outer);
    for (holeLoop in holes) accumulate(holeLoop);
    final area = totalTwiceArea * 0.5;
    if (!Math.isFinite(area) || area <= 1e-9) return null;
    final cx = totalSixAx / (6.0 * area);
    final cy = totalSixAy / (6.0 * area);
    if (!Math.isFinite(cx) || !Math.isFinite(cy)) return null;
    return {area: area, cx: cx, cy: cy};
  }

  /** Return true when a circle of radius `r` centered at `(px, py)` lies strictly inside `outer` and outside all `holes`. */
  public static function circleStrictlyInsidePolygon(px:Float, py:Float, r:Float,
      outer:Array<LoweredPoint2D>, holes:Array<Array<LoweredPoint2D>>, clearance:Float = 1e-3):Bool {
    if (!pointInLoop2D(px, py, outer)) return false;
    final minClear = r + clearance;
    if (minDistToLoopEdges2D(px, py, outer) <= minClear) return false;
    for (holeLoop in holes) {
      if (pointInLoop2D(px, py, holeLoop)) return false;
      if (minDistToLoopEdges2D(px, py, holeLoop) <= minClear) return false;
    }
    return true;
  }

  static function pointInLoop2D(px:Float, py:Float, loop:Array<LoweredPoint2D>):Bool {
    var inside = false;
    final n = loop.length;
    var j = n - 1;
    for (i in 0...n) {
      final xi = loop[i].x;
      final yi = loop[i].y;
      final xj = loop[j].x;
      final yj = loop[j].y;
      if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi)) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }

  static function minDistToLoopEdges2D(px:Float, py:Float, loop:Array<LoweredPoint2D>):Float {
    var bestSq = Math.POSITIVE_INFINITY;
    final n = loop.length;
    for (i in 0...n) {
      final a = loop[i];
      final b = loop[(i + 1) % n];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final lenSq = dx * dx + dy * dy;
      final t = if (lenSq <= 1e-24) {
        0.0;
      } else {
        final raw = ((px - a.x) * dx + (py - a.y) * dy) / lenSq;
        if (raw < 0.0) 0.0 else if (raw > 1.0) 1.0 else raw;
      };
      final qx = a.x + dx * t - px;
      final qy = a.y + dy * t - py;
      final dSq = qx * qx + qy * qy;
      if (dSq < bestSq) bestSq = dSq;
    }
    return Math.sqrt(bestSq);
  }

  public static function add3(a:Vec3, b:Vec3):Vec3 return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};

  public static function rotateAround(v:Vec3, axis:Vec3, angleRad:Float):Vec3 {
    final c = Math.cos(angleRad);
    final s = Math.sin(angleRad);
    return add3(add3(FeatureGraphCurveOps.scale3(v, c),
      FeatureGraphCurveOps.scale3(FeatureGraphCurveOps.cross3(axis, v), s)),
      FeatureGraphCurveOps.scale3(axis, FeatureGraphCurveOps.dot3(axis, v) * (1.0 - c)));
  }

  public static function holeXDirection(normal:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(normal.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return FeatureGraphCurveOps.norm3(FeatureGraphCurveOps.sub3(helper,
      FeatureGraphCurveOps.scale3(normal, FeatureGraphCurveOps.dot3(helper, normal))));
  }

  public static function snapCardinalAxis(v:Vec3):Null<Vec3> {
    if (Math.abs(v.x) > 1.0 - 1e-9 && Math.abs(v.y) < 1e-9 && Math.abs(v.z) < 1e-9)
      return {x: v.x > 0.0 ? 1.0 : -1.0, y: 0.0, z: 0.0};
    if (Math.abs(v.y) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.z) < 1e-9)
      return {x: 0.0, y: v.y > 0.0 ? 1.0 : -1.0, z: 0.0};
    if (Math.abs(v.z) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.y) < 1e-9)
      return {x: 0.0, y: 0.0, z: v.z > 0.0 ? 1.0 : -1.0};
    return null;
  }

  public static function cardinalFaceKey(n:Vec3):String {
    if (n.x > 0.5) return "+x";
    if (n.x < -0.5) return "-x";
    if (n.y > 0.5) return "+y";
    if (n.y < -0.5) return "-y";
    if (n.z > 0.5) return "+z";
    return "-z";
  }
}
