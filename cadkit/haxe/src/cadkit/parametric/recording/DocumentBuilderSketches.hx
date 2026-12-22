package cadkit.parametric.recording;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.Feature;
import cadkit.parametric.NamedParameter;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.PolygonFeature;
import cadkit.parametric.features.PolylineFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileDimension;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.WireFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/** Sketch, profile, wire, and polygon recording helpers for `DocumentBuilder`. */
@:allow(cadkit.parametric.recording.DocumentBuilder)
class DocumentBuilderSketches {
  static function rectangle(builder:DocumentBuilder,
      document:Document,
      width:Dimension,
      height:Dimension,
      plane:Null<Plane>):SketchFeature {
    var feature = document.add(new SketchFeature("rectangle", width.number(), height.number(), plane));
    builder.bind(width, feature, "sketch.width");
    builder.bind(height, feature, "sketch.height");
    return feature;
  }

  static function roundedRectangle(builder:DocumentBuilder,
      document:Document,
      width:Dimension,
      height:Dimension,
      radius:Dimension,
      plane:Null<Plane>):SketchFeature {
    var feature = document.add(new SketchFeature("rounded-rectangle", width.number(), height.number(), plane,
      radius.number()));
    builder.bind(width, feature, "sketch.width");
    builder.bind(height, feature, "sketch.height");
    builder.bind(radius, feature, "sketch.radius");
    return feature;
  }

  static function circle(builder:DocumentBuilder,
      document:Document,
      radius:Dimension,
      plane:Null<Plane>):SketchFeature {
    var feature = document.add(new SketchFeature("circle", radius.number(), 1, plane));
    builder.bind(radius, feature, "sketch.width");
    return feature;
  }

  static function slot(builder:DocumentBuilder,
      document:Document,
      length:Dimension,
      width:Dimension,
      plane:Null<Plane>):SketchFeature {
    var feature = document.add(new SketchFeature("slot", length.number(), width.number(), plane));
    builder.bind(length, feature, "sketch.width");
    builder.bind(width, feature, "sketch.height");
    return feature;
  }

  static function polygonSketch(builder:DocumentBuilder,
      document:Document,
      points:Array<Vector>,
      plane:Null<Plane>):ConstrainedSketchFeature {
    if (points.length < 3) throw new ParametricError("a polygon sketch needs at least three points");
    var sketch = new ConstrainedSketch(plane);
    for (i in 0...points.length) {
      sketch.addPoint(new SketchPoint("p" + i, points[i].x, points[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
    }
    for (i in 0...points.length) sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % points.length)));
    return constrainedSketch(builder, document, sketch, new Map());
  }

  static function profile(document:Document,
      edges:Array<ProfileEdge>,
      plane:Null<Plane>,
      dimensions:Null<Array<ProfileDimension>>):ProfileFeature {
    return document.add(new ProfileFeature(edges, plane == null ? Plane.XY() : plane, dimensions));
  }

  static function sweptFace(sweep:Feature, edge:String):String {
    var source = (sweep is RevolveFeature) ? (cast sweep:RevolveFeature).source
      : (sweep is ExtrudeFeature) ? (cast sweep:ExtrudeFeature).source : null;
    if (source == null || !(source is ProfileFeature))
      throw new ParametricError("a swept face belongs to an extrude or revolve of a profile");
    return 'side(${Document.faceTag(source)}:e.$edge)';
  }

  static function circlesSketch(builder:DocumentBuilder,
      document:Document,
      centres:Array<Vector>,
      radius:Float,
      plane:Null<Plane>):ConstrainedSketchFeature {
    if (centres.length == 0) throw new ParametricError("a circles sketch needs at least one centre");
    var sketch = new ConstrainedSketch(plane);
    for (i in 0...centres.length) {
      sketch.addPoint(new SketchPoint("o" + i, centres[i].x, centres[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "o" + i));
      sketch.addEntity(SketchEntity.circle("c" + i, "o" + i, radius));
    }
    return constrainedSketch(builder, document, sketch, new Map());
  }

  static function constrainedSketch(builder:DocumentBuilder,
      document:Document,
      sketch:ConstrainedSketch,
      dimensions:Map<String, NamedParameter>):ConstrainedSketchFeature {
    var feature = document.add(new ConstrainedSketchFeature(sketch));
    bindSketchDimensions(document, feature, dimensions);
    return feature;
  }

  static function attachedConstrainedSketch(document:Document,
      sketch:ConstrainedSketch,
      support:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      dimensions:Map<String, NamedParameter>,
      offset:Float,
      flip:Bool):ConstrainedSketchFeature {
    var feature = document.add(new ConstrainedSketchFeature(sketch, support, selection, xDirection, offset, flip));
    bindSketchDimensions(document, feature, dimensions);
    return feature;
  }

  static function bindSketchDimensions(document:Document,
      feature:ConstrainedSketchFeature,
      dimensions:Map<String, NamedParameter>):Void {
    for (constraintId in dimensions.keys()) {
      var dimension = dimensions.get(constraintId);
      if (dimension == null
        || dimension.document != document) throw new ParametricError("named parameter belongs to another builder");
      dimension.bind(feature.dimension(constraintId));
    }
  }

  static function wire(document:Document, source:Feature):WireFeature {
    return document.add(new WireFeature(source));
  }

  static function polyline(document:Document, points:Array<Vector>, closed:Bool):PolylineFeature {
    return document.add(new PolylineFeature(points, closed));
  }

  static function polygon(document:Document, points:Array<Vector>, plane:Null<Plane>):PolygonFeature {
    return document.add(new PolygonFeature(points, plane == null ? Plane.XY() : plane));
  }
}
