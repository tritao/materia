package cadkit.parametric.recording;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Feature;
import cadkit.parametric.ParametricError;
import cadkit.parametric.ReferencePlaneElement;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BoxBetweenFeature;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.GridFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.OffsetFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.PolygonFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.RotationFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.SphereFeature;
import cadkit.parametric.features.StrokeTextFeature;

/** Solid, pattern, transform, and dress-up feature recording helpers for `DocumentBuilder`. */
@:allow(cadkit.parametric.recording.DocumentBuilder)
class DocumentBuilderFeatures {
  static function grid(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      columns:Int,
      rows:Int,
      spacingX:Dimension,
      spacingY:Dimension):GridFeature {
    var feature = document.add(new GridFeature(source, columns, rows, spacingX.number(), spacingY.number()));
    builder.bind(spacingX, feature, "grid.spacingX");
    builder.bind(spacingY, feature, "grid.spacingY");
    return feature;
  }

  static function linearPattern(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      count:Dimension,
      spacing:Dimension,
      direction:Vector,
      secondCount:Null<Dimension>,
      secondSpacing:Null<Dimension>,
      secondDirection:Null<Vector>):LinearPatternFeature {
    if ((secondCount == null) != (secondSpacing == null) || (secondCount == null) != (secondDirection
      == null)) throw new ParametricError("linear pattern second axis needs count, spacing, and direction");
    var feature = document.add(new LinearPatternFeature(source,
      count.number(),
      spacing.number(),
      direction,
      secondCount == null ? 1 : secondCount.number(),
      secondSpacing == null ? 1 : secondSpacing.number(),
      secondDirection));
    builder.bind(count, feature, "linear.count");
    builder.bind(spacing, feature, "linear.spacing");
    if (secondCount != null && secondSpacing != null) {
      builder.bind(secondCount, feature, "linear.secondCount");
      builder.bind(secondSpacing, feature, "linear.secondSpacing");
    }
    return feature;
  }

  static function polarPattern(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      count:Dimension,
      radius:Dimension,
      angularSpan:Dimension,
      axisOrigin:Vector,
      axisDirection:Vector,
      radialDirection:Vector,
      orientInstances:Bool,
      startAngle:Null<Dimension>):PolarPatternFeature {
    var feature = document.add(new PolarPatternFeature(source,
      count.number(),
      radius.number(),
      angularSpan.number(),
      axisOrigin,
      axisDirection,
      radialDirection,
      orientInstances,
      startAngle == null ? 0 : startAngle.number()));
    builder.bind(count, feature, "polar.count");
    builder.bind(radius, feature, "polar.radius");
    builder.bind(angularSpan, feature, "polar.angularSpan");
    if (startAngle != null) builder.bind(startAngle, feature, "polar.startAngle");
    return feature;
  }

  static function extrude(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      amount:Dimension,
      direction:Null<Vector>,
      reversed:Bool,
      symmetric:Bool):ExtrudeFeature {
    if (direction == null) {
      if ((source is ConstrainedSketchFeature)) {
        var constrained:ConstrainedSketchFeature = cast source;
        direction = constrained.sketch().plane.normal;
      } else if ((source is SketchFeature)) {
        var primitive:SketchFeature = cast source;
        direction = primitive.plane.normal;
      } else if ((source is PolygonFeature)) {
        var polygon:PolygonFeature = cast source;
        direction = polygon.plane.normal;
      } else if ((source is ProfileFeature)) {
        var profile:ProfileFeature = cast source;
        direction = profile.plane.normal;
      } else {
        direction = Vector.Z();
      }
    }
    var feature = document.add(ExtrudeFeature.along(source, amount.number(), direction, reversed, symmetric));
    builder.bind(amount, feature, "extrude.amount");
    return feature;
  }

  static function pocket(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      profile:Feature,
      depth:Dimension):PocketFeature {
    var feature = document.add(PocketFeature.blind(target, profile, depth.number()));
    builder.bind(depth, feature, "pocket.depth");
    return feature;
  }

  static function block(builder:DocumentBuilder,
      document:Document,
      x:Dimension,
      y:Dimension,
      z:Dimension,
      align:Null<Array<String>>):BlockFeature {
    var feature = document.add(new BlockFeature(x.number(), y.number(), z.number(), align));
    builder.bind(x, feature, "block.x");
    builder.bind(y, feature, "block.y");
    builder.bind(z, feature, "block.z");
    return feature;
  }

  static function boxBetween(builder:DocumentBuilder,
      document:Document,
      x0:Dimension,
      x1:Dimension,
      y0:Dimension,
      y1:Dimension,
      z0:Dimension,
      z1:Dimension):BoxBetweenFeature {
    var feature = document.add(new BoxBetweenFeature(x0.number(), x1.number(), y0.number(), y1.number(), z0.number(),
      z1.number()));
    builder.bind(x0, feature, "box.x0");
    builder.bind(x1, feature, "box.x1");
    builder.bind(y0, feature, "box.y0");
    builder.bind(y1, feature, "box.y1");
    builder.bind(z0, feature, "box.z0");
    builder.bind(z1, feature, "box.z1");
    return feature;
  }

  static function strokeText(builder:DocumentBuilder,
      document:Document,
      text:String,
      height:Dimension,
      stroke:Dimension,
      z0:Dimension,
      z1:Dimension,
      mirror:Bool,
      x:Dimension,
      y:Dimension,
      rotation:Dimension):StrokeTextFeature {
    var feature = document.add(new StrokeTextFeature(text, height.number(), stroke.number(),
      z0.number(), z1.number(),
      mirror, x.number(), y.number(), rotation.number()));
    builder.bind(height, feature, "text.height");
    builder.bind(stroke, feature, "text.stroke");
    return feature;
  }

  static function cylinderAlong(builder:DocumentBuilder,
      document:Document,
      origin:Vector,
      axis:Vector,
      radius:Dimension,
      from:Dimension,
      to:Dimension):CylinderAlongFeature {
    var feature = document.add(new CylinderAlongFeature(origin, axis, radius.number(), from.number(), to.number()));
    builder.bind(radius, feature, "cylinder.radius");
    builder.bind(from, feature, "cylinder.from");
    builder.bind(to, feature, "cylinder.to");
    return feature;
  }

  static function sphere(builder:DocumentBuilder,
      document:Document,
      centre:Vector,
      radius:Dimension):SphereFeature {
    var feature = document.add(new SphereFeature(centre, radius.number()));
    builder.bind(radius, feature, "sphere.radius");
    return feature;
  }

  static function place(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      x:Dimension,
      y:Dimension,
      z:Dimension,
      xDirection:Vector,
      normal:Vector,
      datum:Null<ReferencePlaneElement>):PlaceFeature {
    var reference = datum == null ? null : new ElementReference(document.id, datum.id);
    var feature = document.add(new PlaceFeature(source,
      new Plane(new Vector(x.number(), y.number(), z.number()), xDirection, normal),
      reference));
    builder.bind(x, feature, "place.x");
    builder.bind(y, feature, "place.y");
    builder.bind(z, feature, "place.z");
    return feature;
  }

  static function rotate(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      pivot:Vector,
      axis:Vector,
      angle:Dimension):RotationFeature {
    var feature = document.add(new RotationFeature(source, pivot, axis, angle.number()));
    builder.bind(angle, feature, "rotation.angle");
    return feature;
  }

  static function revolve(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      origin:Vector,
      axis:Vector,
      angle:Dimension):RevolveFeature {
    var feature = document.add(new RevolveFeature(source,
      origin.x,
      origin.y,
      origin.z,
      axis.x,
      axis.y,
      axis.z,
      angle.number()));
    builder.bind(angle, feature, "revolve.angle");
    return feature;
  }

  static function offset(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      distance:Dimension):OffsetFeature {
    var feature = document.add(new OffsetFeature(source, distance.number()));
    builder.bind(distance, feature, "offset.distance");
    return feature;
  }

  static function shell(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      thickness:Dimension,
      selection:SelectionRecipe):ShellFeature {
    var feature = document.add(new ShellFeature(source, thickness.number(), selection));
    builder.bind(thickness, feature, "shell.thickness");
    return feature;
  }

  static function fillet(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      radius:Dimension,
      selection:SelectionRecipe):FilletFeature {
    var feature = document.add(new FilletFeature(source, radius.number(), null, null, selection));
    builder.bind(radius, feature, "fillet.radius");
    return feature;
  }

  static function chamfer(builder:DocumentBuilder,
      document:Document,
      source:Feature,
      distance:Dimension,
      selection:SelectionRecipe):ChamferFeature {
    var feature = document.add(new ChamferFeature(source, distance.number(), null, null, selection));
    builder.bind(distance, feature, "chamfer.distance");
    return feature;
  }
}
