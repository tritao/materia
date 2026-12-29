package materia.cad.sheetmetal;

import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonProjection;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartBody;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetBase;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetCorner;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetCut;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetFlange;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetHem;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetJog;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetRip;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HxonPartGraph;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.PartHxonExtension;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.sketch.FaceWorkplane;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.Svg;
import materia.material.MaterialLibrary;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Context;
import std.expression.Evaluator;
import std.schema.BlockHeader;
import std.schema.Schema;

/** Sheet-metal `.part.hxon` extension and flat-pattern helpers layered above `materia-cad`. */
class SheetHxon implements PartHxonExtension {
  static final instance = SheetHxon();
  static final KINDS:ReadonlyArray<String> = [
    "sheetBase",
    "sheetFlange",
    "sheetCut",
    "sheetHem",
    "sheetJog",
    "sheetRip",
    "sheetCorner"
  ];

  function new() {}

  /** Shared stateless `PartHxonExtension` implementation for `DocumentHxon.parse`. */
  public static function extension():PartHxonExtension return instance;

  /** Convenience single-element extension list for `DocumentHxon` / `HxonReferenceRepair`. */
  public static function extensions():Array<PartHxonExtension> return [instance];

  public function id():String return "cadkit.sheetmetal";

  public function blockKinds():Array<String> return KINDS.copy();

  /** Convenience wrapper parsing `.part.hxon` with sheet-metal blocks enabled. */
  public static function parse(source:String, ?schema:Schema, ?context:Context,
      ?onFailure:(String) -> Void):Result<DocumentHxon, String>
    return DocumentHxon.parse(source, schema, context, onFailure, [instance]);

  /** Active sheet-metal output feature (or upstream root sheet when followed by hole/cut booleans). */
  @:borrowed public static function sheetFeature(doc:DocumentHxon):Null<SheetFeature> {
    var cur:Null<Feature> = doc.document.displayedFeature();
    while (cur != null) {
      if (cur is SheetFeature) return cur;
      if (cur is BooleanFeature && cur.operation == BooleanOperation.Cut) {
        cur = cur.first;
      } else if (cur is PocketFeature) {
        cur = cur.target;
      } else {
        return null;
      }
    }
    return null;
  }

  /**
   * Fully developed sheet graph for a sheet-metal `.part.hxon` document, including any downstream
   * `hole` or `extrude (operation = "cut")` / `pocket` cutouts projected onto their penetrated walls.
   */
  public static function developedSheet(doc:DocumentHxon):Null<Sheet> {
    final displayed = doc.document.displayedFeature();
    if (displayed == null) return null;
    if (displayed is SheetFeature) return displayed.sheet();

    final ops:Array<Feature> = [];
    var cur:Null<Feature> = displayed;
    var rootSheet:Null<SheetFeature> = null;
    while (cur != null) {
      if (cur is SheetFeature) {
        rootSheet = cur;
        break;
      }
      if (cur is BooleanFeature && cur.operation == BooleanOperation.Cut) {
        ops.push(cur);
        cur = cur.first;
      } else if (cur is PocketFeature) {
        ops.push(cur);
        cur = cur.target;
      } else {
        return null;
      }
    }
    if (rootSheet == null) return null;

    var sheet = rootSheet.sheet().copy();
    ops.reverse();
    final evalCtx = EvaluationContext(doc.document);
    for (opIdx in 0...ops.length) {
      final feat = ops[opIdx];
      if (feat is BooleanFeature) {
        final tool = feat.second;
        if (tool is HoleFeature) {
          sheet = applyHoleToSheet(sheet, tool, evalCtx, opIdx);
        } else if (tool is ExtrudeFeature) {
          sheet = applyExtrudeCutToSheet(sheet, tool, evalCtx, opIdx);
        }
      } else if (feat is PocketFeature) {
        sheet = applyPocketCutToSheet(sheet, feat, evalCtx, opIdx);
      }
    }
    return sheet;
  }

  /** Developed flat pattern for the current sheet-metal output, or null for non-sheet parts. */
  public static function flatPattern(doc:DocumentHxon):Null<FlatPattern> {
    final model = developedSheet(doc);
    return model == null ? null : FlatPattern.of(model);
  }

  /** Owned 3D flat-pattern solid for sheet-metal parts; caller must close the returned shape. */
  public static function flatShape(doc:DocumentHxon):Null<Shape> {
    final model = developedSheet(doc);
    if (model == null) return null;
    return SheetSolid.build(model, model.flat());
  }

  /**
   * Export the developed flat pattern as DXF or SVG text.
   * When `separateCutoutsLayer` is `true` (default), inner cutouts are exported on layer `CUTOUTS`
   * alongside `OUTLINE`, `BEND_UP`, and `BEND_DOWN`.
   */
  public static function exportFlat(doc:DocumentHxon, svg:Bool = false,
      separateCutoutsLayer:Bool = true):String {
    final pattern = flatPattern(doc) ?? throw ParametricError("Part output is not a sheet-metal feature");
    final drawing = SheetDrawing.of(pattern, separateCutoutsLayer);
    return svg ? Svg.write(drawing) : Dxf.write(drawing);
  }

  public function materialId(doc:DocumentHxon):Null<String>
    return sheetFeature(doc)?.sheet()?.material?.id;

  public function compileBlock(kind:String, path:String, block:Block, part:HxonPart, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):Null<PartHxonBuildResult> {
    return switch kind {
      case "sheetBase":
        final data = findByBlock(part.sheetBase, part.body, b -> b.sheetBase, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetBase at $path');
        compileSheetBase(path, data, doc, mmPerUnit, compileRef);
      case "sheetFlange":
        final data = findByBlock(part.sheetFlange, part.body, b -> b.sheetFlange, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetFlange at $path');
        compileSheetFlange(path, data, doc, mmPerUnit, compileRef);
      case "sheetCut":
        final data = findByBlock(part.sheetCut, part.body, b -> b.sheetCut, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetCut at $path');
        compileSheetCut(path, data, doc, mmPerUnit, compileRef);
      case "sheetHem":
        final data = findByBlock(part.sheetHem, part.body, b -> b.sheetHem, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetHem at $path');
        compileSheetHem(path, data, doc, mmPerUnit, compileRef);
      case "sheetJog":
        final data = findByBlock(part.sheetJog, part.body, b -> b.sheetJog, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetJog at $path');
        compileSheetJog(path, data, doc, mmPerUnit, compileRef);
      case "sheetRip":
        final data = findByBlock(part.sheetRip, part.body, b -> b.sheetRip, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetRip at $path');
        compileSheetRip(path, data, doc, mmPerUnit, compileRef);
      case "sheetCorner":
        final data = findByBlock(part.sheetCorner, part.body, b -> b.sheetCorner, item -> item.header, block, path)
          ?? throw ParametricError('Missing sheetCorner at $path');
        compileSheetCorner(path, data, doc, mmPerUnit, compileRef);
      default:
        null;
    };
  }

  static function findByBlock<T>(topLevel:Array<T>, bodies:Array<HxonPartBody>, fromBody:(HxonPartBody) -> Array<T>,
      headerOf:(T) -> BlockHeader, block:Block, path:String):Null<T> {
    final all:Array<T> = [for (item in topLevel) item];
    for (body in bodies) {
      for (item in fromBody(body)) all.push(item);
    }
    final blockId = block.id;
    if (blockId != null) {
      for (item in all) {
        if (headerOf(item).id == blockId) return item;
      }
    }
    final parts = path.split("~");
    final basePath = parts[0];
    final ordinal = parts.length > 1 ? switch Int.parse(parts[parts.length - 1]) {
      case Ok(n) if (n > 0): n;
      default: 1;
    } : 1;
    var seen = 0;
    for (item in all) {
      if (headerPath(headerOf(item)) == basePath) {
        seen++;
        if (seen == ordinal) return item;
      }
    }
    return null;
  }

  static function headerPath(header:BlockHeader):String return HxonPartGraph.headerPath(header);

  function compileSheetBase(path:String, data:HxonPartSheetBase, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final src = compileRef(data.source, 'sheetBase "$path" source');
    final thickness = data.thickness.value / mmPerUnit;
    final bendRadiusOpt:Null<Float> = data.bend_radius == null ? null : data.bend_radius.value / mmPerUnit;
    final stock = buildSheetMaterial(data.material, thickness, data.k_factor, data.grain_angle?.value,
      bendRadiusOpt);
    final side = data.side == "B" ? SheetSide.B : SheetSide.A;
    final feat:Feature = if (src is ConstrainedSketchFeature) {
      doc.add(SheetBaseFeature(src, stock, side));
    } else if (src is SketchFeature || src is ProfileFeature) {
      doc.add(SheetSketchBaseFeature(src, stock, side));
    } else {
      throw ParametricError('sheetBase "$path" requires a constrained, sketch, or profile source');
    };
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
    final ref = SheetEdgeReference(data.wall, data.edge_id);
    if (data.radius != null && data.bend_radius != null
      && Math.abs(data.radius.value - data.bend_radius.value) > 1e-6) {
      throw ParametricError('sheetFlange "$path" cannot specify conflicting radius and bend_radius');
    }
    final radField = data.radius ?? data.bend_radius;
    final radiusVal:Null<Float> = radField == null ? null : radField.value / mmPerUnit;
    final feat = doc.add(SheetEdgeFlangeFeature(source, [ref],
      data.length.value / mmPerUnit,
      data.angle.value,
      radiusVal,
      {
        lengthSpec: parseLengthSpec(data.length_spec),
        position: parseFlangePosition(data.position),
        offset: data.offset.value / mmPerUnit,
        gap1: data.gap1.value / mmPerUnit,
        gap2: data.gap2.value / mmPerUnit,
        extend1: data.extend1.value / mmPerUnit,
        extend2: data.extend2.value / mmPerUnit,
        reliefType: parseReliefType(data.relief),
        reliefSizing: ReliefSizing.Absolute,
        reliefWidth: data.relief_width.value / mmPerUnit,
        reliefDepth: data.relief_depth.value / mmPerUnit
      }));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetCut(path:String, data:HxonPartSheetCut, doc:Document, _mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetCut "$path" source');
    final prof = compileRef(data.profile, 'sheetCut "$path" profile');
    final side = data.side == "B" ? SheetSide.B : SheetSide.A;
    final feat:Feature = if (prof is ConstrainedSketchFeature) {
      doc.add(SheetCutFeature(source, prof, data.wall, side));
    } else if (prof is SketchFeature || prof is ProfileFeature) {
      doc.add(SheetSketchCutFeature(source, prof, data.wall, side));
    } else {
      throw ParametricError('sheetCut "$path" profile requires a sketch, profile, or constrained sketch');
    };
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
    final ref = SheetEdgeReference(data.wall, data.edge_id);
    final effectiveType = data.style ?? data.type;
    final hemSpec:HemSpec = switch effectiveType {
      case "closed": HemSpec.Closed;
      case "open": HemSpec.Open(data.gap.value / mmPerUnit);
      case "teardrop": HemSpec.Teardrop(data.gap.value / mmPerUnit,
        data.radius == null ? null : data.radius.value / mmPerUnit);
      case other: throw ParametricError('Unknown hem type "$other"');
    };
    final baseSide = data.side == "B" ? SheetSide.B : SheetSide.A;
    final side = if (data.flip == true) {
      baseSide == SheetSide.A ? SheetSide.B : SheetSide.A;
    } else {
      baseSide;
    };
    final feat = doc.add(SheetHemFeature(source, [ref], hemSpec, data.length.value / mmPerUnit, side));
    return {
      header: data.header,
      outputFeature: feat,
      editableFeature: feat,
      isActive: data.active,
      isSolid: true
    };
  }

  function compileSheetJog(path:String, data:HxonPartSheetJog, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):PartHxonBuildResult {
    final source = sheetInput(compileRef, data.source, 'sheetJog "$path" source');
    final offset = data.offset.value / mmPerUnit;
    final heightVal = if (data.height != null) {
      data.height.value / mmPerUnit;
    } else if (data.length != null) {
      data.length.value / mmPerUnit;
    } else {
      0.0;
    };
    if (!Math.isFinite(heightVal) || heightVal <= 1e-6) {
      throw ParametricError('sheetJog "$path" requires positive height or length');
    }
    final radField = data.radius ?? data.bend_radius;
    final radiusOpt:Null<Float> = radField == null ? null : (radField.value / mmPerUnit);
    final bendDedOpt:Null<Float> = data.bend_deduction == null ? null : (data.bend_deduction.value / mmPerUnit);
    final side = data.side == "B" ? SheetSide.B : SheetSide.A;
    final ref = SheetEdgeReference(data.wall, data.edge_id);
    final feat = doc.add(SheetJogFeature(source, ref, {
      offset: offset,
      height: heightVal,
      angle: data.angle.value,
      radius: radiusOpt,
      side: side,
      bendDeduction: bendDedOpt
    }));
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
    final feat = doc.add(SheetRipFeature(source, data.bend));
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
    final first = SheetEdgeReference(data.first_wall, data.first_edge);
    final second = SheetEdgeReference(data.second_wall, data.second_edge);
    final feat = doc.add(SheetCornerFeature(source, first, second, {
      join: parseCornerJoin(data.join),
      gap: data.gap.value / mmPerUnit,
      overlap: data.overlap.value / mmPerUnit,
      relief: parseCornerRelief(data.relief),
      reliefSize: data.relief_size.value / mmPerUnit
    }));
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
    if (feature is SheetCutFeature) return feature.source;
    if (feature is SheetSketchCutFeature) return feature.source;
    if (feature is SheetRipFeature) return feature.source;
    if (feature is SheetCornerFeature) return feature.source;
    if (feature is SheetJogFeature) return feature.source;
    return null;
  }

  public function isEditableField(kind:String, fieldName:String):Bool return switch kind {
    case "sheetBase": fieldName == "thickness";
    case "sheetFlange": fieldName == "length" || fieldName == "angle" || fieldName == "radius"
      || fieldName == "bend_radius" || fieldName == "offset" || fieldName == "gap1" || fieldName == "gap2"
      || fieldName == "extend1" || fieldName == "extend2";
    case "sheetHem": fieldName == "length" || fieldName == "gap" || fieldName == "radius";
    case "sheetCorner": fieldName == "gap" || fieldName == "overlap" || fieldName == "relief_size";
    case "sheetJog": fieldName == "offset" || fieldName == "height" || fieldName == "length" || fieldName == "angle"
      || fieldName == "radius" || fieldName == "bend_radius";
    default: false;
  };

  public function applyDirtyParameters(kind:String, prefix:String, feature:Feature, evaluator:Evaluator,
      mmPerUnit:Float):Void {
    switch kind {
      case "sheetBase":
        if (feature is SheetBaseFeature) {
          feature.thickness.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".thickness", mmPerUnit));
        } else if (feature is SheetSketchBaseFeature) {
          feature.thickness.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".thickness", mmPerUnit));
        } else {
          throw ParametricError("expected sheetBase feature: " + prefix);
        }
      case "sheetFlange":
        final sf = feature as? SheetEdgeFlangeFeature
          ?? throw ParametricError("expected sheetFlange feature: " + prefix);
        sf.length.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".length", mmPerUnit));
        sf.angle.set(DocumentHxonProjection.requireAngle(evaluator, prefix + ".angle"));
        if (!sf.useMaterialRadius) {
          final radKey = evaluator.hasBinding(prefix + ".radius") ? (prefix + ".radius") : (prefix + ".bend_radius");
          sf.radius.set(DocumentHxonProjection.requireLength(evaluator, radKey, mmPerUnit));
        }
        sf.offset.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".offset", mmPerUnit));
        sf.gap1.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap1", mmPerUnit));
        sf.gap2.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap2", mmPerUnit));
        sf.extend1.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".extend1", mmPerUnit));
        sf.extend2.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".extend2", mmPerUnit));
      case "sheetHem":
        final sh = feature as? SheetHemFeature ?? throw ParametricError("expected sheetHem feature: " + prefix);
        sh.length.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".length", mmPerUnit));
        sh.gap?.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap", mmPerUnit));
        sh.radius?.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "sheetCorner":
        final sc = feature as? SheetCornerFeature
          ?? throw ParametricError("expected sheetCorner feature: " + prefix);
        sc.gap.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".gap", mmPerUnit));
        sc.overlap.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".overlap", mmPerUnit));
        sc.reliefSize.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".relief_size", mmPerUnit));
      case "sheetJog":
        final sj = feature as? SheetJogFeature
          ?? throw ParametricError("expected sheetJog feature: " + prefix);
        sj.offset.set(DocumentHxonProjection.requireLength(evaluator, prefix + ".offset", mmPerUnit));
        final hKey = evaluator.hasBinding(prefix + ".height") ? (prefix + ".height") : (prefix + ".length");
        sj.height.set(DocumentHxonProjection.requireLength(evaluator, hKey, mmPerUnit));
        sj.angle.set(DocumentHxonProjection.requireAngle(evaluator, prefix + ".angle"));
        if (!sj.useMaterialRadius) {
          final radKey = evaluator.hasBinding(prefix + ".radius") ? (prefix + ".radius") : (prefix + ".bend_radius");
          sj.radius.set(DocumentHxonProjection.requireLength(evaluator, radKey, mmPerUnit));
        }
      default:
    }
  }

  static function applyHoleToSheet(sheet:Sheet, hole:HoleFeature, ctx:EvaluationContext, opIdx:Int):Sheet {
    final targetShape = hole.target.currentShape();
    if (targetShape == null) return sheet;
    final holePlane = FaceWorkplane.resolve(targetShape, hole.selection, hole.xDirection, hole.offset, hole.flipped,
      ctx);
    final centre = holePlane.toWorld(Vector(hole.x.value, hole.y.value, 0.0));
    final axis = holePlane.normal.scale(-1.0);
    final radius = hole.diameter.value * 0.5;
    final isThrough = hole.mode == "through-all";
    final maxDepth = hole.depth.value;
    final folded = sheet.evaluate(sheet.folded());
    final thickness = sheet.thickness();
    var updated = sheet;
    for (wall in sheet.walls()) {
      final wp = folded.wall(wall.id).plane;
      final along = axis.dot(wp.normal);
      if (Math.abs(Math.abs(along) - 1.0) > 1e-6) continue;
      final z = wp.toLocal(centre).z;
      final s0 = -z / along;
      final s1 = (-thickness - z) / along;
      final low = Math.min(s0, s1);
      final high = Math.max(s0, s1);
      if (high <= -1e-6) continue;
      if (!isThrough && low > maxDepth + 1e-6) continue;
      final hit = wp.toLocal(centre.add(axis.scale(s0)));
      if (!wall.outline.contains(Vec2(hit.x, hit.y))) continue;
      final circleCenter = Vec2(hit.x, hit.y);
      final name = 'hxon-hole-$opIdx-w${wall.id}';
      final circleOutline = WallOutline([
        Segment.arc(circleCenter, radius, 0.0, Math.PI),
        Segment.arc(circleCenter, radius, Math.PI, Math.PI)
      ], null, [[
        name + ":a",
        name + ":b"
      ]]);
      updated = SheetCutGeometry.apply(updated, wall.id, circleOutline, name);
    }
    return updated;
  }

  static function applyExtrudeCutToSheet(sheet:Sheet, ext:ExtrudeFeature, ctx:EvaluationContext, opIdx:Int):Sheet {
    final src = ext.source;
    final srcPlane:Null<Plane> = if (src is SketchFeature) src.plane
      else if (src is ProfileFeature) src.plane
      else if (src is ConstrainedSketchFeature) src.workplaneForEvaluation(ctx)
      else null;
    if (srcPlane == null) return sheet;

    final dir = Vector(ext.x.value, ext.y.value, ext.z.value);
    final dirLen = dir.length();
    if (dirLen <= 1e-12) return sheet;
    final unitDir = dir.normalized();
    final isThrough = ext.throughAllTarget != null;
    final amt = ext.amount?.value ?? dirLen;
    final sMin = if (isThrough) Math.NEGATIVE_INFINITY
      else if (ext.symmetric) -amt * 0.5
      else if (ext.reversed) -amt
      else 0.0;
    final sMax = if (isThrough) Math.POSITIVE_INFINITY
      else if (ext.symmetric) amt * 0.5
      else if (ext.reversed) 0.0
      else amt;

    final folded = sheet.evaluate(sheet.folded());
    final thickness = sheet.thickness();
    var updated = sheet;
    for (wall in sheet.walls()) {
      final wp = folded.wall(wall.id).plane;
      if (Math.abs(srcPlane.normal.dot(wp.normal)) < 1.0 - 1e-6) continue;
      final along = unitDir.dot(wp.normal);
      if (Math.abs(along) < 1e-6) continue;
      final z0 = wp.toLocal(srcPlane.origin).z;
      final tA = -z0 / along;
      final tB = (-thickness - z0) / along;
      final wallLow = Math.min(tA, tB);
      final wallHigh = Math.max(tA, tB);
      if (wallHigh < sMin - 1e-6 || wallLow > sMax + 1e-6) continue;
      if (!isThrough && (wallLow < sMin - 1e-6 || wallHigh > sMax + 1e-6)) continue;
      final outline = extractCutOutline(src, wp, ctx);
      if (outline == null || !outlinesOverlap(wall.outline, outline)) continue;
      updated = SheetCutGeometry.apply(updated, wall.id, outline, 'hxon-extcut-$opIdx-w${wall.id}');
    }
    return updated;
  }

  static function applyPocketCutToSheet(sheet:Sheet, pocket:PocketFeature, ctx:EvaluationContext, opIdx:Int):Sheet {
    final src = pocket.profile;
    final srcPlane:Null<Plane> = if (src is SketchFeature) src.plane
      else if (src is ProfileFeature) src.plane
      else if (src is ConstrainedSketchFeature) src.workplaneForEvaluation(ctx)
      else null;
    if (srcPlane == null) return sheet;
    final folded = sheet.evaluate(sheet.folded());
    var updated = sheet;
    for (wall in sheet.walls()) {
      final wp = folded.wall(wall.id).plane;
      if (Math.abs(srcPlane.normal.dot(wp.normal)) < 1.0 - 1e-6) continue;
      final outline = extractCutOutline(src, wp, ctx);
      if (outline == null || !outlinesOverlap(wall.outline, outline)) continue;
      updated = SheetCutGeometry.apply(updated, wall.id, outline, 'hxon-pocket-$opIdx-w${wall.id}');
    }
    return updated;
  }

  static function extractCutOutline(src:Feature, targetPlane:Plane, ctx:EvaluationContext):Null<WallOutline> {
    if (src is SketchFeature) {
      return SheetProfile.fromPrimitive(src.resolvedPrimitive(), src.cutoutSpecs, src.plane, targetPlane);
    }
    if (src is ProfileFeature) {
      return SheetProfile.fromProfileFeature(src, targetPlane);
    }
    if (src is ConstrainedSketchFeature) {
      final geom = src.profileForEvaluation(ctx);
      final regions = geom.regions();
      if (regions.length != 1) return null;
      return SheetProfile.region(regions[0], geom.plane, targetPlane);
    }
    return null;
  }

  static function outlinesOverlap(wallOutline:WallOutline, cutOutline:WallOutline):Bool {
    final wb = SheetBounds();
    for (seg in wallOutline.loops()[0]) {
      for (pt in seg.extrema()) wb.include(Vector(pt.x, pt.y));
    }
    final cb = SheetBounds();
    for (seg in cutOutline.loops()[0]) {
      for (pt in seg.extrema()) cb.include(Vector(pt.x, pt.y));
    }
    return !(cb.maxX < wb.minX - 1e-6 || cb.minX > wb.maxX + 1e-6
      || cb.maxY < wb.minY - 1e-6 || cb.minY > wb.maxY + 1e-6);
  }

  static function sheetInput(compileRef:(key:String, owner:String) -> Feature, key:String,
      owner:String):SheetFeature {
    final source = compileRef(key, owner);
    final sheet = source as? SheetFeature;
    if (sheet == null) throw ParametricError('$owner requires a sheet feature source');
    return sheet;
  }

  static function buildSheetMaterial(materialId:String, thickness:Float, kFactor:Null<Float>,
      grainAngle:Null<Float>, bendRadiusOpt:Null<Float>):SheetMaterial {
    final customRatio:Null<Float> = bendRadiusOpt != null ? (bendRadiusOpt / thickness) : null;
    final def = MaterialLibrary.get(materialId);
    final defaults = def == null ? null : SheetMaterialCatalog.get(def.id);
    if (def != null && defaults != null) {
      final stock = SheetMaterial.fromDefinition(def, thickness, defaults.grain ? (grainAngle ?? 0.0) : null);
      if (kFactor == null && customRatio == null) return stock;
      final effRatio = customRatio ?? stock.defaultRadiusRatio;
      final effMin = (customRatio != null && stock.minRadiusRatio != null && customRatio < stock.minRadiusRatio)
        ? customRatio
        : stock.minRadiusRatio;
      return SheetMaterial(stock.id, thickness, {
        kFactors: kFactor != null ? KFactorTable([0], [kFactor]) : stock.kFactors,
        mechanical: stock.mechanical,
        defaultRadiusRatio: effRatio,
        minRadiusRatio: effMin,
        grainAngle: stock.grainAngle
      });
    }
    final k = kFactor ?? 0.44;
    final effRatio = customRatio ?? 1.0;
    final effMin = Math.min(0.5, effRatio);
    return SheetMaterial(materialId, thickness, {
      kFactors: KFactorTable([0], [k]),
      mechanical: def?.mechanical,
      defaultRadiusRatio: effRatio,
      minRadiusRatio: effMin,
      grainAngle: grainAngle
    });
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

  static function parseReliefType(value:String):ReliefType return switch value {
    case "rectangular": ReliefType.Rectangular;
    case "obround": ReliefType.Obround;
    default: ReliefType.None;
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
