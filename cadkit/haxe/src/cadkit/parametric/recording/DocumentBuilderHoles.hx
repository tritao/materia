package cadkit.parametric.recording;

import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.Feature;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.HolesFeature;

/** Hole feature recording helpers for `DocumentBuilder`. */
@:allow(cadkit.parametric.recording.DocumentBuilder)
class DocumentBuilderHoles {
  static function blindHole(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.plain(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    builder.bind(depth, feature, "hole.depth");
    return feature;
  }

  static function throughHole(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.plain(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    return feature;
  }

  static function blindCounterbore(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.counterbore(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      recessDiameter.number(),
      recessDepth.number(),
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    builder.bind(depth, feature, "hole.depth");
    builder.bind(recessDiameter, feature, "hole.recessDiameter");
    builder.bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  static function throughCounterbore(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.counterbore(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      recessDiameter.number(),
      recessDepth.number(),
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    builder.bind(recessDiameter, feature, "hole.recessDiameter");
    builder.bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  static function blindCountersink(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.countersink(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      mouthDiameter.number(),
      includedAngle.number(),
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    builder.bind(depth, feature, "hole.depth");
    builder.bind(mouthDiameter, feature, "hole.recessDiameter");
    builder.bind(includedAngle, feature, "hole.includedAngle");
    return feature;
  }

  static function throughCountersink(builder:DocumentBuilder,
      document:Document,
      target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension,
      offset:Float,
      flipped:Bool):HoleFeature {
    var feature = document.add(HoleFeature.countersink(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      mouthDiameter.number(),
      includedAngle.number(),
      offset,
      flipped));
    bindHolePosition(builder, feature, x, y, diameter);
    builder.bind(mouthDiameter, feature, "hole.recessDiameter");
    builder.bind(includedAngle, feature, "hole.includedAngle");
    return feature;
  }

  static function holes(document:Document, target:Feature, specs:Array<HoleSpec>):HolesFeature {
    return document.add(new HolesFeature(target, specs));
  }

  static function bindHolePosition(builder:DocumentBuilder,
      feature:HoleFeature,
      x:Dimension,
      y:Dimension,
      diameter:Dimension):Void {
    builder.bind(x, feature, "hole.x");
    builder.bind(y, feature, "hole.y");
    builder.bind(diameter, feature, "hole.diameter");
  }
}
