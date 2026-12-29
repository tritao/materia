package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSketch;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumPlane;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumAxis;
import materia.cad.parametric.DocumentHxonSchema.HxonPartConstrained;
import materia.cad.parametric.DocumentHxonSchema.HxonPartProfile;
import std.document.Block;
import std.schema.HxonPath;

/** Compiles the sections of a part (sketches and profiles) and the datums they stand on. */
class DocumentHxonSketchBuilder {
  final sketches:Map<String, HxonPartSketch>;
  final datumPlaneDefs:Map<String, HxonPartDatumPlane>;
  final datumAxisDefs:Map<String, HxonPartDatumAxis>;
  final constrained:Map<String, HxonPartConstrained>;
  final profiles:Map<String, HxonPartProfile>;

  internal function new(final context:DocumentHxonCompileContext) {
    sketches = HxonPartGraph.featureIndex(context.binding, context.part.sketch, context.part.body, body -> body.sketch,
      item -> item.header);
    datumPlaneDefs = HxonPartGraph.featureIndex(context.binding, context.part.datumPlane, context.part.body,
      body -> body.datumPlane,
      item -> item.header);
    datumAxisDefs = HxonPartGraph.featureIndex(context.binding, context.part.datumAxis, context.part.body,
      body -> body.datumAxis,
      item -> item.header);
    constrained = HxonPartGraph.featureIndex(context.binding, context.part.constrained, context.part.body,
      body -> body.constrained,
      item -> item.header);
    profiles = HxonPartGraph.featureIndex(context.binding, context.part.profile, context.part.body,
      body -> body.profile,
      item -> item.header);
  }

  /** Compiles one block of a kind this class handles. */
  internal function build(node:Block, path:String):PartHxonBuildResult {
    final cadDoc = context.cadDoc;
    return switch node.kind {
      case "sketch":
        final data = context.bound(sketches, node.kind, path);
        final plane = context.workplane(data.datum_plane, data.plane, context.point(data.x, data.y, data.z),
          'sketch "$path"');
        final outerPrim = context.sketchPrimitive(node, 'sketch "${HxonPartGraph.labelOf(data.header)}"', false);
        final cutoutNodes = node.children.filter(child -> child.kind == "cutout");
        final cutouts = [for (i in 0...data.cutout.length) if (data.cutout[i].active)
          context.sketchPrimitive(cutoutNodes[i], 'cutout "${HxonPartGraph.labelOf(data.cutout[i].header)}"', true)];
        final hasSimpleLegacyParams = cutouts.length == 0
          && Math.abs(data.angle.value) <= 1e-12
          && data.length == null && data.diameter == null
          && data.x1 == null && data.y1 == null && data.x2 == null && data.y2 == null
          && !data.center_to_center
          && (data.profile == "rectangle" || data.profile == "rounded-rectangle"
          || data.profile == "circle" || data.profile == "slot")
          && data.width != null;
        final size = switch outerPrim {
          case PrimRect(_, _, w, h, _): {w: w, h: h, r: 0.0};
          case PrimRoundedRect(_, _, w, h, r, _): {w: w, h: h, r: r};
          case PrimCircle(_, _, r): {w: r, h: 1.0, r: 0.0};
          case PrimSlot(s): {w: s.overallLength, h: s.width, r: 0.0};
          case PrimPolygon(p): {w: p.circumradius * 2.0, h: p.circumradius * 2.0, r: 0.0};
          case PrimEllipse(e): {w: e.rx * 2.0, h: e.ry * 2.0, r: 0.0};
        };
        context.step(data.header, data.active, cadDoc.add(SketchFeature(data.profile, size.w, size.h, plane, size.r,
          hasSimpleLegacyParams ? null : outerPrim, cutouts)), null, false);
      case "constrained":
        final data = context.bound(constrained, node.kind, path);
        final support = data.support;
        final axis = data.face_axis;
        if (support == null && (axis != null || data.face_name != null || node.field("face_position") != null))
          throw ParametricError("A face selector requires a sketch support");
        if (support != null && (axis == null || node.field("plane") != null || data.datum_plane != null
          || node.field("x") != null || node.field("y") != null || node.field("z") != null)) {
          throw ParametricError("An attached sketch requires face_axis and cannot specify a fixed plane or origin");
        }
        final attachment = if (support != null && axis != null) {
          final normal = HxonPartGraph.requireVector(axis, 'constrained "$path" face_axis');
          final source = context.compileByRef(support, 'constrained "$path" support');
          final recipe = HxonFaceSupport.recipe(normal, data.face_name, data.face_position,
            node.field("face_position") != null);
          {
            source: source, recipe: recipe, x: materia.cad.sketch.FaceWorkplane.xForNormal(normal)
          };
        } else {
          null;
        }
        final projections = [for (p in data.projectEdge) {
          final key = p.header.id ?? throw ParametricError("Missing persistent ID on projectEdge");
          final source = context.compileByRef(p.source, 'projectEdge #$key');
          {
            key: key, source: source, recipe: HxonSketch.projectionRecipe(p)
          };
        }];
        if (attachment != null || projections.length > 0) cadDoc.recompute();
        final plane = if (attachment != null) materia.cad.sketch.FaceWorkplane.resolve(attachment.source.currentShape()
          ?? throw ParametricError("Sketch support has no solid"), attachment.recipe, attachment.x, 0, false,
          EvaluationContext(cadDoc)) else context.workplane(data.datum_plane, data.plane,
          context.point(data.x, data.y, data.z),
          'constrained "$path"');
        final feat = cadDoc.add(HxonSketch.build(data, plane, context.part.length_unit, projections, attachment, node));
        if (projections.length > 0) context.projectedSketches.push(feat);
        context.step(data.header, data.active, feat, null, false);
      case "profile":
        final data = context.bound(profiles, node.kind, path);
        if (data.vertex.length < 3)
          throw ParametricError('profile "${HxonPartGraph.labelOf(data.header)}" requires at least 3 vertex blocks');
        final plane = context.workplane(data.datum_plane, data.plane, context.point(data.x, data.y, data.z),
          'profile "$path"');
        final edges:Array<ProfileEdge> = [];
        for (i in 0...data.vertex.length) {
          final cur = data.vertex[i];
          final nxt = data.vertex[(i + 1) % data.vertex.length];
          final from = Vector(context.mm(cur.u), context.mm(cur.v), 0);
          final to = Vector(context.mm(nxt.u), context.mm(nxt.v), 0);
          edges.push(ProfileEdge.Named(HxonPath.slug(HxonPartGraph.labelOf(cur.header)),
            ProfileEdge.Straight(from, to)));
        }
        context.step(data.header, data.active, cadDoc.add(ProfileFeature(edges, plane)), null, false);
      default:
        throw ParametricError('Unsupported block kind "${node.kind}" at $path');
    };
  }

  /** Records the datum plane or axis `node` declares; datums are not features of the history. */
  internal function buildDatum(node:Block, path:String):Void {
    final cadDoc = context.cadDoc;
    if (node.kind == "datumPlane") {
      final data = context.bound(datumPlaneDefs, node.kind, path);
      if (data.active) {
        final resolved = compileDatumPlane(data, node);
        final id = data.header.id;
        if (id != null) context.datumPlanes.set(id, resolved);
        context.datumPlanes.set(path, resolved);
        _ = cadDoc.createReferencePlane(HxonPartGraph.labelOf(data.header), resolved);
      }
    } else {
      final data = context.bound(datumAxisDefs, node.kind, path);
      if (data.active) {
        final axisData = HxonPartGraph.resolveDatumAxis(data, context.mmPerUnit)
          ?? throw ParametricError('datumAxis "${HxonPartGraph.labelOf(data.header)}" direction requires 3 finite non-zero vector components');
        final id = data.header.id;
        if (id != null) context.datumAxes.set(id, axisData);
        context.datumAxes.set(path, axisData);
      }
    }
    context.datumPathsDone.set(path, true);
  }

  function compileDatumPlane(data:HxonPartDatumPlane, node:Block):Plane {
    final cadDoc = context.cadDoc;
    final owner = 'datumPlane "${HxonPartGraph.labelOf(data.header)}"';
    final resolved = HxonPartGraph.resolveDatumPlane(data, context.mmPerUnit, context.datumPlaneByRef, d -> {
      final axis = d.face_axis ?? throw ParametricError('$owner support requires face_axis');
      final normal = HxonPartGraph.requireVector(axis, '$owner face_axis');
      final source = context.compileByRef(d.support ?? "", '$owner support');
      final recipe = HxonFaceSupport.recipe(normal, d.face_name, d.face_position,
        node.field("face_position") != null);
      cadDoc.recompute();
      materia.cad.sketch.FaceWorkplane.resolve(source.currentShape()
        ?? throw ParametricError('$owner support has no solid'),
        recipe, materia.cad.sketch.FaceWorkplane.xForNormal(normal), 0, false, EvaluationContext(cadDoc));
    });
    if (resolved == null) throw ParametricError('Invalid $owner configuration');
    return resolved;
  }
}
