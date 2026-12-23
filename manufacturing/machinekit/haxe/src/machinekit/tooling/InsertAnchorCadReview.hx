package machinekit.tooling;

import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;
import machinekit.structural.CastingCavityCad;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorComponentKind;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorScreenDefect;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertAnchorage.AnchorEdge;
import materia.casting.InsertAnchorage.AnchorFace;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingToolingInput;

/** Native CAD clearance, mold interference, cover/embedment, and boundary helpers for `InsertAnchorGeometry`. */
@:allow(machinekit.tooling.InsertAnchorGeometry)
@:allow(machinekit.tooling.InsertAnchorPatternSolver)
class InsertAnchorCadReview {
  static function checkSourceClearance(candidate:machinekit.structural.MineralFoundation.CastInsertPlacement,
      neighbours:SourceSteel,
      resin:cadkit.modeling.Part,
      dimensions:Array<Float>,
      minimumClearance:Float):Void {
    var others = neighbours.rows;
    // Source sheet/plate frames are signed axis permutations. Their
    // box-to-box distance is exact, so reject insufficient source lands before
    // constructing native solids. Catalogue/socket geometry keeps the native path.
    function aligned(pose:materia.assembly.AssemblyRecord.AssemblyFrame):Bool {
      for (axis in [[1.0, 0, 0], [0.0, 1, 0], [0.0, 0, 1]]) {
        var v = F.transformVector(pose, axis[0], axis[1], axis[2]);
        for (value in [v.x, v.y, v.z]) if (Math.abs(value) > 1e-9 && Math.abs(Math.abs(value) - 1) > 1e-9) return false;
      }
      return true;
    }
    var ownGeometry:materia.casting.CastingFeature.CastingGeometry = {
      solid: Insert(candidate.part.bodySpec()),
      pose: candidate.pose
    };
    if (aligned(candidate.pose)) for (other in others) {
      var geometry:materia.casting.CastingFeature.CastingGeometry = {
        solid: Insert(other.part.bodySpec()),
        pose: other.pose
      };
      if (!materia.casting.CastingFeature.CastingGeometrySolids.isBox(geometry.solid) || !aligned(other.pose)) continue;
      var a = materia.casting.CastingRegionBounds.box(Placed(ownGeometry));
      var b = materia.casting.CastingRegionBounds.box(Placed(geometry));
      if (a == null || b == null) throw "Missing exact source plate bounds";
      var dx = Math.max(0, Math.max(a.x - b.x - b.width, b.x - a.x - a.width));
      var dy = Math.max(0, Math.max(a.y - b.y - b.depth, b.y - a.y - a.depth));
      var dz = Math.max(0, Math.max(a.z - b.z - b.height, b.z - a.z - a.height));
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-7
        < minimumClearance) throw "Lifting blank lacks casting cover to source insert: "
        + candidate.id + " / " + other.id;
    }
    var owned:Array<cadkit.modeling.Part> = [];
    function own(part:cadkit.modeling.Part):cadkit.modeling.Part {
      owned.push(part);
      return part;
    }
    defer {
      for (part in owned) part.close();
    }
    var local = own(machinekit.structural.InsertBodies.part(candidate.part.bodySpec()));
    var steel = own(machinekit.assembly.PosedParts.moved(local, candidate.pose));
    var envelope = materia.casting.CastingEnvelope.build(dimensions[0], dimensions[1], dimensions[2]);
    var feature:materia.casting.CastingFeature = {
      id: "lifting-candidate",
      kind: InsertRecess,
      geometry: ownGeometry,
      openings: candidate.openings,
      draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
      cornerRadius: 0,
      owner: candidate.id,
      adjustable: []
    };
    var cavity = materia.casting.CastingCavities.derive(envelope, [feature])[0];
    @:borrowed var embedded = own(machinekit.structural.CastingCavityCad.part(cavity));
    @:borrowed var missing = own(embedded.subtract(resin));
    if (missing.volume() > 1e-6) throw "Lifting blank meets a source cavity: " + candidate.id;
    var faces = planarBoundary(steel);
    for (other in others) {
      var spec = other.part.insertSpec();
      switch spec.anchorage {
        case Bolted(_, anchors):
          for (anchor in anchors) {
            var hole = spec.holes.filter(hole -> hole.id == anchor.holeId)[0];
            var frame = F.compose(other.pose,
              materia.casting.InsertAnchorage.InsertAnchorageCodec.bearingFrame(hole, anchor));
            var screw = anchor.screw, axis = F.transformVector(frame, 0, 0, 1);
            var origin = F.transformPoint(frame, 0, 0, 0),
              flange = F.transformPoint(frame,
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
            if (distance + 1e-7 < minimumClearance) throw "Lifting blank lacks casting cover to source anchor: "
              + candidate.id + " / " + other.id + "/" + anchor.id;
          }
        case Undeclared, CatalogueRetention:
      }
    }
    var steelBounds = machinekit.assembly.PosedParts.boxOf(steel);
    // Confirm the screened choice with the complete neighbouring steel,
    // including the actual anchor hardware, once all analytic checks pass.
    for (index in 0...others.length) {
      var other = others[index], spec = other.part.insertSpec();
      // Bounds include the complete placed blank and its anchor hardware.
      // Axis separation beyond the requirement proves both nonintersection
      // and sufficient distance, even for a remote catalogue spline tail.
      if (machinekit.assembly.PosedParts.apart(steelBounds, neighbours.box(index), minimumClearance)) continue;
      var placed = neighbours.solid(index);
      @:borrowed var common = own(steel.intersect(placed));
      if (common.volume() > 1e-6 || steel.distance(placed) + 1e-7 < minimumClearance) {
        if (materia.casting.CastingFeature
          .CastingGeometrySolids.isBox(materia.casting.CastingFeature.CastingGeometrySolid.Insert(spec.body))
          && aligned(other.pose))
          throw new InsertAnchorScreenDefect("Lifting clearance screen disagrees with native steel/anchor geometry: "
            + candidate.id + " / " + other.id);
        throw "Lifting blank lacks casting cover to source insert: " + candidate.id + " / " + other.id;
      }
    }
  }

  static function reviewMold(plan:materia.tooling.casting.CastingMoldPlan):Array<ToolingValidation> {
    var components = CastingMoldCad.anchorComponents(plan);
    if (components.length == 0) return [];
    var assembly = CastingMoldCad.assembly(plan), poses = assembly.solvedPoses();
    var parts:Array<Part> = [],
      placed:Map<String, Part> = [],
      bounds:Map<String, Array<Float>> = [],
      checks:Array<ToolingValidation> = [];
    {
      defer {
        for (part in parts) part.close();
      }
      for (member in assembly.components()) {
        var memberPose = poses.get(member.id);
        if (memberPose == null) throw 'Missing solved pose for "${member.id}"';
        var local = member.component.geometry();
        parts.push(local);
        var shape = PosedParts.moved(local, memberPose);
        parts.push(shape);
        shape.shape.setThreadedFaces([]);
        placed.set(member.id, shape);
        var box = shape.shape.bounds(), low = box.get_min(), high = box.get_max();
        bounds.set(member.id, [low.get_x(), low.get_y(), low.get_z(), high.get_x(), high.get_y(), high.get_z()]);
      }
      var seen:Map<String, Bool> = [];
      for (hardware in components) {
        var key = hardware.insertId + "/" + hardware.anchorId;
        if (seen.exists(key)) continue;
        seen.set(key, true);
        var own = [for (part in components) if (part.insertId == hardware.insertId
          && part.anchorId == hardware.anchorId) part.id];
        var conflicts:Array<String> = [];
        for (member in assembly.components()) {
          if (own.indexOf(member.id) >= 0 || member.id == materia.tooling.ToolingIds.derive("insert-",
            hardware.insertId)) continue;
          for (id in own) {
            var a = bounds.get(id), b = bounds.get(member.id), disjoint = false;
            if (a == null || b == null) continue;
            for (axis in 0...3) if (Math.min(a[axis + 3], b[axis + 3]) <= Math.max(a[axis], b[axis])) disjoint = true;
            if (disjoint) continue;
            var anchor = placed.get(id), other = placed.get(member.id);
            if (anchor == null || other == null) continue;
            var common = anchor.intersect(other);
            var volume:Float;
            {
              defer common.close();
              volume = common.volume();
            }
            if (volume > 1e-6 && conflicts.indexOf(member.id) < 0) conflicts.push(member.id);
          }
        }
        std.Comparison.sort(conflicts);
        var finding = check(hardware.insertId,
          hardware.anchorId,
          "tooling-interference",
          conflicts.length == 0,
          conflicts.length == 0 ? "Exact source anchor hardware clears all realized mold members."
          : "Source anchor intersects mold members: " + conflicts.join(", "));
        checks.push({
          rule: finding.rule,
          affectedIds: finding.affectedIds.concat(conflicts),
          status: finding.status,
          severity: finding.severity,
          message: finding.message,
          evidence: finding.evidence
        });
      }
    }
    checks.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return checks;
  }

  static function review(input:CastingToolingInput,
      ?bearingStrengthMPa:Float, ?tensileStrengthMPa:Float):Array<ToolingValidation> {
    if (input.inserts.filter(insert -> switch insert.anchorage {
      case Bolted(_, _):
        true;
      default:
        false;
    }).length == 0) return [];
    var parts:Array<Part> = [], shapes:Array<cadkit.Shape> = [], result:Array<ToolingValidation> = [];
    function own(part:Part):Part {
      parts.push(part);
      return part;
    }
    function ownShape(shape:cadkit.Shape):cadkit.Shape {
      shapes.push(shape);
      return shape;
    }
    {
      defer {
        for (shape in shapes) shape.close();
        for (part in parts) part.close();
      }
      var envelope = [for (prism in input.envelope) own(CastingCavityCad.prism(prism))];
      @:borrowed var body = own(Part.fuseAll(envelope)), cuts:Array<Part> = [];
      // Steel recesses are interfaces inside the composite casting, not its
      // exposed surface. Other source cavities retain their exact boundaries.
      var recesses = [for (feature in input.features) if (feature.kind
        == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) feature.id];
      for (cavity in materia.casting.CastingCavities.derive(input.envelope,
        input.features)) if (recesses.indexOf(cavity.featureId) < 0) cuts.push(own(CastingCavityCad.part(cavity)));
      var bulk = own(body.subtractAll(cuts));
      @:borrowed var resin = own(ToolingSourceCasting.fromInput(input).geometry());
      for (insert in input.inserts) switch insert.anchorage {
        case Undeclared, CatalogueRetention:
        case Bolted(rules, anchors):
          var capacityGeometry:Array<{anchorId:String, bearingAreaMm2:Float, embedmentMm:Float}> = [];
          var spec:materia.casting.InsertSpec = {
            body: insert.body,
            holes: insert.holes,
            origin: insert.origin,
            anchorage: insert.anchorage,
            interfaces: insert.interfaces
          };
          var exterior = own(PosedParts.moved(own(machinekit.structural.InsertBodies.part(insert.body)), insert.pose));
          var hardware = InsertAnchorHardware.components(spec);
          for (anchor in anchors) {
            var metal:Array<Part> = [], bolt:Null<Part> = null;
            var bearingPose = F.identity();
            for (component in hardware) if (component.anchorId == anchor.id) {
              var pose = F.compose(insert.pose, component.pose);
              var placed = own(PosedParts.moved(own(component.part.geometry()), pose));
              metal.push(placed);
              if (component.kind == InsertAnchorComponentKind.Bolt) {
                bolt = placed;
                bearingPose = F.compose(insert.pose,
                  C.bearingFrame(spec.holes.filter(h -> h.id == anchor.holeId)[0], anchor));
              }
            }
            var exposed = own(own(Part.fuseAll(metal)).subtractAll([exterior]));
            @:borrowed var outside = own(exposed.subtractAll([bulk]));
            var contained = outside.volume() <= 1e-6, cover = contained ? boundaryDistance(exposed, bulk) : 0.0;
            result.push(check(insert.id,
              anchor.id,
              "cover",
              contained && cover + 1e-7 >= rules.minimumCoverMm,
              contained ? "Minimum exposed-casting boundary cover " + cover + " mm; requires " + rules.minimumCoverMm
              + " mm."
              : "Anchor hardware outside its steel insert extends into a source cavity or outside the casting."));
            if (bolt == null) throw "Missing source flange anchor: " + insert.id + "/" + anchor.id;
            var placedBolt:Part = bolt;
            var point = F.transformPoint(bearingPose, 0, 0, 0);
            var normal = F.transformVector(bearingPose, 0, 0, 1);
            var embedment = axialEmbedment(point, normal, bulk);
            result.push(check(insert.id,
              anchor.id,
              "embedment",
              embedment + 1e-7 >= rules.minimumEmbedmentMm,
              "Axial depth from flange bearing plane to the exposed casting boundary toward the loaded insert face "
              + embedment + " mm; requires " + rules.minimumEmbedmentMm + " mm."));
            var origin = cadkit.Geometry.vec3(point.x, point.y, point.z);
            var direction = cadkit.Geometry.vec3(normal.x, normal.y, normal.z);
            @:borrowed var face = ownShape(placedBolt.shape.section(origin, direction));
            var resinFace = ownShape(resin.shape.section(origin, direction));
            @:borrowed var contact = ownShape(face.planarCommon(resinFace)), area = contact.area();
            result.push(check(insert.id,
              anchor.id,
              "bearing-area",
              area + 1e-7 >= rules.minimumBearingAreaMm2,
              "Actual flange face bearing on nominal source resin "
              + area + " mm2; requires " + rules.minimumBearingAreaMm2
              + " mm2. Tooling interference and physical capacity are not qualified by this source-only check."));
            capacityGeometry.push({anchorId: anchor.id, bearingAreaMm2: area, embedmentMm: embedment});
          }
          result = result.concat(materia.casting.InsertAnchorage.InsertAnchorageChecks.materialChecks(insert,
            capacityGeometry,
            bearingStrengthMPa == null ? materia.casting.CastingInput.Unresolved("Cured mix bearing strength")
            : materia.casting.CastingInput.Known(bearingStrengthMPa),
            tensileStrengthMPa == null ? materia.casting.CastingInput.Unresolved("Cured mix tensile strength")
            : materia.casting.CastingInput.Known(tensileStrengthMPa)));
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }

  static function boundaryDistance(part:Part, bulk:Part):Float {
    var minimum = Math.POSITIVE_INFINITY;
    for (index in 0...bulk.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      var face = bulk.shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      minimum = Math.min(minimum, part.shape.distance(face));
    }
    if (!Math.isFinite(minimum)) throw "Anchor casting boundary distance could not be evaluated";
    return minimum;
  }

  static function check(insertId:String,
      anchorId:String, suffix:String, passed:Bool, message:String):ToolingValidation return {
        rule: "tooling.insert.anchorage." + insertId + "." + anchorId + ".cad." + suffix,
        affectedIds: [insertId],
        status: passed ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
        severity: passed ? ToolingSeverity.Info : ToolingSeverity.Error,
        message: message,
        evidence: []
      };

  static function axialEmbedment(point:{x:Float, y:Float, z:Float},
      direction:{x:Float, y:Float, z:Float},
      bulk:cadkit.modeling.Part):Float {
    var bounds = bulk.shape.bounds(), lo = bounds.get_min(), hi = bounds.get_max();
    var dx = hi.get_x() - lo.get_x(), dy = hi.get_y() - lo.get_y(), dz = hi.get_z() - lo.get_z();
    var length = 2 * Math.sqrt(dx * dx + dy * dy + dz * dz);
    var ray = cadkit.modeling.Curve.line(new cadkit.modeling.Vector(point.x, point.y, point.z),
      new cadkit.modeling.Vector(point.x + direction.x * length,
      point.y + direction.y * length,
      point.z + direction.z * length));
    var depth = Math.POSITIVE_INFINITY;
    var intersection:Null<cadkit.Shape> = null;
    try {
      intersection = bulk.shape.common(ray.shape);
      for (vertex in intersection.vertices().all()) {
        var p = vertex.position();
        var distance = (p.get_x()
          - point.x) * direction.x + (p.get_y() - point.y) * direction.y + (p.get_z() - point.z) * direction.z;
        vertex.close();
        // The ray starts inside the qualified bulk. Its own start vertex
        // is not a boundary event; the first other interval end is.
        if (distance > 1e-7) depth = Math.min(depth, distance);
      }
    } catch (error:Exception) {
      if (intersection != null) intersection.close();
      ray.close();
      throw error;
    }
    intersection.close();
    ray.close();
    if (!Math.isFinite(depth)) throw "Anchor axial embedment has no exposed casting boundary";
    return depth;
  }

  static function planarBoundary(body:Part):Array<AnchorFace> {
    var result:Array<AnchorFace> = [];
    for (i in 0...body.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      var face = body.shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind()
        != CadKit.SurfaceKind.Plane) throw "Anchor analytic screen requires a declared planar source boundary";
      var n = face.faceNormal(), edges:Array<AnchorEdge> = [];
      for (j in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
        var edge = face.subshape(CadKit.ShapeKind.Edge, j);
        defer edge.close();
        if (edge.curveKind()
          != CadKit.CurveKind.Line) throw "Anchor analytic screen requires exact straight boundary edges";
        var a = edge.positionAt(0), b = edge.positionAt(1);
        edges.push({a: {x: a.get_x(), y: a.get_y(), z: a.get_z()}, b: {x: b.get_x(), y: b.get_y(), z: b.get_z()}});
      }
      if (edges.length < 3) throw "Anchor source face has no finite planar trim";
      result.push({normal: {x: n.get_x(), y: n.get_y(), z: n.get_z()}, edges: edges});
    }
    return result;
  }
}
