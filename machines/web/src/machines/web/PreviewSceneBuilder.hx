package machines.web;

import componentkit.Blueprint;
import componentkit.ComponentRegistry;
import componentkit.FeatureGraphProgram.FeatureGraphProgramData;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.HxonPath;

private class BoundsAccum {
  public var initialized:Bool = false;
  public var minX:Float = 0.0;
  public var minY:Float = 0.0;
  public var minZ:Float = 0.0;
  public var maxX:Float = 0.0;
  public var maxY:Float = 0.0;
  public var maxZ:Float = 0.0;

  public function new() {}
}

/**
 * Pure-data 3D preview scene builder for the Wasm-GC web configurator.
 *
 * Converts every resolved occurrence (including recursively expanded `SubAssembly` children,
 * `FeatureGraph` blueprints, and `.part.hxon` documents using `block`/`cylinder`/`extrude`/
 * `revolve`/`hole`/`boolean`) into BOTH:
 * 1. Exact local-space `FeatureGraph` op programs + 2D profile tables (`parts`) for real
 *    Manifold-WASM watertight CSG triangle meshes rendered in WebGL, and
 * 2. Lightweight world-space `primitives` fallback for Canvas 2D environments.
 */
class PreviewSceneBuilder {
  static inline final MAX_SUBASSEMBLY_DEPTH = 8;

  public static function build(assembly:EvaluatedAssembly, registry:ComponentRegistry):JsonValue {
    final primitives:Array<JsonValue> = [];
    final occurrences:Array<JsonValue> = [];
    final parts:Array<JsonValue> = [];
    final bounds = new BoundsAccum();

    for (occ in assembly.resolved) {
      occurrences.push(occurrenceJson(occ.id, occ.label, occ.componentId, occ.pose, null));
      if (occ.blueprint != null) {
        emitBlueprint(occ.id, occ.label, occ.componentId, occ.pose, occ.blueprint, registry, 0, primitives, occurrences,
          parts, bounds);
      }
    }

    if (!bounds.initialized) {
      bounds.minX = -250.0;
      bounds.minY = -250.0;
      bounds.minZ = 0.0;
      bounds.maxX = 250.0;
      bounds.maxY = 250.0;
      bounds.maxZ = 500.0;
    }

    return Object(JsonObject.of([
      new JsonField("bounds", Object(JsonObject.of([
        new JsonField("min", List([num(bounds.minX), num(bounds.minY), num(bounds.minZ)])),
        new JsonField("max", List([num(bounds.maxX), num(bounds.maxY), num(bounds.maxZ)]))
      ]))),
      new JsonField("occurrences", List(occurrences)),
      new JsonField("primitives", List(primitives)),
      new JsonField("parts", List(parts))
    ]));
  }

  static function emitBlueprint(pathId:String, label:String, componentId:String, worldPose:BlueprintPose,
      blueprint:Blueprint, registry:ComponentRegistry, depth:Int, primitives:Array<JsonValue>,
      occurrences:Array<JsonValue>, parts:Array<JsonValue>, bounds:BoundsAccum):Void {
    final color = colorForComponent(componentId);
    final opacity = opacityForComponent(componentId);

    switch blueprint.body {
      case FeatureGraph(features):
        for (feature in features) {
          emitFeature(pathId, feature, worldPose, color, opacity, primitives, bounds);
        }
        final encoded = FeatureGraphProgramEncoder.encodeFeatures(features);
        if (encoded != null) {
          parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity, encoded));
        } else {
          final fb = fallbackBoundsBox(blueprint);
          parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity,
            FeatureGraphProgramEncoder.encodeFallbackBox(fb.sx, fb.sy, fb.sz, fb.cx, fb.cy, fb.cz)));
        }

      case HxonPart(_, source, params):
        final emitted = emitHxonPartPrimitives(pathId, source, worldPose, color, opacity, primitives, bounds);
        if (emitted == 0) {
          emitFallbackFromPorts(pathId, blueprint, worldPose, color, opacity, primitives, bounds);
        }
        final encoded = FeatureGraphProgramEncoder.lowerHxonPart(source, params);
        if (encoded != null) {
          parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity, encoded));
        } else {
          final fb = fallbackBoundsBox(blueprint);
          parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity,
            FeatureGraphProgramEncoder.encodeFallbackBox(fb.sx, fb.sy, fb.sz, fb.cx, fb.cy, fb.cz)));
        }

      case PinnedAsset(_, _, _):
        emitFallbackFromPorts(pathId, blueprint, worldPose, color, opacity, primitives, bounds);
        final fb = fallbackBoundsBox(blueprint);
        parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity,
          FeatureGraphProgramEncoder.encodeFallbackBox(fb.sx, fb.sy, fb.sz, fb.cx, fb.cy, fb.cz)));

      case SubAssembly(children):
        if (depth >= MAX_SUBASSEMBLY_DEPTH) return;
        for (child in children) {
          final childPose = worldPose.compose(child.pose);
          final childPath = '$pathId/${child.id}';
          occurrences.push(occurrenceJson(childPath, child.id, child.componentId, childPose, pathId));
          if (registry.resolve(child.componentId, child.version) is Ok(desc)) {
            if (desc.build(child.inputs) is Ok(childBp)) {
              emitBlueprint(childPath, child.id, child.componentId, childPose, childBp, registry, depth + 1,
                primitives, occurrences, parts, bounds);
            }
          }
        }
    }
  }

  static function partProgramJson(occId:String, partName:String, componentId:String, worldPose:BlueprintPose,
      color:String, opacity:Float, program:FeatureGraphProgramData):JsonValue {
    final fields:Array<JsonField> = [
      new JsonField("occurrenceId", Text(occId)),
      new JsonField("partName", Text(partName)),
      new JsonField("componentId", Text(componentId)),
      new JsonField("color", Text(color)),
      new JsonField("opacity", num(opacity)),
      new JsonField("pose", poseJson(worldPose))
    ];
    for (f in FeatureGraphProgramEncoder.programJsonFields(program)) fields.push(f);
    return Object(JsonObject.of(fields));
  }

  static function fallbackBoundsBox(blueprint:Blueprint):{
    sx:Float,
    sy:Float,
    sz:Float,
    cx:Float,
    cy:Float,
    cz:Float
  } {
    var hasPort = false;
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;
    for (port in blueprint.ports) {
      if (port.anchor is DatumFrame(p)) {
        if (!hasPort) {
          minX = p.ox;
          minY = p.oy;
          minZ = p.oz;
          maxX = p.ox;
          maxY = p.oy;
          maxZ = p.oz;
          hasPort = true;
        } else {
          if (p.ox < minX) minX = p.ox;
          if (p.oy < minY) minY = p.oy;
          if (p.oz < minZ) minZ = p.oz;
          if (p.ox > maxX) maxX = p.ox;
          if (p.oy > maxY) maxY = p.oy;
          if (p.oz > maxZ) maxZ = p.oz;
        }
      }
    }
    final sx = hasPort ? Math.max(40.0, maxX - minX) : 80.0;
    final sy = hasPort ? Math.max(40.0, maxY - minY) : 80.0;
    final sz = hasPort ? Math.max(40.0, maxZ - minZ) : 80.0;
    final cx = hasPort ? (minX + maxX) * 0.5 : 0.0;
    final cy = hasPort ? (minY + maxY) * 0.5 : 0.0;
    final cz = hasPort ? (minZ + maxZ) * 0.5 : sz * 0.5;
    return {sx: sx, sy: sy, sz: sz, cx: cx, cy: cy, cz: cz};
  }

  static function emitFeature(occPath:String, feature:BlueprintFeature, worldPose:BlueprintPose, color:String,
      opacity:Float, primitives:Array<JsonValue>, bounds:BoundsAccum):Void {
    final fields = feature.fields;
    switch feature.kind {
      case "box":
        final sx = readNum(fields, "x", 0.0);
        final sy = readNum(fields, "y", 0.0);
        final sz = readNum(fields, "z", 0.0);
        if (sx <= 0.0 || sy <= 0.0 || sz <= 0.0) return;
        final ox = readNum(fields, "ox", 0.0);
        final oy = readNum(fields, "oy", 0.0);
        final oz = fields.exists("oz") ? readNum(fields, "oz", 0.0) : readNum(fields, "zMin", 0.0);
        emitBox(occPath, feature.id, sx, sy, sz, ox, oy, oz + sz * 0.5, worldPose, color, opacity, primitives, bounds);

      case "cylinder":
        final diameter = fields.exists("diameter") ? readNum(fields, "diameter", 0.0)
          : readNum(fields, "radius", 0.0) * 2.0;
        if (diameter <= 0.0) return;
        final axis = readVec3(fields, "axis", 0.0, 0.0, 1.0);
        final ox = readNum(fields, "ox", 0.0);
        final oy = readNum(fields, "oy", 0.0);
        final oz = readNum(fields, "oz", 0.0);
        final span = resolveCylinderSpan(fields);
        if (span.length <= 0.0) return;
        emitCylinder(occPath, feature.id, diameter * 0.5, span.length, ox + axis.x * span.start,
          oy + axis.y * span.start, oz + axis.z * span.start, axis.x, axis.y, axis.z, worldPose, color, opacity,
          primitives, bounds);

      case "hole":
        final diameter = readNum(fields, "diameter", 0.0);
        final depth = readNum(fields, "depth", 10.0);
        if (diameter <= 0.0 || depth <= 0.0) return;
        final ox = readNum(fields, "ox", readNum(fields, "x", 0.0));
        final oy = readNum(fields, "oy", readNum(fields, "y", 0.0));
        final oz = readNum(fields, "oz", readNum(fields, "z", 0.0));
        final axis = readVec3(fields, "axis", 0.0, 0.0, 1.0);
        final p0 = worldPose.transformPoint(ox, oy, oz);
        final dir = worldPose.transformVector(axis.x, axis.y, axis.z);
        primitives.push(Object(JsonObject.of([
          new JsonField("kind", Text("hole")),
          new JsonField("occurrenceId", Text(occPath)),
          new JsonField("featureId", Text(feature.id)),
          new JsonField("origin", List([num(p0.x), num(p0.y), num(p0.z)])),
          new JsonField("axis", List([num(dir.x), num(dir.y), num(dir.z)])),
          new JsonField("radius", num(diameter * 0.5)),
          new JsonField("length", num(depth)),
          new JsonField("color", Text("#1e293b")),
          new JsonField("opacity", num(0.85))
        ])));

      default:
    }
  }

  static function emitHxonPartPrimitives(occPath:String, source:String, worldPose:BlueprintPose, color:String,
      opacity:Float, primitives:Array<JsonValue>, bounds:BoundsAccum):Int {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return 0;
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") return 0;
    final root = doc.roots[0];

    final bindings = new Map<String, Expression>();
    final aliases = new Map<String, String>();
    final sketchesById = new Map<String, Block>();
    final sketchPrefixById = new Map<String, String>();
    final cutTargets = new Map<String, Bool>();

    final prefixOf = new Map<Block, String>();
    final counts = new Map<String, Int>();
    for (child in root.children) {
      final base = HxonPath.blockPath(child);
      counts.set(base, (counts.get(base) ?? 0) + 1);
    }
    final seen = new Map<String, Int>();
    for (child in root.children) {
      final base = HxonPath.blockPath(child);
      final total = counts.get(base) ?? 1;
      final prefix = if (total == 1) {
        base;
      } else {
        final idx = (seen.get(base) ?? 0) + 1;
        seen.set(base, idx);
        '$base~$idx';
      };
      prefixOf.set(child, prefix);
      if (child.id != null) aliases.set(child.id, prefix);
      for (field in child.fields) {
        bindings.set('$prefix.${field.name}', field.expression);
      }
      if (child.kind == "sketch" && child.id != null) {
        sketchesById.set(child.id, child);
        sketchPrefixById.set(child.id, prefix);
      }
    }

    final eval = new Evaluator(Units.metricMm(), bindings, aliases);

    // Identify secondary solid blocks subtracted by `boolean { operation = "cut" second = #id }`.
    for (child in root.children) {
      if (child.kind != "boolean") continue;
      final prefix = prefixOf.get(child) ?? "";
      final op = resolveText(eval, '$prefix.operation', "");
      if (op != "cut") continue;
      final secondField = child.field("second");
      if (secondField != null) {
        final refId = extractBlockRefId(secondField.expression);
        if (refId != null) cutTargets.set(refId, true);
      }
    }

    var emitted = 0;
    for (child in root.children) {
      if (child.id != null && cutTargets.exists(child.id)) continue;
      final prefix = prefixOf.get(child) ?? "";
      final featureId = child.id ?? (child.labels.length > 0 ? child.labels[0] : child.kind);

      switch child.kind {
        case "block":
          final sx = resolveNum(eval, '$prefix.x', 0.0);
          final sy = resolveNum(eval, '$prefix.y', 0.0);
          final sz = resolveNum(eval, '$prefix.z', 0.0);
          if (sx > 0.0 && sy > 0.0 && sz > 0.0) {
            final ox = resolveNum(eval, '$prefix.x0', resolveNum(eval, '$prefix.ox', 0.0));
            final oy = resolveNum(eval, '$prefix.y0', resolveNum(eval, '$prefix.oy', 0.0));
            final oz = resolveNum(eval, '$prefix.z0', resolveNum(eval, '$prefix.oz', 0.0));
            emitBox(occPath, featureId, sx, sy, sz, ox, oy, oz + sz * 0.5, worldPose, color, opacity, primitives,
              bounds);
            emitted++;
          }

        case "cylinder":
          final radius = eval.hasBinding('$prefix.radius')
            ? resolveNum(eval, '$prefix.radius', 0.0)
            : resolveNum(eval, '$prefix.diameter', 0.0) * 0.5;
          final fromVal = resolveNum(eval, '$prefix.from', 0.0);
          final toVal = eval.hasBinding('$prefix.to')
            ? resolveNum(eval, '$prefix.to', 0.0)
            : fromVal + resolveNum(eval, '$prefix.length', 0.0);
          final len = toVal - fromVal;
          if (radius > 0.0 && Math.abs(len) > 1e-6) {
            final ox = resolveNum(eval, '$prefix.ox', resolveNum(eval, '$prefix.x', 0.0));
            final oy = resolveNum(eval, '$prefix.oy', resolveNum(eval, '$prefix.y', 0.0));
            final oz = resolveNum(eval, '$prefix.oz', resolveNum(eval, '$prefix.z', 0.0));
            final axis = resolveVec3(eval, '$prefix.axis', 0.0, 0.0, 1.0);
            final start = len >= 0.0 ? fromVal : toVal;
            final absLen = Math.abs(len);
            emitCylinder(occPath, featureId, radius, absLen, ox + axis.x * start, oy + axis.y * start,
              oz + axis.z * start, axis.x, axis.y, axis.z, worldPose, color, opacity, primitives, bounds);
            emitted++;
          }

        case "extrude":
          final sourceField = child.field("source");
          final sketchId = sourceField != null ? extractBlockRefId(sourceField.expression) : null;
          final sketchPrefix = sketchId != null ? sketchPrefixById.get(sketchId) : null;
          if (sketchPrefix != null) {
            final amount = resolveNum(eval, '$prefix.amount', 0.0);
            if (Math.abs(amount) > 1e-6) {
              final w = resolveNum(eval, '$sketchPrefix.width', 0.0);
              final h = resolveNum(eval, '$sketchPrefix.height', 0.0);
              final sx = resolveNum(eval, '$sketchPrefix.x', 0.0);
              final sy = resolveNum(eval, '$sketchPrefix.y', 0.0);
              final sz = resolveNum(eval, '$sketchPrefix.z', 0.0);
              final plane = resolveText(eval, '$sketchPrefix.plane', "XY").toUpperCase();
              final dir = resolveVec3(eval, '$prefix.direction', 0.0, 0.0, 1.0);
              if (w > 0.0 && h > 0.0) {
                final absAmt = Math.abs(amount);
                final halfStep = amount * 0.5;
                if (plane == "XZ") {
                  emitBox(occPath, featureId, w, absAmt, h, sx + dir.x * halfStep, sy + dir.y * halfStep,
                    sz + dir.z * halfStep, worldPose, color, opacity, primitives, bounds);
                } else if (plane == "YZ") {
                  emitBox(occPath, featureId, absAmt, w, h, sx + dir.x * halfStep, sy + dir.y * halfStep,
                    sz + dir.z * halfStep, worldPose, color, opacity, primitives, bounds);
                } else {
                  emitBox(occPath, featureId, w, h, absAmt, sx + dir.x * halfStep, sy + dir.y * halfStep,
                    sz + dir.z * halfStep, worldPose, color, opacity, primitives, bounds);
                }
                emitted++;
              }
            }
          }

        default:
      }
    }
    return emitted;
  }

  static function emitFallbackFromPorts(occPath:String, blueprint:Blueprint, worldPose:BlueprintPose, color:String,
      opacity:Float, primitives:Array<JsonValue>, bounds:BoundsAccum):Void {
    var hasPort = false;
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;
    for (port in blueprint.ports) {
      if (port.anchor is DatumFrame(p)) {
        if (!hasPort) {
          minX = p.ox;
          minY = p.oy;
          minZ = p.oz;
          maxX = p.ox;
          maxY = p.oy;
          maxZ = p.oz;
          hasPort = true;
        } else {
          if (p.ox < minX) minX = p.ox;
          if (p.oy < minY) minY = p.oy;
          if (p.oz < minZ) minZ = p.oz;
          if (p.ox > maxX) maxX = p.ox;
          if (p.oy > maxY) maxY = p.oy;
          if (p.oz > maxZ) maxZ = p.oz;
        }
      }
    }
    final sx = hasPort ? Math.max(40.0, maxX - minX) : 80.0;
    final sy = hasPort ? Math.max(40.0, maxY - minY) : 80.0;
    final sz = hasPort ? Math.max(40.0, maxZ - minZ) : 80.0;
    final cx = hasPort ? (minX + maxX) * 0.5 : 0.0;
    final cy = hasPort ? (minY + maxY) * 0.5 : 0.0;
    final cz = hasPort ? (minZ + maxZ) * 0.5 : sz * 0.5;
    emitBox(occPath, "bounds", sx, sy, sz, cx, cy, cz, worldPose, color, opacity, primitives, bounds);
  }

  static function emitBox(occPath:String, featureId:String, sx:Float, sy:Float, sz:Float, localCx:Float, localCy:Float,
      localCz:Float, worldPose:BlueprintPose, color:String, opacity:Float, primitives:Array<JsonValue>,
      bounds:BoundsAccum):Void {
    final center = worldPose.transformPoint(localCx, localCy, localCz);
    final hx = sx * 0.5;
    final hy = sy * 0.5;
    final hz = sz * 0.5;
    // Expand AABB by all 8 transformed corners.
    final signs = [-1.0, 1.0];
    for (dx in signs) {
      for (dy in signs) {
        for (dz in signs) {
          final pt = worldPose.transformPoint(localCx + dx * hx, localCy + dy * hy, localCz + dz * hz);
          expandBounds(bounds, pt.x, pt.y, pt.z);
        }
      }
    }

    primitives.push(Object(JsonObject.of([
      new JsonField("kind", Text("box")),
      new JsonField("occurrenceId", Text(occPath)),
      new JsonField("featureId", Text(featureId)),
      new JsonField("center", List([num(center.x), num(center.y), num(center.z)])),
      new JsonField("size", List([num(sx), num(sy), num(sz)])),
      new JsonField("basis", List([
        num(worldPose.xx),
        num(worldPose.xy),
        num(worldPose.xz),
        num(worldPose.yx),
        num(worldPose.yy),
        num(worldPose.yz),
        num(worldPose.zx),
        num(worldPose.zy),
        num(worldPose.zz)
      ])),
      new JsonField("color", Text(color)),
      new JsonField("opacity", num(opacity))
    ])));
  }

  static function emitCylinder(occPath:String, featureId:String, radius:Float, length:Float, localOx:Float,
      localOy:Float, localOz:Float, localAx:Float, localAy:Float, localAz:Float, worldPose:BlueprintPose, color:String,
      opacity:Float, primitives:Array<JsonValue>, bounds:BoundsAccum):Void {
    final p0 = worldPose.transformPoint(localOx, localOy, localOz);
    final p1 = worldPose.transformPoint(localOx + localAx * length, localOy + localAy * length,
      localOz + localAz * length);
    final dir = worldPose.transformVector(localAx, localAy, localAz);

    expandBounds(bounds, p0.x - radius, p0.y - radius, p0.z - radius);
    expandBounds(bounds, p0.x + radius, p0.y + radius, p0.z + radius);
    expandBounds(bounds, p1.x - radius, p1.y - radius, p1.z - radius);
    expandBounds(bounds, p1.x + radius, p1.y + radius, p1.z + radius);

    primitives.push(Object(JsonObject.of([
      new JsonField("kind", Text("cylinder")),
      new JsonField("occurrenceId", Text(occPath)),
      new JsonField("featureId", Text(featureId)),
      new JsonField("start", List([num(p0.x), num(p0.y), num(p0.z)])),
      new JsonField("end", List([num(p1.x), num(p1.y), num(p1.z)])),
      new JsonField("axis", List([num(dir.x), num(dir.y), num(dir.z)])),
      new JsonField("radius", num(radius)),
      new JsonField("length", num(length)),
      new JsonField("color", Text(color)),
      new JsonField("opacity", num(opacity))
    ])));
  }

  static function occurrenceJson(id:String, label:String, componentId:String, pose:BlueprintPose,
      parentId:Null<String>):JsonValue {
    return Object(JsonObject.of([
      new JsonField("id", Text(id)),
      new JsonField("label", Text(label)),
      new JsonField("componentId", Text(componentId)),
      new JsonField("parentId", parentId == null ? Null : Text(parentId)),
      new JsonField("pose", poseJson(pose))
    ]));
  }

  public static function poseJson(pose:BlueprintPose):JsonValue {
    return Object(JsonObject.of([
      new JsonField("ox", num(pose.ox)),
      new JsonField("oy", num(pose.oy)),
      new JsonField("oz", num(pose.oz)),
      new JsonField("xx", num(pose.xx)),
      new JsonField("xy", num(pose.xy)),
      new JsonField("xz", num(pose.xz)),
      new JsonField("yx", num(pose.yx)),
      new JsonField("yy", num(pose.yy)),
      new JsonField("yz", num(pose.yz)),
      new JsonField("zx", num(pose.zx)),
      new JsonField("zy", num(pose.zy)),
      new JsonField("zz", num(pose.zz))
    ]));
  }

  static function resolveCylinderSpan(fields:Map<String, Value>):{start:Float, length:Float} {
    if (fields.exists("from") && fields.exists("to")) {
      final f = readNum(fields, "from", 0.0);
      final t = readNum(fields, "to", 0.0);
      final delta = t - f;
      return delta >= 0.0 ? {start: f, length: delta} : {start: t, length: -delta};
    }
    if (fields.exists("from") && fields.exists("length")) {
      final f = readNum(fields, "from", 0.0);
      final l = readNum(fields, "length", 0.0);
      return l >= 0.0 ? {start: f, length: l} : {start: f + l, length: -l};
    }
    if (fields.exists("zMin") && fields.exists("length")) {
      final zMin = readNum(fields, "zMin", 0.0);
      final l = readNum(fields, "length", 0.0);
      return l >= 0.0 ? {start: zMin, length: l} : {start: zMin + l, length: -l};
    }
    return {start: 0.0, length: Math.abs(readNum(fields, "length", 0.0))};
  }

  static function readNum(fields:Map<String, Value>, key:String, fallback:Float):Float {
    return switch fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: fallback;
    };
  }

  static function readVec3(fields:Map<String, Value>, key:String, fx:Float, fy:Float,
      fz:Float):{
        x:Float,
        y:Float,
        z:Float
      } {
    final raw = fields.get(key);
    if (raw is List(items)) {
      if (items.length == 3) {
        final vx = switch items[0] {
          case Number(n, _) if (Math.isFinite(n)): n;
          default: fx;
        };
        final vy = switch items[1] {
          case Number(n, _) if (Math.isFinite(n)): n;
          default: fy;
        };
        final vz = switch items[2] {
          case Number(n, _) if (Math.isFinite(n)): n;
          default: fz;
        };
        final len = Math.sqrt(vx * vx + vy * vy + vz * vz);
        if (len > 1e-12) return {x: vx / len, y: vy / len, z: vz / len};
      }
    }
    return {x: fx, y: fy, z: fz};
  }

  static function resolveNum(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Number(n, _)) if (Math.isFinite(n)): n;
      default: fallback;
    };
  }

  static function resolveText(eval:Evaluator, key:String, fallback:String):String {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Text(s)): s;
      default: fallback;
    };
  }

  static function resolveVec3(eval:Evaluator, key:String, fx:Float, fy:Float, fz:Float):{x:Float, y:Float, z:Float} {
    if (!eval.hasBinding(key)) return {x: fx, y: fy, z: fz};
    final res = eval.resolve(key);
    if (res is Ok(val)) {
      if (val is List(items)) {
        if (items.length == 3) {
          final vx = switch items[0] {
            case Number(n, _) if (Math.isFinite(n)): n;
            default: fx;
          };
          final vy = switch items[1] {
            case Number(n, _) if (Math.isFinite(n)): n;
            default: fy;
          };
          final vz = switch items[2] {
            case Number(n, _) if (Math.isFinite(n)): n;
            default: fz;
          };
          final len = Math.sqrt(vx * vx + vy * vy + vz * vz);
          if (len > 1e-12) return {x: vx / len, y: vy / len, z: vz / len};
        }
      }
    }
    return {x: fx, y: fy, z: fz};
  }

  static function extractBlockRefId(expr:Expression):Null<String> {
    return switch expr {
      case Reference(id): id;
      case ReferencePath(id, _): id;
      default: null;
    };
  }

  static function expandBounds(b:BoundsAccum, x:Float, y:Float, z:Float):Void {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return;
    if (!b.initialized) {
      b.initialized = true;
      b.minX = x;
      b.minY = y;
      b.minZ = z;
      b.maxX = x;
      b.maxY = y;
      b.maxZ = z;
      return;
    }
    if (x < b.minX) b.minX = x;
    if (y < b.minY) b.minY = y;
    if (z < b.minZ) b.minZ = z;
    if (x > b.maxX) b.maxX = x;
    if (y > b.maxY) b.maxY = y;
    if (z > b.maxZ) b.maxZ = z;
  }

  static function colorForComponent(componentId:String):String {
    if (componentId.contains("extrusion-frame")) return "#94a3b8";
    if (componentId.contains("enclosure")) return "#64748b";
    if (componentId.contains("linear-stage") || componentId.contains("xyz-stage")) return "#3b82f6";
    if (componentId.contains("belt-drive")) return "#06b6d4";
    if (componentId.contains("robot-arm")) return "#f59e0b";
    if (componentId.contains("gripper") || componentId.contains("vacuum-head")) return "#a855f7";
    if (componentId.contains("spindle") || componentId.contains("mill-head")) return "#ef4444";
    if (componentId.contains("press-ram") || componentId.contains("gantry-welder")) return "#f97316";
    if (componentId.contains("hotwire-bow") || componentId.contains("screwdriver")) return "#ec4899";
    if (componentId.contains("mobile-chassis")) return "#22c55e";
    if (componentId.contains("worktable")) return "#64748b";
    if (componentId.contains("servo")) return "#6366f1";
    return "#10b981";
  }

  static function opacityForComponent(componentId:String):Float {
    if (componentId.contains("enclosure")) return 0.35;
    return 1.0;
  }

  static function num(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? Math.round(v * 1000.0) / 1000.0 : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
