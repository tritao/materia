package machinekit.tooling;

import cadkit.modeling.Model;
import cadkit.modeling.Part;
import cadkit.modeling.Scope;
import cadkit.modeling.Vector;
import materia.casting.Box3;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.process.AggregateGate;
import materia.tooling.process.AggregateGate.AggregateBoundary;
import materia.tooling.process.AggregateGate.AggregateGap;
import materia.tooling.process.AggregateGate.AggregateReport;
import materia.tooling.process.CastingProcessSpec.CastabilityLimits;

typedef WallObstacle = {
  var ids:Array<String>;
  var insert:Bool;
  var featureIds:Array<String>;
  var assemblyIds:Array<String>;
  var tooling:Bool;
  var part:Part;
  var box:Box3;
}
typedef WallPlane = {
  var face:Model;
  var box:Box3;
  var axis:Int;
  var coordinate:Float;
  var normal:Float;
}

/** Source geometry only. Bounds cull queries and locate findings; native BREP
 * distances and Boolean material prisms determine every reported thickness. */
class CastingWallReview {
  static inline final EPS = 1e-7;
  static function bounds(part:Model):Box3 {
    var b = part.shape.bounds(), a = b.get_min(), c = b.get_max();
    return {
      x: a.get_x(),
      y: a.get_y(),
      z: a.get_z(),
      width: c.get_x() - a.get_x(),
      depth: c.get_y() - a.get_y(),
      height: c.get_z() - a.get_z()
    };
  }
  static function lo(b:Box3, axis:Int):Float return axis == 0 ? b.x : axis == 1 ? b.y : b.z;
  static function size(b:Box3, axis:Int):Float return axis == 0 ? b.width : axis == 1 ? b.depth : b.height;
  static function overlap(a:Box3, b:Box3, axis:Int):Float return Math.min(lo(a, axis) + size(a, axis),
    lo(b, axis) + size(b, axis)) - Math.max(lo(a, axis),
    lo(b, axis));
  static function vector(axis:Int, value:Float):Vector return new Vector(axis == 0 ? value : 0,
    axis == 1 ? value : 0,
    axis == 2 ? value : 0);
  static function separation(a:Box3, b:Box3):Float {
    var squared = 0.0;
    for (axis in 0...3) {
      var d = Math.max(0,
        Math.max(lo(a, axis) - lo(b, axis) - size(b, axis), lo(b, axis) - lo(a, axis) - size(a, axis)));
      squared += d * d;
    }
    return Math.sqrt(squared);
  }
  public static function fromPlan(plan:CastingMoldPlan, limits:CastabilityLimits):AggregateReport {
    var scope = new Scope();
    defer scope.close();
    var source = scope.own(CastingMoldCad.source(plan));
    var obstacles = sourceObstacles(plan, scope);
    var body = scope.own(machinekit.component.PartRecordings
      .evaluate(b -> b.placeFrame(b.unionAll([for (prism in plan.document.input.envelope)
      machinekit.structural.CastingCavityCad.recordPrism(b, prism)]), plan.document.setup.sourceToMold)));
    var coverage:Array<materia.tooling.ToolingValidation> = [];
    var gaps = measure(plan.document.input.id, source, obstacles, limits, scope, body, coverage);
    var report = AggregateGate.evaluate(plan.document.input.id,
      materia.tooling.casting.CastingMoldPlanner.fingerprint(plan),
      limits,
      gaps,
      null,
      coverage);
    return report;
  }
  public static function sourceObstacles(plan:CastingMoldPlan, scope:Scope):Array<WallObstacle> {
    var obstacles:Array<WallObstacle> = [];
    for (cavity in materia.casting.CastingCavities.derive(plan.document.input.envelope, plan.document.input.features)) {
      var feature = plan.document.input.features.filter(feature -> feature.id == cavity.featureId)[0];
      var local = scope.own(machinekit.structural.CastingCavityCad.part(cavity));
      var world = scope.own(machinekit.assembly.PosedParts.moved(local, plan.document.setup.sourceToMold));
      var ids = [feature.id];
      if (feature.owner != null) ids.push(feature.owner);
      obstacles.push({
        ids: ids,
        insert: feature.kind == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess,
        featureIds: [feature.id],
        assemblyIds: (feature.kind == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess
          && feature.owner != null) ? [feature.owner] : [],
        tooling: feature.kind != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess,
        part: world,
        box: bounds(world)
      });
    }
    var anchorCache = new machinekit.assembly.PosedParts();
    defer anchorCache.close();
    for (anchor in CastingMoldCad.anchorComponents(plan)) {
      var world = scope.own(anchorCache.posed(anchor.part, anchor.pose));
      // Occupancy copy, exactly as ToolingSourceCasting/embeddedParts: the real
      // hardware keeps its machining metadata; resin exclusion has no threads.
      world.shape.setThreadedFaces([]);
      var features = plan.document.input.features.filter(feature -> feature.owner == anchor.insertId
        && feature.kind == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess);
      obstacles.push({
        ids: [anchor.id, anchor.insertId, anchor.anchorId],
        insert: true,
        featureIds: features.length == 0 ? [anchor.insertId] : [for (feature in features) feature.id],
        assemblyIds: [anchor.insertId],
        tooling: false,
        part: world,
        box: bounds(world)
      });
    }
    return obstacles;
  }
  static function transient(shape:cadkit.Shape):cadkit.Shape {
    var s = shape.withoutNames();
    s.key = null;
    s.gap = "wall-review";
    return s;
  }

  public static function measure(sourceId:String,
      source:Part,
      obstacles:Array<WallObstacle>,
      limits:CastabilityLimits,
      scope:Scope,
      ?body:Part,
      ?coverage:Array<materia.tooling.ToolingValidation>):Array<AggregateGap> {
    var maximum = AggregateGate.captureLimit(limits);
    var rows = new Map<String, AggregateGap>(), faces:Array<Model> = [], faceBoxes:Array<Box3> = [];
    var vertexKeys:Array<Map<String, Bool>> = [];
    var fastSource = scope.own(new Model(transient(source.shape)));
    var fastBody:Null<Model> = body == null ? null : scope.own(new Model(transient(body.shape)));
    var fastObstacles:Array<Model> = [for (o in obstacles) scope.own(new Model(transient(o.part.shape)))];
    for (index in 0...fastSource.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      var rawFace = fastSource.shape.subshape(CadKit.ShapeKind.Face, index);
      var face = scope.own(new Model(transient(rawFace)));
      rawFace.close();
      faces.push(face);
      faceBoxes.push(bounds(face));
      var keys = new Map<String, Bool>();
      for (vertexIndex in 0...face.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
        var vertex = face.shape.subshape(CadKit.ShapeKind.Vertex, vertexIndex);
        defer vertex.close();
        var point = vertex.position();
        keys.set(ToolingCodec.canonical([point.get_x(), point.get_y(), point.get_z()]), true);
      }
      vertexKeys.push(keys);
    }
    var faceObstacles:Array<Array<Int>> = [for (fi in 0...faces.length) [for (oi in 0...obstacles.length)
      if (separation(faceBoxes[fi], obstacles[oi].box) <= EPS) oi]];
    function ownershipFromCandidates(contact:Model,
        candidates:Null<Array<Int>>, point:Bool = false):AggregateBoundary {
      var box = bounds(contact), ids:Array<String> = [], insert = false;
      var features:Array<String> = [], steelFeatures:Array<String> = [], assemblies:Array<String> = [], tooling = false;
      var indices = candidates ?? [for (oi in 0...obstacles.length) oi];
      for (oi in indices) {
        var obstacle = obstacles[oi];
        if (separation(box, obstacle.box) > EPS) continue;
        var matches = false;
        if (point) {
          matches = contact.shape.distance(fastObstacles[oi].shape) <= EPS;
        }
        else {
          var common = new Model(contact.shape.common(fastObstacles[oi].shape)), area:Float;
          {
            defer common.close();
            area = common.shape.area();
          }
          matches = area > EPS;
        }
        if (!matches) continue;
        for (id in obstacle.ids) {
          if (!ids.contains(id)) ids.push(id);
        }
        insert = insert || obstacle.insert;
        for (id in obstacle.featureIds) {
          if (!features.contains(id)) features.push(id);
          if (obstacle.insert && !steelFeatures.contains(id)) steelFeatures.push(id);
        }
        for (id in obstacle.assemblyIds) {
          if (!assemblies.contains(id)) assemblies.push(id);
        }
        tooling = tooling || obstacle.tooling;
      }
      if (ids.length == 0) ids.push(sourceId);
      std.Comparison.sort(ids);
      if (insert && steelFeatures.length > 0) features = steelFeatures;
      if (features.length == 0) features.push(sourceId);
      std.Comparison.sort(features);
      std.Comparison.sort(assemblies);
      return {ids: ids, featureIds: features, assemblyIds: assemblies, insert: insert, tooling: tooling};
    }
    function ownership(contact:Model, point:Bool = false):AggregateBoundary
      return ownershipFromCandidates(contact, null, point);
    function add(a:AggregateBoundary,
        b:AggregateBoundary,
        distance:Float,
        region:Box3,
        method:String,
        witness:Null<{first:{x:Float, y:Float, z:Float}, second:{x:Float, y:Float, z:Float}}>,
        ?axis:materia.tooling.process.OrthogonalSections.SectionAxis,
        allowContact:Bool = false):Void {
      if (distance < 0 || (distance <= EPS && !allowContact) || distance >= maximum - EPS) return;
      var sourceIds = a.ids.copy();
      for (id in b.ids) {
        if (!sourceIds.contains(id)) sourceIds.push(id);
      }
      std.Comparison.sort(sourceIds);
      for (kind in AggregateGate.classes(a, b)) {
        for (featurePair in AggregateGate.pairs(a, b)) {
          var seed:AggregateGap = {
            id: "gap",
            kind: kind,
            first: a,
            second: b,
            featurePair: featurePair,
            sourceIds: sourceIds,
            measuredMm: distance,
            axis: axis,
            region: region,
            method: method,
            witness: witness
          };
          var seedDigest = ToolingCodec.digest(seed);
          var derivedId = materia.tooling.ToolingIds.derive("aggregate-gap-",
            seedDigest.slice(seedDigest.startIndex(), seedDigest.utf8Bytes().textIndex(24)));
          var row:AggregateGap = {
            id: derivedId,
            kind: seed.kind,
            first: seed.first,
            second: seed.second,
            featurePair: seed.featurePair,
            sourceIds: seed.sourceIds,
            measuredMm: seed.measuredMm,
            axis: seed.axis,
            region: seed.region,
            method: seed.method,
            witness: seed.witness
          };
          rows.set(derivedId, row);
        }
      }
    }
    // Boolean distributivity: Q \ (body \ obstacles) equals
    // (Q \ body) union (Q intersect each obstacle). Query only overlapping
    // obstacle bounds; the exact primitives remain authoritative.
    function outsideParts(query:Model, local:Scope):Array<Model> {
      var b = fastBody;
      if (b == null) return [local.own(new Model(query.shape.cut(fastSource.shape)))];
      var result = [local.own(new Model(query.shape.cut(b.shape)))], box = bounds(query);
      for (oi in 0...obstacles.length) {
        if (separation(box,
          obstacles[oi].box) <= EPS) {
          result.push(local.own(new Model(query.shape.common(fastObstacles[oi].shape))));
        }
      }
      return result;
    }
    function missingVolume(query:Model, local:Scope):Bool {
      for (part in outsideParts(query, local)) {
        if (part.shape.volume() > EPS) return true;
      }
      return false;
    }
    // A body without a cavity still has a minimum wall (e.g. a 20 mm slab).
    function materialSpan(lower:WallPlane, upper:WallPlane):Bool {
      if (lower.axis != upper.axis) return true;
      var delta = upper.coordinate - lower.coordinate;
      if (delta <= EPS || delta >= maximum - EPS) return true;
      for (axis in 0...3) {
        if (axis != lower.axis && overlap(lower.box, upper.box, axis) <= EPS) return true;
      }
      var local = new Scope();
      try {
        var moved = local.own(new Model(upper.face.shape.translate(vector(lower.axis, -delta).native())));
        var patch = local.own(new Model(lower.face.shape.common(moved.shape)));
        if (patch.shape.area() > EPS) {
          var prism = local.own(new Part(patch.shape.extrude(vector(lower.axis, delta).native())));
          for (missing in outsideParts(prism, local)) {
            if (missing.shape.volume() > EPS) {
              // Remove the entire exact shadow of this intervening void.
              var swept:Part;
              try swept = local.own(SweptRemoval.sweep(local.own(new Part(missing.shape.cloneShape())),
                vector(lower.axis, -2 * delta))) catch (error:Exception) {
                  if (!'$error'.contains("Unsupported removal boundary surface")) throw error;
                  var owner = ownership(missing), region = bounds(prism);
                  var digest = ToolingCodec.digest({
                    source: sourceId,
                    owners: owner.ids,
                    region: region
                  });
                  var id = digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24));
                  var check = materia.tooling.process.FillAnalysis.check("process.castability.aggregate-coverage." + id,
                    owner.ids,
                    materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
                    "Exact opposing-plane gap coverage is unavailable across this lofted boundary: "
                    + ToolingCodec.canonical(region) + ". " + '$error'
                    + ". Exact closest-segment checks continue; no bound or sampled replacement is credited.",
                    []);
                  var coverageList = coverage;
                  if (coverageList == null) throw check.message;
                  if (!coverageList.any(row -> row.rule == check.rule)) coverageList.push(check);
                  local.close();
                  return false;
                }
              var shadow = local.own(new Model(patch.shape.common(swept.shape)));
              patch = local.own(new Model(patch.shape.cut(shadow.shape)));
            }
          }
          if (patch.shape.area() > EPS) {
            prism = local.own(new Part(patch.shape.extrude(vector(lower.axis,
              delta).native())));
          }
          if (patch.shape.area() > EPS) {
            if (missingVolume(prism, local)) throw "Aggregate wall shadow differs from source: " + sourceId;
            var upperPatch = local.own(new Model(patch.shape.translate(vector(lower.axis, delta).native())));
            var mask:Null<Model> = null;
            for (oi in 0...obstacles.length) {
              if (obstacles[oi].insert) {
                for (end in [patch, upperPatch]) {
                  if (separation(bounds(end), obstacles[oi].box) > EPS) continue;
                  var contact = local.own(new Model(end.shape.common(fastObstacles[oi].shape)));
                  if (contact.shape.area() <= EPS) continue;
                  if (end == upperPatch) {
                    contact = local.own(new Model(contact.shape.translate(vector(lower.axis,
                      -delta).native())));
                  }
                  mask = mask == null ? contact : local.own(new Model(mask.shape.fuse(contact.shape)));
                }
              }
            }
            var pieces:Array<Model> = mask == null ? [patch] : [
              local.own(new Model(patch.shape.cut(mask.shape))),
              local.own(new Model(patch.shape.common(mask.shape)))
            ];
            for (piece in pieces) {
              if (piece.shape.area() > EPS) {
                var top = local.own(new Model(piece.shape.translate(vector(lower.axis, delta).native())));
                var volume = local.own(new Part(piece.shape.extrude(vector(lower.axis, delta).native())));
                add(ownership(piece),
                  ownership(top),
                  delta,
                  bounds(volume),
                  "Exact opposing-plane material prism; intervening void shadows subtracted",
                  null,
                  [
                    materia.tooling.process.OrthogonalSections.SectionAxis.X,
                    materia.tooling.process.OrthogonalSections.SectionAxis.Y,
                    materia.tooling.process.OrthogonalSections.SectionAxis.Z
                  ][lower.axis]);
              }
            }
          }
        }
        local.close();
        return true;
      } catch (error:Exception) {
        local.close();
        throw error;
      }
    }
    // Touching separate steel assemblies still have zero clear spacing. Their
    // shared interface disappears from the resin BREP, so certify contact from
    // the actual solids clipped to the source envelope, not a fictitious ray.
    if (body != null) {
      for (left in 0...obstacles.length) {
        for (right in left + 1...obstacles.length) {
          var a = obstacles[left], b = obstacles[right];
          if (!a.insert || !b.insert || a.assemblyIds.any(id -> b.assemblyIds.contains(id))
            || separation(a.box,
            b.box) > EPS) {
            continue;
          }
          if (a.part.shape.distance(b.part.shape) > EPS) continue;
          var local = new Scope();
          defer local.close();
          for (faceIndex in 0...a.part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
            var face = local.own(new Model(a.part.shape.subshape(CadKit.ShapeKind.Face, faceIndex)));
            var shared = local.own(new Model(face.shape.common(b.part.shape)));
            var contact = local.own(new Model(shared.shape.common(body.shape)));
            if (contact.shape.subshapeCount(CadKit.ShapeKind.Vertex)
              + contact.shape.subshapeCount(CadKit.ShapeKind.Edge)
              + contact.shape.subshapeCount(CadKit.ShapeKind.Face) > 0) {
              add({
                ids: a.ids,
                featureIds: a.featureIds,
                assemblyIds: a.assemblyIds,
                insert: true,
                tooling: false
              },
                {ids: b.ids, featureIds: b.featureIds, assemblyIds: b.assemblyIds, insert: true, tooling: false},
                0,
                bounds(contact),
                "Exact contact between separate steel assemblies inside the casting envelope",
                null,
                null,
                true);
            }
          }
        }
      }
    }
    var planeByIndex = new Map<Int, WallPlane>();
    for (index in 0...faces.length) {
      var face = faces[index];
      if (face.shape.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      var n = face.shape.faceNormal(),
        c = face.shape.center(),
        normal = [n.get_x(), n.get_y(), n.get_z()],
        coordinate = [
          c.get_x(),
          c.get_y(),
          c.get_z()
        ];
      for (axis in 0...3) {
        if (Math.abs(Math.abs(normal[axis]) - 1) < 1e-9) {
          planeByIndex.set(index,
            {face: face, box: faceBoxes[index], axis: axis, coordinate: coordinate[axis], normal: normal[axis]});
        }
      }
    }
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_AGGREGATE_PROGRESS") #end) == "1")
      println("Aggregate faces: " + faces.length);
    var witnessPairs:Array<Int> = [];
    for (left in 0...faces.length) {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_AGGREGATE_PROGRESS") #end)
        == "1" && left % 100
        == 0) {
        println("Aggregate face " + left + "/" + faces.length + "; gaps " + [for (_ in rows) 1].length);
      }
      for (right in left + 1...faces.length) {
        if (separation(faceBoxes[left], faceBoxes[right]) >= maximum - EPS) continue;
        // Coincident endpoints prove zero face distance. Such pairs never enter
        // the positive-gap query; avoid invoking the general extrema solver.
        var touching = false;
        for (key in vertexKeys[left].keys()) {
          if (vertexKeys[right].exists(key)) {
            touching = true;
            break;
          }
        }
        if (touching) continue;
        var a = planeByIndex.get(left), b = planeByIndex.get(right);
        if (a != null && b != null && a.axis == b.axis && a.normal * b.normal < 0) {
          var lower = a.normal < 0 ? a : b, upper = a.normal < 0 ? b : a;
          var overlaps = true;
          for (axis in 0...3) {
            if (axis != a.axis && overlap(a.box, b.box, axis) <= EPS) overlaps = false;
          }
          if (overlaps && materialSpan(lower, upper)) continue;
        }
        witnessPairs.push(left);
        witnessPairs.push(right);
      }
    }
    if (witnessPairs.length > 0) {
      var faceShapes = [for (f in faces) f.shape];
      var obsShapes = fastBody == null ? [] : [for (o in fastObstacles) o.shape];
      var containerShape = fastBody?.shape ?? fastSource.shape;
      var raw = cadkit.Shape.wallWitnessPairs(faceShapes, witnessPairs, containerShape, obsShapes, maximum, EPS);
      var recordCount = raw.length >> 6;
      for (rec in 0...recordCount) {
        var off = rec * 64;
        var left = raw.getInt32(off);
        var right = raw.getInt32(off + 4);
        var distance = raw.getDouble(off + 8);
        var x1 = raw.getDouble(off + 16), y1 = raw.getDouble(off + 24), z1 = raw.getDouble(off + 32);
        var x2 = raw.getDouble(off + 40), y2 = raw.getDouble(off + 48), z2 = raw.getDouble(off + 56);
        var local = new Scope();
        defer local.close();
        var start = new Vector(x1, y1, z1), end = new Vector(x2, y2, z2);
        var segment = local.own(cadkit.modeling.Curve.line(start, end));
        var firstVertex = local.own(new Model(segment.shape.subshape(CadKit.ShapeKind.Vertex, 0)));
        var secondVertex = local.own(new Model(segment.shape.subshape(CadKit.ShapeKind.Vertex, 1)));
        add(ownershipFromCandidates(firstVertex, faceObstacles[left], true),
          ownershipFromCandidates(secondVertex, faceObstacles[right], true),
          distance,
          bounds(segment),
          "Exact closest segment inside resin",
          {first: {x: x1, y: y1, z: z1}, second: {x: x2, y: y2, z: z2}});
      }
    }
    var result = [for (row in rows) row];
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }
}
