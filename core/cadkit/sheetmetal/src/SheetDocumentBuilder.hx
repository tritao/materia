package cadkit.sheetmetal;

import cadkit.parametric.HoleSpec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.recording.Dimension;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import std.collections.ReadonlyArray;

/** Static extension helpers adding sheet-metal feature builders to `DocumentBuilder`. */
class SheetDocumentBuilder {
  /** Base stock from one closed constrained-sketch region, with an optional shared thickness dimension. */
  public static function sheetBase(builder:DocumentBuilder,
      source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      ?thickness:Dimension,
      side:SheetSide = A):SheetBaseFeature {
    var selectedStock = thickness == null ? stock : stock.withThickness(thickness.number());
    var feature = builder.addFeature(new SheetBaseFeature(source, selectedStock, side));
    if (thickness != null) builder.bindFeatureParameter(thickness, feature, "sheet.thickness");
    return feature;
  }

  /** Through-wall cut from an exact constrained sketch on the chosen sheet side. */
  public static function sheetCut(builder:DocumentBuilder,
      source:SheetFeature,
      profile:ConstrainedSketchFeature, wall:Int, side:SheetSide = A):SheetCutFeature {
    return builder.addFeature(new SheetCutFeature(source, profile, wall, side));
  }

  /** Holes cut in the developed blank, on whichever walls each passes through square (see `SheetHolesFeature`). */
  public static function sheetHoles(builder:DocumentBuilder,
      source:SheetFeature, holes:ReadonlyArray<HoleSpec>):SheetHolesFeature {
    return builder.addFeature(new SheetHolesFeature(source, holes));
  }

  /** Cut the child-side seam of one permanent bend without deleting its allowance strip. */
  public static function sheetRip(builder:DocumentBuilder, source:SheetFeature, bend:Int):SheetRipFeature {
    return builder.addFeature(new SheetRipFeature(source, bend));
  }

  /** Close two graph-owned flange ends, with shared gap, relief and optional overlap dimensions. */
  public static function sheetCorner(builder:DocumentBuilder,
      source:SheetFeature,
      first:SheetEdgeReference,
      second:SheetEdgeReference,
      gap:Dimension,
      relief:CornerRelief,
      reliefSize:Dimension,
      join:CornerJoin = Gap,
      ?overlap:Dimension):SheetCornerFeature {
    var feature = builder.addFeature(new SheetCornerFeature(source,
      first,
      second,
      join,
      gap.number(),
      overlap?.number() ?? 0,
      relief,
      reliefSize.number()));
    builder.bindFeatureParameter(gap, feature, "sheet.corner.gap");
    builder.bindFeatureParameter(reliefSize, feature, "sheet.corner.relief-size");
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
    var feature = builder.addFeature(new SheetHemFeature(source, edges, spec, length.number(), side));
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
      lengthSpec:LengthSpec = Leg,
      position:FlangePosition = BendOutside,
      offset:Float = 0,
      gap1:Float = 0,
      gap2:Float = 0,
      extend1:Float = 0,
      extend2:Float = 0,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidth:Float = 0,
      reliefDepth:Float = 0):SheetEdgeFlangeFeature {
    var feature = builder.addFeature(new SheetEdgeFlangeFeature(source,
      edges,
      length.number(),
      angle.number(),
      radius?.number(),
      lengthSpec,
      position,
      offset,
      gap1,
      gap2,
      extend1,
      extend2,
      null,
      null,
      reliefType,
      reliefSizing,
      reliefWidth,
      reliefDepth));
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
      lengthSpec:LengthSpec = Leg,
      position:FlangePosition = BendOutside,
      offset:Float = 0,
      gap1:Float = 0,
      gap2:Float = 0,
      extend1:Float = 0,
      extend2:Float = 0,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidth:Float = 0,
      reliefDepth:Float = 0):SheetEdgeFlangeFeature return sheetEdgeFlange(builder, source,
    [for (edge in edges) new SheetEdgeReference(edge.wall, edge.identity)], length, angle, radius,
    lengthSpec, position, offset, gap1, gap2, extend1,
    extend2, reliefType, reliefSizing, reliefWidth, reliefDepth);
}
