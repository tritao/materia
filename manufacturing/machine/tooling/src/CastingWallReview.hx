package materia.machine.tooling;

import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Vector;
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
    final b = part.shape.bounds();
    final a = b.get_min();
    final c = b.get_max();
    return {
      x: a.get_x(),
      y: a.get_y(),
      z: a.get_z(),
      width: c.get_x() - a.get_x(),
      depth: c.get_y() - a.get_y(),
      height: c.get_z() - a.get_z()
    };
  }
  static function lo(b:Box3, axis:Int):Float return if (axis == 0) b.x else if (axis == 1) b.y else b.z;
  static function size(b:Box3, axis:Int):Float return if (axis == 0) b.width else if (axis == 1) b.depth else b.height;
  static function overlap(a:Box3, b:Box3, axis:Int):Float return Math.min(lo(a, axis) + size(a, axis),
    lo(b, axis) + size(b, axis)) - Math.max(lo(a, axis),
    lo(b, axis));
  static function vector(axis:Int, value:Float):Vector return Vector(axis == 0 ? value : 0,
    axis == 1 ? value : 0,
    axis == 2 ? value : 0);
  static function separation(a:Box3, b:Box3):Float {
    var squared = 0.0;
    for (axis in 0...3) {
      final d = Math.max(0,
        Math.max(lo(a, axis) - lo(b, axis) - size(b, axis), lo(b, axis) - lo(a, axis) - size(a, axis)));
      squared += d * d;
    }
    return Math.sqrt(squared);
  }
  public static function fromPlan(plan:CastingMoldPlan, limits:CastabilityLimits):AggregateReport {
    final scope = Scope();
    defer scope.close();
    final source = scope.own(CastingMoldCad.source(plan));
    final obstacles = sourceObstacles(plan, scope);
    final body = scope.own(materia.machine.component.PartRecordings
      .evaluate(b -> b.placeFrame(b.unionAll([for (prism in plan.document.input.envelope)
      materia.machine.structural.CastingCavityCad.recordPrism(b, prism)]), plan.document.setup.sourceToMold)));
    final coverage:Array<materia.tooling.ToolingValidation> = [];
    final gaps = measure(plan.document.input.id, source, obstacles, limits, scope, body, coverage);
    final report = AggregateGate.evaluate(plan.document.input.id,
      materia.tooling.casting.CastingMoldPlanner.fingerprint(plan),
      limits,
      gaps,
      null,
      coverage);
    return report;
  }
  public static function sourceObstacles(plan:CastingMoldPlan, scope:Scope):Array<WallObstacle> {
    final obstacles:Array<WallObstacle> = [];
    for (cavity in materia.casting.CastingCavities.derive(plan.document.input.envelope, plan.document.input.features)) {
      final feature = plan.document.input.features.filter(feature -> feature.id == cavity.featureId)[0];
      final local = scope.own(materia.machine.structural.CastingCavityCad.part(cavity));
      final world = scope.own(materia.machine.assembly.PosedParts.moved(local, plan.document.setup.sourceToMold));
      final ids = [feature.id];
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
    final anchorCache = materia.machine.assembly.PosedParts();
    defer anchorCache.close();
    for (anchor in CastingMoldCad.anchorComponents(plan)) {
      final world = scope.own(anchorCache.posed(anchor.part, anchor.pose));
      // Occupancy copy, exactly as ToolingSourceCasting/embeddedParts: the real
      // hardware keeps its machining metadata; resin exclusion has no threads.
      world.shape.setThreadedFaces([]);
      final features = plan.document.input.features.filter(feature -> feature.owner == anchor.insertId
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
  static function transient(shape:materia.cad.Shape):materia.cad.Shape {
    final s = GeometryNamingPolicy.applyToShape(shape.cloneShape(), DisplayOnly);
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
    final maximum = AggregateGate.captureLimit(limits);
    final rows = Map<String, AggregateGap>();
    final faces:Array<Model> = [];
    final faceBoxes:Array<Box3> = [];
    final vertexKeys:Array<Map<String, Bool>> = [];
    final fastSource = scope.own(Model(transient(source.shape)));
    final fastBody:Null<Model> = body == null ? null : scope.own(Model(transient(body.shape)));
    final fastObstacles:Array<Model> = [for (o in obstacles) scope.own(Model(transient(o.part.shape)))];
    for (index in 0...fastSource.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final rawFace = fastSource.shape.subshape(CadKit.ShapeKind.Face, index);
      final face = scope.own(Model(transient(rawFace)));
      rawFace.close();
      faces.push(face);
      faceBoxes.push(bounds(face));
      final keys = Map<String, Bool>();
      for (vertexIndex in 0...face.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
        final vertex = face.shape.subshape(CadKit.ShapeKind.Vertex, vertexIndex);
        defer vertex.close();
        final point = vertex.position();
        keys.set(ToolingCodec.canonical([point.get_x(), point.get_y(), point.get_z()]), true);
      }
      vertexKeys.push(keys);
    }
    final faceObstacles:Array<Array<Int>> = [for (fi in 0...faces.length) [for (oi in 0...obstacles.length)
      if (separation(faceBoxes[fi], obstacles[oi].box) <= EPS) oi]];
    function ownershipFromCandidates(contact:Model,
        candidates:Null<Array<Int>>, point:Bool = false):AggregateBoundary {
      final box = bounds(contact);
      final ids:Array<String> = [];
      var insert = false;
      var features:Array<String> = [];
      final steelFeatures:Array<String> = [];
      final assemblies:Array<String> = [];
      var tooling = false;
      final indices = candidates ?? [for (oi in 0...obstacles.length) oi];
      for (oi in indices) {
        final obstacle = obstacles[oi];
        if (separation(box, obstacle.box) > EPS) continue;
        var matches = false;
        if (point) {
          matches = contact.shape.distance(fastObstacles[oi].shape) <= EPS;
        }
        else {
          final common = Model(contact.shape.common(fastObstacles[oi].shape));
          var area:Float;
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
      final sourceIds = a.ids.copy();
      for (id in b.ids) {
        if (!sourceIds.contains(id)) sourceIds.push(id);
      }
      std.Comparison.sort(sourceIds);
      for (kind in AggregateGate.classes(a, b)) {
        for (featurePair in AggregateGate.pairs(a, b)) {
          final seed:AggregateGap = {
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
          final seedDigest = ToolingCodec.digest(seed);
          final derivedId = materia.tooling.ToolingIds.derive("aggregate-gap-",
            seedDigest.slice(seedDigest.startIndex(), seedDigest.utf8Bytes().textIndex(24)));
          final row:AggregateGap = {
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
      final b = fastBody;
      if (b == null) return [local.own(Model(query.shape.cut(fastSource.shape)))];
      final result = [local.own(Model(query.shape.cut(b.shape)))];
      final box = bounds(query);
      for (oi in 0...obstacles.length) {
        if (separation(box,
          obstacles[oi].box) <= EPS) {
          result.push(local.own(Model(query.shape.common(fastObstacles[oi].shape))));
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
      final delta = upper.coordinate - lower.coordinate;
      if (delta <= EPS || delta >= maximum - EPS) return true;
      for (axis in 0...3) {
        if (axis != lower.axis && overlap(lower.box, upper.box, axis) <= EPS) return true;
      }
      final local = Scope();
      try {
        final moved = local.own(Model(upper.face.shape.translate(vector(lower.axis, -delta).native())));
        var patch = local.own(Model(lower.face.shape.common(moved.shape)));
        if (patch.shape.area() > EPS) {
          var prism = local.own(Part(patch.shape.extrude(vector(lower.axis, delta).native())));
          for (missing in outsideParts(prism, local)) {
            if (missing.shape.volume() > EPS) {
              // Remove the entire exact shadow of this intervening void.
              var swept:Part;
              try swept = local.own(SweptRemoval.sweep(local.own(Part(missing.shape.cloneShape())),
                vector(lower.axis, -2 * delta))) catch (error:Exception) {
                  if (!'$error'.contains("Unsupported removal boundary surface")) throw error;
                  final owner = ownership(missing);
                  final region = bounds(prism);
                  final digest = ToolingCodec.digest({
                    source: sourceId,
                    owners: owner.ids,
                    region: region
                  });
                  final id = digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24));
                  final check =
                    materia.tooling.process.FillAnalysis.check("process.castability.aggregate-coverage." + id,
                    owner.ids,
                    materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
                    "Exact opposing-plane gap coverage is unavailable across this lofted boundary: "
                    + ToolingCodec.canonical(region) + ". " + '$error'
                    + ". Exact closest-segment checks continue; no bound or sampled replacement is credited.",
                    []);
                  final coverageList = coverage;
                  if (coverageList == null) throw check.message;
                  if (!coverageList.any(row -> row.rule == check.rule)) coverageList.push(check);
                  local.close();
                  return false;
                }
              final shadow = local.own(Model(patch.shape.common(swept.shape)));
              patch = local.own(Model(patch.shape.cut(shadow.shape)));
            }
          }
          if (patch.shape.area() > EPS) {
            prism = local.own(Part(patch.shape.extrude(vector(lower.axis,
              delta).native())));
          }
          if (patch.shape.area() > EPS) {
            if (missingVolume(prism, local)) throw "Aggregate wall shadow differs from source: " + sourceId;
            final upperPatch = local.own(Model(patch.shape.translate(vector(lower.axis, delta).native())));
            var mask:Null<Model> = null;
            for (oi in 0...obstacles.length) {
              if (obstacles[oi].insert) {
                for (end in [patch, upperPatch]) {
                  if (separation(bounds(end), obstacles[oi].box) > EPS) continue;
                  var contact = local.own(Model(end.shape.common(fastObstacles[oi].shape)));
                  if (contact.shape.area() <= EPS) continue;
                  if (end == upperPatch) {
                    contact = local.own(Model(contact.shape.translate(vector(lower.axis,
                      -delta).native())));
                  }
                  mask = mask == null ? contact : local.own(Model(mask.shape.fuse(contact.shape)));
                }
              }
            }
            final pieces:Array<Model> = mask == null ? [patch] : [
              local.own(Model(patch.shape.cut(mask.shape))),
              local.own(Model(patch.shape.common(mask.shape)))
            ];
            for (piece in pieces) {
              if (piece.shape.area() > EPS) {
                final top = local.own(Model(piece.shape.translate(vector(lower.axis, delta).native())));
                final volume = local.own(Part(piece.shape.extrude(vector(lower.axis, delta).native())));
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
          final a = obstacles[left];
          final b = obstacles[right];
          if (!a.insert || !b.insert || a.assemblyIds.any(id -> b.assemblyIds.contains(id))
            || separation(a.box,
            b.box) > EPS) {
            continue;
          }
          if (a.part.shape.distance(b.part.shape) > EPS) continue;
          final local = Scope();
          defer local.close();
          for (faceIndex in 0...a.part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
            final face = local.own(Model(a.part.shape.subshape(CadKit.ShapeKind.Face, faceIndex)));
            final shared = local.own(Model(face.shape.common(b.part.shape)));
            final contact = local.own(Model(shared.shape.common(body.shape)));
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
    final planeByIndex = Map<Int, WallPlane>();
    for (index in 0...faces.length) {
      final face = faces[index];
      if (face.shape.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final n = face.shape.faceNormal();
      final c = face.shape.center();
      final normal = [n.get_x(), n.get_y(), n.get_z()];
      final coordinate = [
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
    final witnessPairs:Array<Int> = [];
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
        final a = planeByIndex.get(left);
        final b = planeByIndex.get(right);
        if (a != null && b != null && a.axis == b.axis && a.normal * b.normal < 0) {
          final lower = a.normal < 0 ? a : b;
          final upper = a.normal < 0 ? b : a;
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
      final faceShapes = [for (f in faces) f.shape];
      final obsShapes = fastBody == null ? [] : [for (o in fastObstacles) o.shape];
      final containerShape = fastBody?.shape ?? fastSource.shape;
      final raw = materia.cad.Shape.wallWitnessPairs(faceShapes, witnessPairs, containerShape, obsShapes, maximum, EPS);
      final recordCount = raw.length >> 6;
      for (rec in 0...recordCount) {
        final off = rec * 64;
        final left = raw.getInt32(off);
        final right = raw.getInt32(off + 4);
        final distance = raw.getDouble(off + 8);
        final x1 = raw.getDouble(off + 16);
        final y1 = raw.getDouble(off + 24);
        final z1 = raw.getDouble(off + 32);
        final x2 = raw.getDouble(off + 40);
        final y2 = raw.getDouble(off + 48);
        final z2 = raw.getDouble(off + 56);
        final local = Scope();
        defer local.close();
        final start = Vector(x1, y1, z1);
        final end = Vector(x2, y2, z2);
        final segment = local.own(materia.cad.modeling.Curve.line(start, end));
        final firstVertex = local.own(Model(segment.shape.subshape(CadKit.ShapeKind.Vertex, 0)));
        final secondVertex = local.own(Model(segment.shape.subshape(CadKit.ShapeKind.Vertex, 1)));
        add(ownershipFromCandidates(firstVertex, faceObstacles[left], true),
          ownershipFromCandidates(secondVertex, faceObstacles[right], true),
          distance,
          bounds(segment),
          "Exact closest segment inside resin",
          {first: {x: x1, y: y1, z: z1}, second: {x: x2, y: y2, z: z2}});
      }
    }
    final result = [for (row in rows) row];
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }
}
