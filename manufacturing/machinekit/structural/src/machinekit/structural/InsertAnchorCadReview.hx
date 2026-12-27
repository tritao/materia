package machinekit.structural;

import cadkit.modeling.Part;
import machinekit.structural.InsertAnchorGeometry.InsertAnchorScreenDefect;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertAnchorage.AnchorEdge;
import materia.casting.InsertAnchorage.AnchorFace;

/** Native CAD clearance, embedment, and boundary helpers for `InsertAnchorGeometry`. */
@:allow(machinekit.structural.InsertAnchorGeometry)
@:allow(machinekit.structural.InsertAnchorPatternSolver)
class InsertAnchorCadReview {
  static function checkSourceClearance(candidate:machinekit.structural.MineralFoundation.CastInsertPlacement,
      neighbours:SourceSteel,
      resin:Part,
      dimensions:Array<Float>,
      minimumClearance:Float):Void {
    final others = neighbours.rows;
    // Source sheet/plate frames are signed axis permutations. Their
    // box-to-box distance is exact, so reject insufficient source lands before
    // constructing native solids. Catalogue/socket geometry keeps the native path.
    function aligned(pose:materia.assembly.AssemblyRecord.AssemblyFrame):Bool {
      for (axis in [[1.0, 0, 0], [0.0, 1, 0], [0.0, 0, 1]]) {
        final v = F.transformVector(pose, axis[0], axis[1], axis[2]);
        for (value in [v.x, v.y, v.z]) {
          if (Math.abs(value) > 1e-9 && Math.abs(Math.abs(value) - 1) > 1e-9) return false;
        }
      }
      return true;
    }
    final ownGeometry:materia.casting.CastingFeature.CastingGeometry = {
      solid: Insert(candidate.part.bodySpec()),
      pose: candidate.pose
    };
    if (aligned(candidate.pose)) {
      for (other in others) {
        final geometry:materia.casting.CastingFeature.CastingGeometry = {
          solid: Insert(other.part.bodySpec()),
          pose: other.pose
        };
        if (!materia.casting.CastingFeature.CastingGeometrySolids.isBox(geometry.solid) || !aligned(other.pose))
          continue;
        final a = materia.casting.CastingRegionBounds.box(Placed(ownGeometry));
        final b = materia.casting.CastingRegionBounds.box(Placed(geometry));
        if (a == null || b == null) throw "Missing exact source plate bounds";
        final dx = Math.max(0, Math.max(a.x - b.x - b.width, b.x - a.x - a.width));
        final dy = Math.max(0, Math.max(a.y - b.y - b.depth, b.y - a.y - a.depth));
        final dz = Math.max(0, Math.max(a.z - b.z - b.height, b.z - a.z - a.height));
        if (Math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-7
          < minimumClearance) {
          throw "Lifting blank lacks casting cover to source insert: "
            + candidate.id + " / " + other.id;
        }
      }
    }
    final owned:Array<Part> = [];
    @:borrowed function own(part:Part):Part {
      owned.push(part);
      return part;
    }
    defer {
      for (part in owned) part.close();
    }
    final steel =
      own(machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(machinekit.structural.InsertBodies.record(b,
      candidate.part.bodySpec()), candidate.pose)));
    final envelope = materia.casting.CastingEnvelope.build(dimensions[0], dimensions[1], dimensions[2]);
    final feature:materia.casting.CastingFeature = {
      id: "lifting-candidate",
      kind: InsertRecess,
      geometry: ownGeometry,
      openings: candidate.openings,
      draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
      cornerRadius: 0,
      owner: candidate.id,
      adjustable: []
    };
    final cavity = materia.casting.CastingCavities.derive(envelope, [feature])[0];
    final embedded = own(machinekit.structural.CastingCavityCad.part(cavity));
    final missing = own(embedded.subtract(resin));
    if (missing.volume() > 1e-6) throw "Lifting blank meets a source cavity: " + candidate.id;
    final faces = planarBoundary(steel);
    for (other in others) {
      final spec = other.part.insertSpec();
      if (spec.anchorage is Bolted(_, anchors)) {
        for (anchor in anchors) {
          final hole = spec.holes.filter(hole -> hole.id == anchor.holeId)[0];
          final frame = F.compose(other.pose,
            materia.casting.InsertAnchorage.InsertAnchorageCodec.bearingFrame(hole, anchor));
          final screw = anchor.screw;
          final axis = F.transformVector(frame, 0, 0, 1);
          final origin = F.transformPoint(frame, 0, 0, 0);
          final flange = F.transformPoint(frame,
            0,
            0,
            -screw.flangeThicknessMm);
          var distance = materia.casting.InsertAnchorage.InsertAnchorScreen.inside(origin,
            faces) ? 0.0 : Math.POSITIVE_INFINITY;
          for (face in faces) {
            distance = Math.min(distance,
              materia.casting.InsertAnchorage.InsertAnchorScreen.cylinderFace(origin,
              axis,
              screw.thread.majorDiameter / 2,
              screw.lengthMm,
              face));
            distance = Math.min(distance,
              materia.casting.InsertAnchorage.InsertAnchorScreen.cylinderFace(flange,
              axis,
              screw.flangeDiameterMm / 2,
              screw.flangeThicknessMm,
              face));
            distance = Math.min(distance,
              materia.casting.InsertAnchorage.InsertAnchorScreen.hexFace(frame,
              screw.headAcrossFlatsMm,
              -screw.headHeightMm,
              -screw.flangeThicknessMm,
              face));
          }
          if (distance + 1e-7 < minimumClearance) {
            throw "Lifting blank lacks casting cover to source anchor: "
              + candidate.id + " / " + other.id + "/" + anchor.id;
          }
        }
      }
    }
    final steelBounds = machinekit.assembly.PosedParts.boxOf(steel);
    // Confirm the screened choice with the complete neighbouring steel,
    // including the actual anchor hardware, once all analytic checks pass.
    for (index in 0...others.length) {
      final other = others[index];
      final spec = other.part.insertSpec();
      // Bounds include the complete placed blank and its anchor hardware.
      // Axis separation beyond the requirement proves both nonintersection
      // and sufficient distance, even for a remote catalogue spline tail.
      if (machinekit.assembly.PosedParts.apart(steelBounds, neighbours.box(index), minimumClearance)) continue;
      final placed = neighbours.solid(index);
      final common = own(steel.intersect(placed));
      if (common.volume() > 1e-6 || steel.distance(placed) + 1e-7 < minimumClearance) {
        if (materia.casting.CastingFeature.CastingGeometrySolids
          .isBox(materia.casting.CastingFeature.CastingGeometrySolid.Insert(spec.body))
          && aligned(other.pose)) {
          throw InsertAnchorScreenDefect("Lifting clearance screen disagrees with native steel/anchor geometry: "
            + candidate.id + " / " + other.id);
        }
        throw "Lifting blank lacks casting cover to source insert: " + candidate.id + " / " + other.id;
      }
    }
  }

  static function axialEmbedment(point:{x:Float, y:Float, z:Float},
      direction:{x:Float, y:Float, z:Float},
      bulk:Part):Float {
    final bounds = bulk.shape.bounds(), lo = bounds.get_min(), hi = bounds.get_max();
    final dx = hi.get_x() - lo.get_x(), dy = hi.get_y() - lo.get_y(), dz = hi.get_z() - lo.get_z();
    final length = 2 * Math.sqrt(dx * dx + dy * dy + dz * dz);
    final ray = cadkit.modeling.Curve.line(cadkit.modeling.Vector(point.x, point.y, point.z),
      cadkit.modeling.Vector(point.x + direction.x * length,
      point.y + direction.y * length,
      point.z + direction.z * length));
    var depth = Math.POSITIVE_INFINITY;
    var intersection:Null<cadkit.Shape> = null;
    try {
      intersection = bulk.shape.common(ray.shape);
      for (vertex in intersection.vertices().all()) {
        final p = vertex.position();
        final distance = (p.get_x()
          - point.x) * direction.x + (p.get_y() - point.y) * direction.y + (p.get_z() - point.z) * direction.z;
        vertex.close();
        // The ray starts inside the qualified bulk. Its own start vertex
        // is not a boundary event; the first other interval end is.
        if (distance > 1e-7) depth = Math.min(depth, distance);
      }
    } catch (error:Exception) {
      intersection?.close();
      ray.close();
      throw error;
    }
    intersection.close();
    ray.close();
    if (!Math.isFinite(depth)) throw "Anchor axial embedment has no exposed casting boundary";
    return depth;
  }

  static function planarBoundary(body:Part):Array<AnchorFace> {
    final result:Array<AnchorFace> = [];
    for (i in 0...body.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = body.shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind()
        != CadKit.SurfaceKind.Plane) {
        throw "Anchor analytic screen requires a declared planar source boundary";
      }
      final n = face.faceNormal();
      final edges:Array<AnchorEdge> = [];
      for (j in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = face.subshape(CadKit.ShapeKind.Edge, j);
        defer edge.close();
        if (edge.curveKind()
          != CadKit.CurveKind.Line) {
          throw "Anchor analytic screen requires exact straight boundary edges";
        }
        final a = edge.positionAt(0);
        final b = edge.positionAt(1);
        edges.push({a: {x: a.get_x(), y: a.get_y(), z: a.get_z()}, b: {x: b.get_x(), y: b.get_y(), z: b.get_z()}});
      }
      if (edges.length < 3) throw "Anchor source face has no finite planar trim";
      result.push({normal: {x: n.get_x(), y: n.get_y(), z: n.get_z()}, edges: edges});
    }
    return result;
  }
}
