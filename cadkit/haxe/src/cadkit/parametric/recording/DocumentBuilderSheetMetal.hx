package cadkit.parametric.recording;

import cadkit.parametric.Document;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sheetmetal.CornerJoin;
import cadkit.sheetmetal.CornerRelief;
import cadkit.sheetmetal.FlangePosition;
import cadkit.sheetmetal.HemSpec;
import cadkit.sheetmetal.LengthSpec;
import cadkit.sheetmetal.ReliefSizing;
import cadkit.sheetmetal.ReliefType;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetCornerFeature;
import cadkit.sheetmetal.SheetCutFeature;
import cadkit.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetHemFeature;
import cadkit.sheetmetal.SheetHolesFeature;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.SheetRipFeature;
import cadkit.sheetmetal.SheetSide;

/** Sheet-metal feature recording helpers for `DocumentBuilder`. */
@:allow(cadkit.parametric.recording.DocumentBuilder)
class DocumentBuilderSheetMetal {
  static function sheetBase(builder:DocumentBuilder,
      document:Document,
      source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      thickness:Null<Dimension>,
      side:SheetSide):SheetBaseFeature {
    var selectedStock = thickness == null ? stock : stock.withThickness(thickness.number());
    var feature = document.add(new SheetBaseFeature(source, selectedStock, side));
    if (thickness != null) builder.bind(thickness, feature, "sheet.thickness");
    return feature;
  }

  static function sheetCut(document:Document,
      source:SheetFeature,
      profile:ConstrainedSketchFeature,
      wall:Int,
      side:SheetSide):SheetCutFeature {
    return document.add(new SheetCutFeature(source, profile, wall, side));
  }

  static function sheetHoles(document:Document, source:SheetFeature, holes:Array<HoleSpec>):SheetHolesFeature {
    return document.add(new SheetHolesFeature(source, holes));
  }

  static function sheetRip(document:Document, source:SheetFeature, bend:Int):SheetRipFeature {
    return document.add(new SheetRipFeature(source, bend));
  }

  static function sheetCorner(builder:DocumentBuilder,
      document:Document,
      source:SheetFeature,
      first:SheetEdgeReference,
      second:SheetEdgeReference,
      gap:Dimension,
      relief:CornerRelief,
      reliefSize:Dimension,
      join:CornerJoin,
      overlap:Null<Dimension>):SheetCornerFeature {
    var feature = document.add(new SheetCornerFeature(source,
      first,
      second,
      join,
      gap.number(),
      overlap == null ? 0 : overlap.number(),
      relief,
      reliefSize.number()));
    builder.bind(gap, feature, "sheet.corner.gap");
    builder.bind(reliefSize, feature, "sheet.corner.relief-size");
    if (overlap != null) builder.bind(overlap, feature, "sheet.corner.overlap");
    return feature;
  }

  static function sheetHem(builder:DocumentBuilder,
      document:Document,
      source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      spec:HemSpec,
      length:Dimension,
      side:SheetSide):SheetHemFeature {
    var feature = document.add(new SheetHemFeature(source, edges, spec, length.number(), side));
    builder.bind(length, feature, "sheet.hem.length");
    return feature;
  }

  static function sheetEdgeFlange(builder:DocumentBuilder,
      document:Document,
      source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      length:Dimension,
      angle:Dimension,
      radius:Null<Dimension>,
      lengthSpec:LengthSpec,
      position:FlangePosition,
      offset:Float,
      gap1:Float,
      gap2:Float,
      extend1:Float,
      extend2:Float,
      reliefType:ReliefType,
      reliefSizing:ReliefSizing,
      reliefWidth:Float,
      reliefDepth:Float):SheetEdgeFlangeFeature {
    var feature = document.add(new SheetEdgeFlangeFeature(source,
      edges,
      length.number(),
      angle.number(),
      radius == null ? null : radius.number(),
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
    builder.bind(length, feature, "sheet.length");
    builder.bind(angle, feature, "sheet.angle");
    if (radius != null) builder.bind(radius, feature, "sheet.radius");
    return feature;
  }

  static function sheetFlange(builder:DocumentBuilder,
      document:Document,
      source:SheetFeature,
      edges:Array<SheetSelectedEdge>,
      length:Dimension,
      angle:Dimension,
      radius:Null<Dimension>,
      lengthSpec:LengthSpec,
      position:FlangePosition,
      offset:Float,
      gap1:Float,
      gap2:Float,
      extend1:Float,
      extend2:Float,
      reliefType:ReliefType,
      reliefSizing:ReliefSizing,
      reliefWidth:Float,
      reliefDepth:Float):SheetEdgeFlangeFeature {
    return sheetEdgeFlange(builder,
      document,
      source,
      [for (edge in edges) new SheetEdgeReference(edge.wall, edge.identity)],
      length,
      angle,
      radius,
      lengthSpec,
      position,
      offset,
      gap1,
      gap2,
      extend1,
      extend2,
      reliefType,
      reliefSizing,
      reliefWidth,
      reliefDepth);
  }
}
