package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartBody;
import cadkit.parametric.DocumentHxonSchema.HxonPartSketch;
import componentkit.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Units;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.HxonDocument;
import std.schema.HxonPath;

/** Pure-data result of lowering a `.part.hxon` document into unified `FeatureGraph` IR. */
struct LoweredFeatureGraph {
  public final features:ReadonlyArray<BlueprintFeature>;
  public final outputFeatureId:String;
  public final tagPrefix:String;
}

typedef LoweredFaceHole = {
  final u:Float;
  final v:Float;
  final r:Float;
}

typedef LoweredBoxMeta = {
  final xmin:Float;
  final xmax:Float;
  final ymin:Float;
  final ymax:Float;
  final zmin:Float;
  final zmax:Float;
  final faceHoles:Map<String, Array<LoweredFaceHole>>;
}

/**
 * Lowers supported `.part.hxon` documents (`block`, `cylinder`, primitive `sketch` + cardinal
 * `extrude`, `plain`/`counterbore` `hole`, `boolean`) into pure-data `BlueprintFeature` IR so
 * `BlueprintCompiler` evaluates them through the exact same single-call native C++ batch executor
 * as procedural `FeatureGraph` blueprints.
 *
 * Documents containing advanced B-Rep operations not yet in the flat batch IR (constrained
 * sketches, revolves, fillets, chamfers, sweeps, lofts, shells, drafts, mirrors, patterns,
 * countersunk/tapped holes, non-mm units, or suppressed features) return `null` and fall back
 * cleanly to `DocumentHxon`.
 */
class FeatureGraphLowerer {
  /** Parse a `.part.hxon` source string and attempt to lower it into `FeatureGraph` IR.
      Returns `Ok(null)` when the document requires the full `DocumentHxon` B-Rep pipeline. */
  public static function tryLowerSource(source:String):Result<Null<LoweredFeatureGraph>, String> {
    final hxon = switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(doc): doc;
      case Err(error): return Err(error);
    };
    return Ok(tryLowerDocument(hxon));
  }

  /** Attempt to lower an already-bound `HxonDocument<HxonPart>` into `FeatureGraph` IR. */
  public static function tryLowerDocument(hxon:HxonDocument<HxonPart>):Null<LoweredFeatureGraph> {
    final part = hxon.value;
    if (part.length_unit != "mm") return null;
    if (part.pinnedAsset.length > 0) return null;

    final blocks = featureIndex(part.block, part.body, body -> body.block, item -> item.header);
    final cylinders = featureIndex(part.cylinder, part.body, body -> body.cylinder, item -> item.header);
    final sketches = featureIndex(part.sketch, part.body, body -> body.sketch, item -> item.header);
    final extrudes = featureIndex(part.extrude, part.body, body -> body.extrude, item -> item.header);
    final holes = featureIndex(part.hole, part.body, body -> body.hole, item -> item.header);
    final booleans = featureIndex(part.boolean, part.body, body -> body.boolean, item -> item.header);
    final bodies = new Map<String, HxonPartBody>();
    for (body in part.body) bodies.set(headerPath(body.header), body);

    final nodesInOrder:Array<{node:Block, path:String}> = [];
    final nodeLookup = new Map<String, {node:Block, path:String}>();
    final sketchLookup = new Map<String, HxonPartSketch>();

    function registerNode(node:Block):Bool {
      if (node.kind == "sketch") {
        final path = HxonPath.blockPath(node);
        final data = sketches.get(path);
        if (data == null || !data.active) return false;
        if (data.profile != "rectangle" && data.profile != "circle") return false;
        sketchLookup.set(path, data);
        final id = node.id;
        if (id != null) sketchLookup.set(id, data);
        return true;
      }
      if (node.kind != "block" && node.kind != "cylinder" && node.kind != "extrude" && node.kind != "hole"
        && node.kind != "boolean") {
        return false;
      }
      final path = HxonPath.blockPath(node);
      final rec = {node: node, path: path};
      nodesInOrder.push(rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
      return true;
    }

    final rootBlock = hxon.document.roots[0];
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") continue;
      if (child.kind == "body") {
        final bodyPath = HxonPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null || !bodyData.active) return null;
        for (featNode in child.children) {
          if (!registerNode(featNode)) return null;
        }
        continue;
      }
      if (!registerNode(child)) return null;
    }

    if (nodesInOrder.length == 0) return null;

    final loweredFeatures:Array<BlueprintFeature> = [];
    final idByPath = new Map<String, String>();
    final idByRef = new Map<String, String>();
    final boxMetaById = new Map<String, LoweredBoxMeta>();
    final consumed = new Map<String, Bool>();
    final visiting = new Map<String, Bool>();
    var lastSolidId:Null<String> = null;
    var failed = false;

    var lowerRecord:({node: Block, path: String}) -> Null<String> = _ -> null;

    function resolveRef(key:String):Null<String> {
      final existing = idByRef.get(key);
      if (existing != null) return existing;
      final targetRec = nodeLookup.get(key);
      if (targetRec == null) return null;
      return lowerRecord(targetRec);
    }

    lowerRecord = function(rec:{node:Block, path:String}):Null<String> {
      if (failed) return null;
      final existing = idByPath.get(rec.path);
      if (existing != null) return existing;
      if (visiting.exists(rec.path)) {
        failed = true;
        return null;
      }
      visiting.set(rec.path, true);

      final node = rec.node;
      final path = rec.path;
      final featId = node.id ?? path;

      switch node.kind {
        case "block":
          final data = blocks.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final sx = data.x.value;
          final sy = data.y.value;
          final sz = data.z.value;
          if (!Math.isFinite(sx) || !Math.isFinite(sy) || !Math.isFinite(sz) || sx <= 0.0 || sy <= 0.0 || sz <= 0.0) {
            failed = true;
            return null;
          }
          if (data.align.length != 3) {
            failed = true;
            return null;
          }
          final x0 = alignStart(sx, data.align[0]);
          final y0 = alignStart(sy, data.align[1]);
          final z0 = alignStart(sz, data.align[2]);
          if (x0 == null || y0 == null || z0 == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "box", [
            "x" => Number(sx, "length"),
            "y" => Number(sy, "length"),
            "z" => Number(sz, "length"),
            "align" => List([Text(data.align[0]), Text(data.align[1]), Text(data.align[2])])
          ]));
          boxMetaById.set(featId, {
            xmin: x0,
            xmax: x0 + sx,
            ymin: y0,
            ymax: y0 + sy,
            zmin: z0,
            zmax: z0 + sz,
            faceHoles: new Map()
          });

        case "cylinder":
          final data = cylinders.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final radius = data.radius.value;
          final fromVal = data.from.value;
          final toVal = data.to.value;
          final axis = normalizeVector(data.axis);
          if (axis == null || !Math.isFinite(radius) || !Math.isFinite(fromVal) || !Math.isFinite(toVal)
            || radius <= 0.0 || toVal <= fromVal) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
            "radius" => Number(radius, "length"),
            "from" => Number(fromVal, "length"),
            "to" => Number(toVal, "length"),
            "origin_x" => Number(data.origin_x.value, "length"),
            "origin_y" => Number(data.origin_y.value, "length"),
            "origin_z" => Number(data.origin_z.value, "length"),
            "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")])
          ]));

        case "extrude":
          final data = extrudes.get(path);
          if (data == null || !data.active || data.operation != "new") {
            failed = true;
            return null;
          }
          final sketch = sketchLookup.get(data.source);
          if (sketch == null) {
            failed = true;
            return null;
          }
          final plane = resolveSketchPlane(sketch.plane, sketch.x.value, sketch.y.value, sketch.z.value);
          final rawDir = normalizeVector(data.direction);
          final snappedDir = rawDir == null ? null : snapCardinalAxis(rawDir);
          final amount = data.amount.value;
          if (plane == null || snappedDir == null || !Math.isFinite(amount) || amount <= 0.0) {
            failed = true;
            return null;
          }
          if (Math.abs(snappedDir.dot(plane.normal)) < 1.0 - 1e-9) {
            failed = true;
            return null;
          }
          final sign = data.reversed ? -1.0 : 1.0;
          final extrudeDir = snappedDir.scale(sign);
          if (sketch.profile == "rectangle") {
            final w = sketch.width.value;
            final h = sketch.height.value;
            if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
              failed = true;
              return null;
            }
            final halfSpan = plane.xDirection.scale(w * 0.5).add(plane.yDirection.scale(h * 0.5));
            final hx = Math.abs(halfSpan.x);
            final hy = Math.abs(halfSpan.y);
            final hz = Math.abs(halfSpan.z);
            final startVec = data.symmetric ? extrudeDir.scale(-amount * 0.5) : new Vector(0.0, 0.0, 0.0);
            final endVec = data.symmetric ? extrudeDir.scale(amount * 0.5) : extrudeDir.scale(amount);
            final xmin = plane.origin.x - hx + Math.min(startVec.x, endVec.x);
            final xmax = plane.origin.x + hx + Math.max(startVec.x, endVec.x);
            final ymin = plane.origin.y - hy + Math.min(startVec.y, endVec.y);
            final ymax = plane.origin.y + hy + Math.max(startVec.y, endVec.y);
            final zmin = plane.origin.z - hz + Math.min(startVec.z, endVec.z);
            final zmax = plane.origin.z + hz + Math.max(startVec.z, endVec.z);
            loweredFeatures.push(new BlueprintFeature(featId, "box", [
              "x" => Number(xmax - xmin, "length"),
              "y" => Number(ymax - ymin, "length"),
              "z" => Number(zmax - zmin, "length"),
              "ox" => Number(xmin, "length"),
              "oy" => Number(ymin, "length"),
              "oz" => Number(zmin, "length"),
              "align" => List([Text("min"), Text("min"), Text("min")])
            ]));
            boxMetaById.set(featId, {
              xmin: xmin,
              xmax: xmax,
              ymin: ymin,
              ymax: ymax,
              zmin: zmin,
              zmax: zmax,
              faceHoles: new Map()
            });
          } else {
            final radius = sketch.width.value;
            if (!Math.isFinite(radius) || radius <= 0.0) {
              failed = true;
              return null;
            }
            final fromVal = data.symmetric ? -amount * 0.5 : 0.0;
            final toVal = data.symmetric ? amount * 0.5 : amount;
            loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
              "radius" => Number(radius, "length"),
              "from" => Number(fromVal, "length"),
              "to" => Number(toVal, "length"),
              "origin_x" => Number(plane.origin.x, "length"),
              "origin_y" => Number(plane.origin.y, "length"),
              "origin_z" => Number(plane.origin.z, "length"),
              "axis" => List([Number(extrudeDir.x, ""), Number(extrudeDir.y, ""), Number(extrudeDir.z, "")])
            ]));
          }

        case "hole":
          final data = holes.get(path);
          if (data == null || !data.active || !data.cut
            || (data.style != "plain" && data.style != "counterbore") || data.face_name != null) {
            failed = true;
            return null;
          }
          if (data.mode != "through-all" && data.mode != "blind") {
            failed = true;
            return null;
          }
          if (data.face_position != "max" && data.face_position != "min") {
            failed = true;
            return null;
          }
          final targetId = resolveRef(data.target);
          if (targetId == null) {
            failed = true;
            return null;
          }
          final targetBox = boxMetaById.get(targetId);
          if (targetBox == null) {
            failed = true;
            return null;
          }
          final rawAxis = normalizeVector(data.face_axis);
          if (rawAxis == null) {
            failed = true;
            return null;
          }
          final snappedAxis = snapCardinalAxis(rawAxis);
          if (snappedAxis == null) {
            failed = true;
            return null;
          }
          final normal = data.face_position == "max" ? snappedAxis : snappedAxis.scale(-1.0);
          final faceKey = cardinalFaceKey(normal);
          final oppNormal = normal.scale(-1.0);
          final oppFaceKey = cardinalFaceKey(oppNormal);

          final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
          final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
          final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
          final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
          final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
          final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

          final xDir = DocumentHxon.holeXDirection(normal);
          final yDir = normal.cross(xDir);
          final faceCenter = new Vector(cx + normal.x * hx, cy + normal.y * hy, cz + normal.z * hz);
          final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
          final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
          final span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);

          final isCounterbore = data.style == "counterbore";
          final diameter = data.diameter.value;
          final hr = diameter * 0.5;
          final depth = data.depth.value;
          final recessDia = isCounterbore ? data.recess_diameter.value : 0.0;
          final recessDepth = isCounterbore ? data.recess_depth.value : 0.0;
          final rr = recessDia * 0.5;
          if (!Math.isFinite(diameter) || hr <= 0.0 || !Math.isFinite(data.x.value) || !Math.isFinite(data.y.value)) {
            failed = true;
            return null;
          }
          if (data.mode == "blind" && (!Math.isFinite(depth) || depth <= 0.0 || depth >= span - 1e-3)) {
            failed = true;
            return null;
          }
          if (isCounterbore) {
            final maxRecessDepth = data.mode == "blind" ? depth - 1e-3 : span - 1e-3;
            if (!Math.isFinite(recessDia) || recessDia <= diameter || !Math.isFinite(recessDepth)
              || recessDepth <= 0.0 || recessDepth >= maxRecessDepth) {
              failed = true;
              return null;
            }
          }
          final entryRadius = isCounterbore ? rr : hr;

          // Exact area-weighted centroid of the trimmed planar face (matches OCCT FaceWorkplane.resolve).
          final existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
          final faceArea = 4.0 * halfU * halfV;
          var removedArea = 0.0;
          var sumAu = 0.0;
          var sumAv = 0.0;
          for (h in existingHoles) {
            final a = Math.PI * h.r * h.r;
            removedArea += a;
            sumAu += a * h.u;
            sumAv += a * h.v;
          }
          final remainingArea = faceArea - removedArea;
          if (remainingArea <= 1e-6) {
            failed = true;
            return null;
          }
          final centroidU = -sumAu / remainingArea;
          final centroidV = -sumAv / remainingArea;
          final hu = centroidU + data.x.value;
          final hv = centroidV + data.y.value;

          // Require hole strictly inside face bounds and non-overlapping prior holes so centroid math is exact.
          if (Math.abs(hu) + entryRadius >= halfU - 1e-3 || Math.abs(hv) + entryRadius >= halfV - 1e-3) {
            failed = true;
            return null;
          }
          for (h in existingHoles) {
            final du = hu - h.u;
            final dv = hv - h.v;
            if (Math.sqrt(du * du + dv * dv) <= entryRadius + h.r + 1e-3) {
              failed = true;
              return null;
            }
          }

          final margin = Math.max(1e-7 * Math.max(1.0, span), 1e-7);
          final boreLength = data.mode == "blind" ? depth + margin : span + 2.0 * margin;
          final localOrigin = faceCenter.add(xDir.scale(hu)).add(yDir.scale(hv)).add(normal.scale(margin));
          final drillAxis = oppNormal;

          if (isCounterbore) {
            final boreId = featId + "$bore";
            loweredFeatures.push(new BlueprintFeature(boreId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(boreId),
              "radius" => Number(rr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(recessDepth + margin, "length")
            ]));
            consumed.set(boreId, true);
          } else {
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
          }

          final nextMeta = cloneBoxMeta(targetBox);
          final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
          nextFaceList.push({u: hu, v: hv, r: entryRadius});
          nextMeta.faceHoles.set(faceKey, nextFaceList);
          if (data.mode == "through-all") {
            final oppCenter = new Vector(cx + oppNormal.x * hx, cy + oppNormal.y * hy, cz + oppNormal.z * hz);
            final oppXDir = DocumentHxon.holeXDirection(oppNormal);
            final oppYDir = oppNormal.cross(oppXDir);
            final rel = faceCenter.add(xDir.scale(hu)).add(yDir.scale(hv)).subtract(oppCenter);
            final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
            oppList.push({u: rel.dot(oppXDir), v: rel.dot(oppYDir), r: hr});
            nextMeta.faceHoles.set(oppFaceKey, oppList);
          }
          boxMetaById.set(featId, nextMeta);

        case "boolean":
          final data = booleans.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          if (data.operation != "fuse" && data.operation != "cut" && data.operation != "common") {
            failed = true;
            return null;
          }
          final firstId = resolveRef(data.first);
          final secondId = resolveRef(data.second);
          if (firstId == null || secondId == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, data.operation, [
            "first" => Text(firstId),
            "second" => Text(secondId)
          ]));
          consumed.set(firstId, true);
          consumed.set(secondId, true);

        default:
          failed = true;
          return null;
      }

      visiting.remove(rec.path);
      idByPath.set(path, featId);
      if (node.id != null) idByRef.set(node.id, featId);
      lastSolidId = featId;
      return featId;
    };

    for (rec in nodesInOrder) {
      if (lowerRecord(rec) == null || failed) return null;
    }

    final outputId = if (part.output != null) idByRef.get(part.output) else lastSolidId;
    if (outputId == null || loweredFeatures.length == 0) return null;

    // Require a single unconsumed output solid matching DocumentHxon's single-output semantics.
    var unconsumedCount = 0;
    var soleUnconsumed:Null<String> = null;
    for (feat in loweredFeatures) {
      if (!consumed.exists(feat.id)) {
        unconsumedCount++;
        soleUnconsumed = feat.id;
      }
    }
    if (unconsumedCount != 1 || soleUnconsumed != outputId) return null;

    return new LoweredFeatureGraph(loweredFeatures, outputId, "hxon-");
  }

  static function resolveSketchPlane(name:String, x:Float, y:Float, z:Float):Null<Plane> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final base = switch name {
      case "XY": Plane.XY();
      case "XZ": Plane.XZ();
      case "YZ": Plane.YZ();
      default: return null;
    };
    return (x == 0.0 && y == 0.0 && z == 0.0) ? base : new Plane(new Vector(x, y, z), base.xDirection, base.normal);
  }

  static function cloneBoxMeta(meta:LoweredBoxMeta):LoweredBoxMeta {
    final copied = new Map<String, Array<LoweredFaceHole>>();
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

  static function alignStart(size:Float, align:String):Null<Float> {
    return switch align {
      case "min": 0.0;
      case "centre": -size * 0.5;
      case "max": -size;
      default: null;
    };
  }

  static function normalizeVector(values:Array<Float>):Null<Vector> {
    if (values.length != 3) return null;
    if (!Math.isFinite(values[0]) || !Math.isFinite(values[1]) || !Math.isFinite(values[2])) return null;
    final vec = new Vector(values[0], values[1], values[2]);
    if (vec.length() < 1e-12) return null;
    return vec.normalized();
  }

  static function snapCardinalAxis(v:Vector):Null<Vector> {
    if (Math.abs(v.x) > 1.0 - 1e-9 && Math.abs(v.y) < 1e-9 && Math.abs(v.z) < 1e-9)
      return new Vector(v.x > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
    if (Math.abs(v.y) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.z) < 1e-9)
      return new Vector(0.0, v.y > 0.0 ? 1.0 : -1.0, 0.0);
    if (Math.abs(v.z) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.y) < 1e-9)
      return new Vector(0.0, 0.0, v.z > 0.0 ? 1.0 : -1.0);
    return null;
  }

  static function cardinalFaceKey(n:Vector):String {
    if (n.x > 0.5) return "+x";
    if (n.x < -0.5) return "-x";
    if (n.y > 0.5) return "+y";
    if (n.y < -0.5) return "-y";
    if (n.z > 0.5) return "+z";
    return "-z";
  }

  static function featureIndex<T>(root:Array<T>, bodies:Array<HxonPartBody>,
      children:HxonPartBody->Array<T>, header:T->BlockHeader):Map<String, T> {
    final result = new Map<String, T>();
    function add(items:Array<T>):Void {
      for (item in items) result.set(headerPath(header(item)), item);
    }
    add(root);
    for (body in bodies) add(children(body));
    return result;
  }

  static function headerPath(header:BlockHeader):String {
    final label = header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
    return header.kind + "." + HxonPath.slug(label);
  }
}
