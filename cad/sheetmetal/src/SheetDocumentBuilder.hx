package materia.cad.sheetmetal;

import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.Dimension;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import materia.cad.sheetmetal.SheetFlange.FlangeOptions;
import std.collections.ReadonlyArray;

/** Dimensioned corner closure parameters for `SheetDocumentBuilder.sheetCorner`. */
typedef SheetCornerDimensions = {
  gap:Dimension,
  relief:CornerRelief,
  reliefSize:Dimension,
  ?join:CornerJoin,
  ?overlap:Dimension
}

/** Static extension helpers adding sheet-metal feature builders to `DocumentBuilder`. */
class SheetDocumentBuilder {
  /** Base stock from one closed constrained-sketch region, with an optional shared thickness dimension. */
  public static function sheetBase(builder:DocumentBuilder,
      source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      ?thickness:Dimension,
      side:SheetSide = A):SheetBaseFeature {
    final selectedStock = thickness == null ? stock : stock.withThickness(thickness.number());
    final feature = builder.addFeature(SheetBaseFeature(source, selectedStock, side));
    if (thickness != null) builder.bindFeatureParameter(thickness, feature, "sheet.thickness");
    return feature;
  }

  /** Through-wall cut from an exact constrained sketch on the chosen sheet side. */
  public static function sheetCut(builder:DocumentBuilder,
      source:SheetFeature,
      profile:ConstrainedSketchFeature, wall:Int, side:SheetSide = A):SheetCutFeature {
    return builder.addFeature(SheetCutFeature(source, profile, wall, side));
  }

  /** Holes cut in the developed blank, on whichever walls each passes through square (see `SheetHolesFeature`). */
  public static function sheetHoles(builder:DocumentBuilder,
      source:SheetFeature, holes:ReadonlyArray<HoleSpec>):SheetHolesFeature {
    return builder.addFeature(SheetHolesFeature(source, holes));
  }

  /** Cut the child-side seam of one permanent bend without deleting its allowance strip. */
  public static function sheetRip(builder:DocumentBuilder, source:SheetFeature, bend:Int):SheetRipFeature {
    return builder.addFeature(SheetRipFeature(source, bend));
  }

  /** Close two graph-owned flange ends, with shared gap, relief and optional overlap dimensions. */
  public static function sheetCorner(builder:DocumentBuilder,
      source:SheetFeature,
      first:SheetEdgeReference,
      second:SheetEdgeReference,
      spec:SheetCornerDimensions):SheetCornerFeature {
    final overlap = spec.overlap;
    final feature = builder.addFeature(SheetCornerFeature(source,
      first,
      second,
      {
        join: spec.join ?? Gap,
        gap: spec.gap.number(),
        overlap: overlap?.number() ?? 0,
        relief: spec.relief,
        reliefSize: spec.reliefSize.number()
      }));
    builder.bindFeatureParameter(spec.gap, feature, "sheet.corner.gap");
    builder.bindFeatureParameter(spec.reliefSize, feature, "sheet.corner.relief-size");
    if (overlap != null) builder.bindFeatureParameter(overlap, feature, "sheet.corner.overlap");
    return feature;
  }

  /** Return hem on selected wall sides, with one shared straight-return dimension. */
  public static function sheetHem(builder:DocumentBuilder,
      source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      spec:HemSpec,
      length:Dimension,
      side:SheetSide = A):SheetHemFeature {
    final feature = builder.addFeature(SheetHemFeature(source, edges, spec, length.number(), side));
    builder.bindFeatureParameter(length, feature, "sheet.hem.length");
    return feature;
  }

  /** Flange selected wall sides, with shared length/angle dimensions and an optional explicit radius. */
  public static function sheetEdgeFlange(builder:DocumentBuilder,
      source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      length:Dimension,
      angle:Dimension,
      ?radius:Dimension,
      ?options:FlangeOptions):SheetEdgeFlangeFeature {
    final feature = builder.addFeature(SheetEdgeFlangeFeature(source,
      edges,
      length.number(),
      angle.number(),
      radius?.number(),
      options));
    builder.bindFeatureParameter(length, feature, "sheet.length");
    builder.bindFeatureParameter(angle, feature, "sheet.angle");
    if (radius != null) builder.bindFeatureParameter(radius, feature, "sheet.radius");
    return feature;
  }

  /** An edge flange on edges named by wall and outline identity (`sketch:e1`, `flange:tip`). */
  public static function sheetFlange(builder:DocumentBuilder,
      source:SheetFeature,
      edges:Array<SheetSelectedEdge>,
      length:Dimension,
      angle:Dimension,
      ?radius:Dimension,
      ?options:FlangeOptions):SheetEdgeFlangeFeature return sheetEdgeFlange(builder, source,
    [for (edge in edges) SheetEdgeReference(edge.wall, edge.identity)], length, angle, radius, options);
}
