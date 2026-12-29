package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.machine.assembly.PosedParts;
import materia.machine.structural.CastingCavityCad;
import materia.machine.structural.InsertAnchorGeometry;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorComponentKind;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingToolingInput;

/** Native CAD tooling review of source insert anchors against source resin and realized mold members. */
class InsertAnchorReview {
  /** Actual source hardware against every realized tooling member. The insert's
   * own threaded engagement and its own flange bearing geometry are intentional. */
  public static function reviewMold(plan:materia.tooling.casting.CastingMoldPlan):Array<ToolingValidation> {
    final components = CastingMoldCad.anchorComponents(plan);
    if (components.length == 0) return [];
    final assembly = CastingMoldCad.assembly(plan);
    final poses = assembly.solvedPoses();
    final parts:Array<Part> = [];
    final placed:Map<String, Part> = [];
    final bounds:Map<String, Array<Float>> = [];
    final checks:Array<ToolingValidation> = [];
    {
      defer {
        for (part in parts) part.close();
      }
      for (member in assembly.components()) {
        final memberPose = poses.get(member.id);
        if (memberPose == null) throw 'Missing solved pose for "${member.id}"';
        final posed = PosedParts();
        var shape:Part;
        {
          defer posed.close();
          shape = posed.posed(member.component, memberPose);
        }
        parts.push(shape);
        shape.shape.setThreadedFaces([]);
        placed.set(member.id, shape);
        final box = shape.shape.bounds();
        final low = box.get_min();
        final high = box.get_max();
        bounds.set(member.id, [low.get_x(), low.get_y(), low.get_z(), high.get_x(), high.get_y(), high.get_z()]);
      }
      final seen:Map<String, Bool> = [];
      for (hardware in components) {
        final key = hardware.insertId + "/" + hardware.anchorId;
        if (seen.exists(key)) continue;
        seen.set(key, true);
        final own = [for (part in components) if (part.insertId == hardware.insertId
          && part.anchorId == hardware.anchorId) part.id];
        final conflicts:Array<String> = [];
        for (member in assembly.components()) {
          if (own.contains(member.id) || member.id == materia.tooling.ToolingIds.derive("insert-",
            hardware.insertId)) {
            continue;
          }
          for (id in own) {
            final a = bounds.get(id);
            final b = bounds.get(member.id);
            var disjoint = false;
            if (a == null || b == null) continue;
            for (axis in 0...3) {
              if (Math.min(a[axis + 3], b[axis + 3]) <= Math.max(a[axis], b[axis])) disjoint = true;
            }
            if (disjoint) continue;
            final anchor = placed.get(id);
            final other = placed.get(member.id);
            if (anchor == null || other == null) continue;
            final common = anchor.intersect(other);
            var volume:Float;
            {
              defer common.close();
              volume = common.volume();
            }
            if (volume > 1e-6 && !conflicts.contains(member.id)) conflicts.push(member.id);
          }
        }
        std.Comparison.sort(conflicts);
        final finding = check(hardware.insertId,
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

  public static function review(input:CastingToolingInput,
      ?bearingStrengthMPa:Float, ?tensileStrengthMPa:Float):Array<ToolingValidation> {
    if (!input.inserts.any(insert -> switch insert.anchorage {
      case Bolted(_, _):
        true;
      default:
        false;
    })) {
      return [];
    }
    final parts:Array<Part> = [];
    final shapes:Array<materia.cad.Shape> = [];
    var result:Array<ToolingValidation> = [];
    @:borrowed function own(part:Part):Part {
      parts.push(part);
      return part;
    }
    @:borrowed function ownShape(shape:materia.cad.Shape):materia.cad.Shape {
      shapes.push(shape);
      return shape;
    }
    {
      defer {
        for (shape in shapes) shape.close();
        for (part in parts) part.close();
      }
      final envelope = [for (prism in input.envelope) own(CastingCavityCad.prism(prism))];
      final body = own(Part.fuseAll(envelope));
      final cuts:Array<Part> = [];
      // Steel recesses are interfaces inside the composite casting, not its
      // exposed surface. Other source cavities retain their exact boundaries.
      final recesses = [for (feature in input.features) if (feature.kind
        == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) feature.id];
      for (cavity in materia.casting.CastingCavities.derive(input.envelope,
        input.features)) {
        if (!recesses.contains(cavity.featureId)) cuts.push(own(CastingCavityCad.part(cavity)));
      }
      final bulk = own(body.subtractAll(cuts));
      final resin = own(ToolingSourceCasting.fromInput(input).geometry());
      for (insert in input.inserts) {
        if (insert.anchorage is Bolted(rules, anchors)) {
          final capacityGeometry:Array<{anchorId:String, bearingAreaMm2:Float, embedmentMm:Float}> = [];
          final spec:materia.casting.InsertSpec = {
            body: insert.body,
            holes: insert.holes,
            origin: insert.origin,
            anchorage: insert.anchorage,
            interfaces: insert.interfaces
          };
          final exterior = own(materia.machine.component.PartRecordings
            .evaluate(b -> b.placeFrame(materia.machine.structural.InsertBodies.record(b,
            insert.body), insert.pose)));
          final hardware = InsertAnchorGeometry.components(spec);
          final hardwareCache = PosedParts();
          defer hardwareCache.close();
          for (anchor in anchors) {
            final metal:Array<Part> = [];
            var bolt:Null<Part> = null;
            var bearingPose = F.identity();
            for (component in hardware) {
              if (component.anchorId == anchor.id) {
                final pose = F.compose(insert.pose, component.pose);
                final placed = own(hardwareCache.posed(component.part, pose));
                metal.push(placed);
                if (component.kind == InsertAnchorComponentKind.Bolt) {
                  bolt = placed;
                  bearingPose = F.compose(insert.pose,
                    C.bearingFrame(spec.holes.filter(h -> h.id == anchor.holeId)[0], anchor));
                }
              }
            }
            final exposed = own(own(Part.fuseAll(metal)).subtractAll([exterior]));
            final outside = own(exposed.subtractAll([bulk]));
            final contained = outside.volume() <= 1e-6;
            final cover = contained ? boundaryDistance(exposed, bulk) : 0.0;
            result.push(check(insert.id,
              anchor.id,
              "cover",
              contained && cover + 1e-7 >= rules.minimumCoverMm,
              contained ? "Minimum exposed-casting boundary cover " + cover + " mm; requires " + rules.minimumCoverMm
              + " mm."
              : "Anchor hardware outside its steel insert extends into a source cavity or outside the casting."));
            if (bolt == null) throw "Missing source flange anchor: " + insert.id + "/" + anchor.id;
            final placedBolt:Part = bolt;
            final point = F.transformPoint(bearingPose, 0, 0, 0);
            final normal = F.transformVector(bearingPose, 0, 0, 1);
            final embedment = InsertAnchorGeometry.axialEmbedment(point, normal, bulk);
            result.push(check(insert.id,
              anchor.id,
              "embedment",
              embedment + 1e-7 >= rules.minimumEmbedmentMm,
              "Axial depth from flange bearing plane to the exposed casting boundary toward the loaded insert face "
              + embedment + " mm; requires " + rules.minimumEmbedmentMm + " mm."));
            final origin = materia.cad.Geometry.vec3(point.x, point.y, point.z);
            final direction = materia.cad.Geometry.vec3(normal.x, normal.y, normal.z);
            final face = ownShape(placedBolt.shape.section(origin, direction));
            final resinFace = ownShape(resin.shape.section(origin, direction));
            final contact = ownShape(face.planarCommon(resinFace));
            final area = contact.area();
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
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }

  static function boundaryDistance(part:Part, bulk:Part):Float {
    var minimum = Math.POSITIVE_INFINITY;
    for (index in 0...bulk.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = bulk.shape.subshape(CadKit.ShapeKind.Face, index);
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
}
