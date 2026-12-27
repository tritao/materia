package cadkit.sheetmetal;

import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonProjection;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartBody;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetBase;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetCorner;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetFlange;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetHem;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetRip;
import cadkit.parametric.Feature;
import cadkit.parametric.HxonPartGraph;
import cadkit.parametric.ParametricError;
import cadkit.parametric.PartHxonExtension;
import cadkit.parametric.PartHxonExtension.PartHxonBuildResult;
import cadkit.parametric.features.ConstrainedSketchFeature;
import drawingkit.dxf.Dxf;
import drawingkit.dxf.Svg;
import materialkit.MaterialLibrary;
import materialkit.sheetmetal.KFactorTable;
import std.document.Block;
import std.expression.Context;
import std.expression.Evaluator;
import std.schema.BlockHeader;
import std.schema.Schema;

/** Sheet-metal `.part.hxon` extension and flat-pattern helpers layered above `cadkit`. */
class SheetHxon implements PartHxonExtension {
  static final instance = new SheetHxon();
  static final KINDS = ["sheetBase", "sheetFlange", "sheetHem", "sheetRip", "sheetCorner"];

  function new() {}

  /** Shared stateless `PartHxonExtension` implementation for `DocumentHxon.parse`. */
  public static function extension():PartHxonExtension return instance;

  /** Convenience single-element extension list for `DocumentHxon` / `HxonReferenceRepair`. */
  public static function extensions():Array<PartHxonExtension> return [instance];

  public function id():String return "cadkit.sheetmetal";

  public function blockKinds():Array<String> return KINDS;

  /** Convenience wrapper parsing `.part.hxon` with sheet-metal blocks enabled. */
  public static function parse(source:String, ?schema:Schema, ?context:Context,
      ?onFailure:(String) -> Void):Result<DocumentHxon, String>
    return DocumentHxon.parse(source, schema, context, onFailure, [instance]);

  /** Active sheet-metal output feature, or null when this part is not a sheet-metal part. */
  @:borrowed public static function sheetFeature(doc:DocumentHxon):Null<SheetFeature>
    return doc.document.displayedFeature() as? SheetFeature;

  /** Developed flat pattern for the current sheet-metal output, or null for non-sheet parts. */
  public static function flatPattern(doc:DocumentHxon):Null<FlatPattern> {
    final sheet = sheetFeature(doc);
    return sheet == null ? null : FlatPattern.of(sheet.sheet());
  }

  /** Owned 3D flat-pattern solid for sheet-metal parts; caller must close the returned shape. */
  public static function flatShape(doc:DocumentHxon):Null<Shape> {
    final sheet = sheetFeature(doc);
    if (sheet == null) return null;
    final model = sheet.sheet();
    return SheetSolid.build(model, model.flat());
  }

  /** Export the developed flat pattern as DXF or SVG text. */
  public static function exportFlat(doc:DocumentHxon, svg:Bool = false):String {
    final pattern = flatPattern(doc) ?? throw new ParametricError("Part output is not a sheet-metal feature");
    final drawing = SheetDrawing.of(pattern);
    return svg ? Svg.write(drawing) : Dxf.write(drawing);
  }

  public function materialId(doc:DocumentHxon):Null<String>
    return sheetFeature(doc)?.sheet()?.material?.id;

  public function compileBlock(kind:String, path:String, _block:Block, part:HxonPart, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):Null<PartHxonBuildResult> {
    return switch kind {
      case "sheetBase":
        final data = findByPath(part.sheetBase, part.body, b -> b.sheetBase, item -> item.header, path)
          ?? throw new ParametricError('Missing sheetBase at $path');
        compileSheetBase(path, data, doc, mmPerUnit, compileRef);
      case "sheetFlange":
        final data = findByPath(part.sheetFlange, part.body, b -> b.sheetFlange, item -> item.header, path)
          ?? throw new ParametricError('Missing sheetFlange at $path');
        compileSheetFlange(path, data, doc, mmPerUnit, compileRef);
      case "sheetHem":
        final data = findByPath(part.sheetHem, part.body, b -> b.sheetHem, item -> item.header, path)
          ?? throw new ParametricError('Missing sheetHem at $path');
        compileSheetHem(path, data, doc, mmPerUnit, compileRef);
      case "sheetRip":
        final data = findByPath(part.sheetRip, part.body, b -> b.sheetRip, item -> item.header, path)
          ?? throw new ParametricError('Missing sheetRip at $path');
        compileSheetRip(path, data, doc, mmPerUnit, compileRef);
      case "sheetCorner":
        final data = findByPath(part.sheetCorner, part.body, b -> b.sheetCorner, item -> item.header, path)
          ?? throw new ParametricError('Missing sheetCorner at $path');
        compileSheetCorner(path, data, doc, mmPerUnit, compileRef);
      default:
        null;
    };
  }

  static function findByPath<T>(topLevel:Array<T>, bodies:Array<HxonPartBody>, fromBody:(HxonPartBody) -> Array<T>,
      headerOf:(T) -> BlockHeader, path:String):Null<T> {
    for (item in topLevel) {
      if (headerPath(headerOf(item)) == path) return item;
    }
    for (body in bodies) {
      for (item in fromBody(body)) {
        if (headerPath(headerOf(item)) == path) return item;
      }
    }
    return null;
  }

  static function headerPath(header:BlockHeader):String return HxonPartGraph.headerPath(header);

  function compileSheetBase(path:String, data:HxonPartSheetBase, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final sketch = compileRef(data.source, 'sheetBase "$path" source') as? ConstrainedSketchFeature
      ?? throw new ParametricError('sheetBase "$path" requires a constrained sketch source');
    final stock = buildSheetMaterial(data.material, data.thickness.value / mmPerUnit, data.k_factor,
      data.grain_angle?.value);
    final side = data.side == "B" ? SheetSide.B : SheetSide.A;
    final feat = doc.add(new SheetBaseFeature(sketch, stock, side));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetFlange(path:String, data:HxonPartSheetFlange, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetFlange "$path" source');
    final ref = new SheetEdgeReference(data.wall, data.edge_id);
    final radiusVal:Null<Float> = data.radius == null ? null : data.radius.value / mmPerUnit;
    final feat = doc.add(new SheetEdgeFlangeFeature(source, [ref],
      data.length.value / mmPerUnit,
      data.angle.value,
      radiusVal,
      parseLengthSpec(data.length_spec),
      parseFlangePosition(data.position),
      data.offset.value / mmPerUnit,
      data.gap1.value / mmPerUnit,
      data.gap2.value / mmPerUnit,
      data.extend1.value / mmPerUnit,
      data.extend2.value / mmPerUnit));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetHem(path:String, data:HxonPartSheetHem, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetHem "$path" source');
    final ref = new SheetEdgeReference(data.wall, data.edge_id);
    final hemSpec:HemSpec = switch data.type {
      case "closed": HemSpec.Closed;
      case "open": HemSpec.Open(data.gap.value / mmPerUnit);
      case "teardrop": HemSpec.Teardrop(data.gap.value / mmPerUnit,
        data.radius == null ? null : data.radius.value / mmPerUnit);
      case other: throw new ParametricError('Unknown hem type "$other"');
    };
    final side = data.side == "B" ? SheetSide.B : SheetSide.A;
    final feat = doc.add(new SheetHemFeature(source, [ref], hemSpec, data.length.value / mmPerUnit, side));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetRip(path:String, data:HxonPartSheetRip, doc:Document, _mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetRip "$path" source');
    final feat = doc.add(new SheetRipFeature(source, data.bend));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetCorner(path:String, data:HxonPartSheetCorner, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetCorner "$path" source');
    final first = new SheetEdgeReference(data.first_wall, data.first_edge);
    final second = new SheetEdgeReference(data.second_wall, data.second_edge);
    final feat = doc.add(new SheetCornerFeature(source, first, second,
      parseCornerJoin(data.join),
      data.gap.value / mmPerUnit,
      data.overlap.value / mmPerUnit,
      parseCornerRelief(data.relief),
      data.relief_size.value / mmPerUnit));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  public function baseSolid(feature:Feature):Null<Feature> {
    if (feature is SheetEdgeFeature) return feature.source;
    if (feature is SheetRipFeature) return feature.source;
    if (feature is SheetCornerFeature) return feature.source;
    return null;
  }

  public function isEditableField(kind:String, fieldName:String):Bool return switch kind {
    case "sheetBase": fieldName == "thickness";
    case "sheetFlange": fieldName == "length" || fieldName == "angle" || fieldName == "radius"
      || fieldName == "offset" || fieldName == "gap1" || fieldName == "gap2" || fieldName == "extend1"
      || fieldName == "extend2";
    case "sheetHem": fieldName == "length" || fieldName == "gap" || fieldName == "radius";
    case "sheetCorner": fieldName == "gap" || fieldName == "overlap" || fieldName == "relief_size";
    default: false;
  };

  public function applyDirtyParameters(kind:String, prefix:String, feature:Feature, evaluator:Evaluator,
      mmPerUnit:Float):Void {
    switch kind {
      case "sheetBase":
        final sb = feature as? SheetBaseFeature ?? throw new ParametricError("expected sheetBase feature: " + prefix);
        sb.thickness.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".thickness", mmPerUnit));
      case "sheetFlange":
        final sf = feature as? SheetEdgeFlangeFeature
          ?? throw new ParametricError("expected sheetFlange feature: " + prefix);
        sf.length.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".length", mmPerUnit));
        sf.angle.set(DocumentHxonProjection.requireAngle(evaluator, prefix + ".angle"));
        if (!sf.useMaterialRadius)
          sf.radius.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".radius", mmPerUnit));
        sf.offset.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".offset", mmPerUnit));
        sf.gap1.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap1", mmPerUnit));
        sf.gap2.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap2", mmPerUnit));
        sf.extend1.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".extend1", mmPerUnit));
        sf.extend2.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".extend2", mmPerUnit));
      case "sheetHem":
        final sh = feature as? SheetHemFeature ?? throw new ParametricError("expected sheetHem feature: " + prefix);
        sh.length.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".length", mmPerUnit));
        sh.gap?.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap", mmPerUnit));
        sh.radius?.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "sheetCorner":
        final sc = feature as? SheetCornerFeature
          ?? throw new ParametricError("expected sheetCorner feature: " + prefix);
        sc.gap.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap", mmPerUnit));
        sc.overlap.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".overlap", mmPerUnit));
        sc.reliefSize.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".relief_size", mmPerUnit));
      default:
    }
  }

  static function sheetInput(compileRef:(key:String, owner:String) -> Feature, key:String,
      owner:String):SheetFeature {
    final source = compileRef(key, owner);
    final sheet = source as? SheetFeature;
    if (sheet == null) throw new ParametricError('$owner requires a sheet feature source');
    return sheet;
  }

  static function buildSheetMaterial(materialId:String, thickness:Float, kFactor:Null<Float>,
      grainAngle:Null<Float>):SheetMaterial {
    final def = MaterialLibrary.get(materialId);
    if (def != null && def.sheet != null) {
      final stock = SheetMaterial.fromDefinition(def, thickness, def.sheet.grain ? (grainAngle ?? 0.0) : null);
      if (kFactor == null) return stock;
      return new SheetMaterial(stock.id, thickness, new KFactorTable([0], [kFactor]), null, stock.mechanical,
        stock.defaultRadiusRatio, stock.minRadiusRatio, stock.grainAngle);
    }
    final k = kFactor ?? 0.44;
    return new SheetMaterial(materialId, thickness, new KFactorTable([0], [k]), null,
      def?.mechanical, 1.0, 0.5, grainAngle);
  }

  static function parseLengthSpec(value:String):LengthSpec return switch value {
    case "outer-sharp": LengthSpec.OuterSharp;
    case "inner-sharp": LengthSpec.InnerSharp;
    case "tangential": LengthSpec.Tangential;
    default: LengthSpec.Leg;
  };

  static function parseFlangePosition(value:String):FlangePosition return switch value {
    case "material-inside": FlangePosition.MaterialInside;
    case "material-outside": FlangePosition.MaterialOutside;
    case "offset": FlangePosition.Offset;
    default: FlangePosition.BendOutside;
  };

  static function parseCornerJoin(value:String):CornerJoin return switch value {
    case "overlap-first": CornerJoin.OverlapFirst;
    case "overlap-second": CornerJoin.OverlapSecond;
    default: CornerJoin.Gap;
  };

  static function parseCornerRelief(value:String):CornerRelief return switch value {
    case "square": CornerRelief.Square;
    default: CornerRelief.Round;
  };
}
