package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.parametric.DocumentHxonSchema.HxonPartConstrained;
import materia.cad.parametric.DocumentHxonSchema.HxonPartProjectEdge;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExternalGeometry;
import materia.cad.parametric.features.ExternalProjection;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import std.schema.BlockHeader;

/** A model edge to project into a sketch, on the shape it is found on. */
typedef SketchProjection = {
  key:String,
  shape:materia.cad.Shape,
  recipe:SelectionRecipe,
  ?source:Feature
}

/** Project the typed part schema onto the same authored model used by SketchEditor. */
class HxonSketch {
  public static function dimensionField(kind:String):Null<String> {
    return switch kind {
      case "distance", "radius", "horizontalDistance", "verticalDistance", "lineDistance", "diameter",
        "arcLength": "length";
      case "angle": "angle";
      default: null;
    }
  }

  static function id(header:BlockHeader):String {
    return header.id ?? throw ParametricError('Missing persistent ID on sketch item ${header.kind}');
  }

  /** Convert millimetres into this part's model coordinate units. */
  public static function toModel(mm:Float, units:String):Float
    return mm / materia.spatial.LengthUnit.millimetresPerUnit(units);

  /** Convert a model-unit scalar back into millimetres. */
  public static function toMm(modelValue:Float, units:String):Float
    return modelValue * materia.spatial.LengthUnit.millimetresPerUnit(units);

  /** Scale a model-coordinate sketch plane into millimetre world space for `SketchSpace`. */
  public static function worldPlaneMm(plane:Plane, units:String):Plane
    return Plane(plane.origin.scale(materia.spatial.LengthUnit.millimetresPerUnit(units)), plane.xDirection,
      plane.normal);

  /** How a `projectEdge` block finds its edge on its source. */
  public static function projectionRecipe(edge:HxonPartProjectEdge):SelectionRecipe {
    final owner = 'projectEdge #${edge.header.id ?? ""}';
    return DocumentHxonFinishEval.buildEdgeSelection({
      geometry: edge.edge_geometry,
      name: edge.edge_name,
      parallel: edge.edge_parallel,
      position: edge.edge_position,
      axis: edge.edge_axis,
      expectedCount: 1
    }, owner) ?? throw ParametricError('Missing selector for $owner');
  }

  public static function build(data:HxonPartConstrained, plane:Plane, units:String,
      projections:Array<{key:String, source:Feature, recipe:SelectionRecipe}>,
      ?attachment:{source:Feature, recipe:SelectionRecipe, x:materia.cad.modeling.Vector},
      ?owner:std.document.Block):ConstrainedSketchFeature {
    final externals:Array<ExternalGeometry> = [];
    final sketch = author(data, plane, units, [for (p in projections) {
      key: p.key,
      shape: p.source.currentShape() ?? throw ParametricError('Missing source shape for projectEdge #${p.key}'),
      recipe: p.recipe,
      source: p.source
    }], owner, externals);
    final feature = attachment == null ? ConstrainedSketchFeature(sketch, {openPath: data.open_path})
      : ConstrainedSketchFeature(sketch, {
        support: attachment.source,
        selection: attachment.recipe,
        xDirection: attachment.x,
        openPath: data.open_path
      });
    if (externals.length > 0) feature.restoreExternals(externals);
    return feature;
  }

  /** The sketch of a `constrained` block on `plane`, unsolved. The edges it projects are added to `externals`. */
  public static function author(data:HxonPartConstrained, plane:Plane, units:String,
      projections:Array<SketchProjection>, ?owner:std.document.Block,
      ?externals:Array<ExternalGeometry>):ConstrainedSketch {
    // SketchProfile scales its local coordinates to mm. DocumentHxon already
    // normalizes all geometry (including the plane and extrusion) to model
    // coordinates, so the profile must have a scale of one here.
    final sketch = ConstrainedSketch(plane, "mm");
    for (p in projections) {
      final edge = p.recipe.resolve(p.shape)[0];
      defer edge.close();
      final curve = ExternalProjection.edge(edge, plane, 1);
      final external = ExternalGeometry(p.key, "edge", curve.shape, p.source, "reference", {
        fingerprint: TopologyFingerprint.capture(edge)
      });
      ExternalProjection.build(external, curve, sketch);
      externals?.push(external);
    }
    for (p in data.point)
      sketch.addPoint(SketchPoint(id(p.header), toModel(p.x.value, units), toModel(p.y.value, units)));
    // Generated bindings group children by kind. Path direction depends on the first defining entity.
    final ordered = data.open_path && owner != null;
    final curves = Map<String, SketchEntity>();
    function add(entity:SketchEntity):Void {
      if (ordered) curves.set(entity.id, entity);
      else sketch.addEntity(entity);
    }
    for (l in data.line)
      add(SketchEntity.line(id(l.header), l.start, l.end, l.construction));
    for (a in data.arc)
      add(SketchEntity.arc(id(a.header), a.center, a.start, a.end, a.clockwise, a.construction));
    for (c in data.circle)
      add(SketchEntity.circle(id(c.header), c.center, toModel(c.radius.value, units), c.construction));
    for (e in data.ellipse) {
      add(SketchEntity.ellipse(id(e.header), e.center, e.major_end, toModel(e.minor_radius.value, units),
        e.construction));
    }
    for (ea in data.ellipseArc) {
      add(SketchEntity.ellipseArc(id(ea.header), ea.center, ea.major_end, toModel(ea.minor_radius.value, units),
        ea.start, ea.end, {
          clockwise: ea.clockwise,
          construction: ea.construction
        }));
    }
    for (sp in data.spline)
      add(SketchEntity.spline(id(sp.header), sp.controls.copy(), sp.degree, sp.construction));
    for (cn in data.conic)
      add(SketchEntity.conic(id(cn.header), cn.start, cn.apex, cn.end, cn.rho, cn.construction));
    if (ordered && owner != null) {
      for (child in owner.children) {
        final key = child.id;
        if (key == null) continue;
        final curve = curves.get(key);
        if (curve != null) sketch.addEntity(curve);
      }
    }

    for (c in data.midpoint) sketch.addConstraint(SketchConstraint.midpoint(id(c.header), c.point, c.line));
    for (c in data.pointOn) sketch.addConstraint(SketchConstraint.pointOn(id(c.header), c.point, c.entity));
    for (c in data.fixed) sketch.addConstraint(SketchConstraint.fixed(id(c.header), c.point));
    for (c in data.horizontal) sketch.addConstraint(SketchConstraint.horizontal(id(c.header), c.line));
    for (c in data.vertical) sketch.addConstraint(SketchConstraint.vertical(id(c.header), c.line));
    for (c in data.distance) {
      sketch.addConstraint(SketchConstraint.distance(id(c.header), c.start, c.end,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.radius) {
      sketch.addConstraint(SketchConstraint.radius(id(c.header), c.entity,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.horizontalDistance) {
      sketch.addConstraint(SketchConstraint.horizontalDistance(id(c.header), c.start, c.end,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.verticalDistance) {
      sketch.addConstraint(SketchConstraint.verticalDistance(id(c.header), c.start, c.end,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.lineDistance) {
      sketch.addConstraint(SketchConstraint.lineDistance(id(c.header), c.point, c.line,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.diameter) {
      sketch.addConstraint(SketchConstraint.diameter(id(c.header), c.entity,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.arcLength) {
      sketch.addConstraint(SketchConstraint.arcLength(id(c.header), c.entity,
        toModel(c.length.value, units)).asReference(c.reference));
    }
    for (c in data.angle) {
      sketch.addConstraint(SketchConstraint.angle(id(c.header), c.first, c.second,
        c.angle.value).asReference(c.reference));
    }
    for (c in data.collinear) sketch.addConstraint(SketchConstraint.collinear(id(c.header), c.first, c.second));
    for (c in data.concentric) sketch.addConstraint(SketchConstraint.concentric(id(c.header), c.first, c.second));
    for (c in data.translated)
      sketch.addConstraint(SketchConstraint.translated(id(c.header), c.point, c.source, c.vector));
    for (c in data.rotated)
      sketch.addConstraint(SketchConstraint.rotated(id(c.header), c.point, c.source, c.center, c.angle.value));
    for (c in data.pointSymmetric)
      sketch.addConstraint(SketchConstraint.pointSymmetric(id(c.header), c.first, c.second, c.center));
    for (c in data.symmetric) sketch.addConstraint(SketchConstraint.symmetric(id(c.header), c.first, c.second, c.axis));
    for (c in data.parallel) sketch.addConstraint(SketchConstraint.parallel(id(c.header), c.first, c.second));
    for (c in data.perpendicular) sketch.addConstraint(SketchConstraint.perpendicular(id(c.header), c.first, c.second));
    for (c in data.equal) sketch.addConstraint(SketchConstraint.equal(id(c.header), c.first, c.second));
    for (c in data.tangent) sketch.addConstraint(SketchConstraint.tangent(id(c.header), c.first, c.second));
    for (c in data.coincident) sketch.addConstraint(SketchConstraint.coincident(id(c.header), c.first, c.second));
    for (c in data.g1) sketch.addConstraint(SketchConstraint.g1(id(c.header), c.first, c.second, c.joint));
    for (c in data.g2) sketch.addConstraint(SketchConstraint.g2(id(c.header), c.first, c.second, c.joint));
    for (p in data.pattern)
      sketch.addPattern(materia.cad.sketch.SketchPattern(id(p.header), p.count, p.members, p.links, p.helpers));
    return sketch;
  }
}
