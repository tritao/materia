package cadkit.parametric;

import cadkit.parametric.DocumentHxonCompiler.FeatureEntry;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartBlock;
import cadkit.parametric.DocumentHxonSchema.HxonPartBody;
import cadkit.parametric.DocumentHxonSchema.HxonPartChamfer;
import cadkit.parametric.DocumentHxonSchema.HxonPartCylinder;
import cadkit.parametric.DocumentHxonSchema.HxonPartExtrude;
import cadkit.parametric.DocumentHxonSchema.HxonPartFillet;
import cadkit.parametric.DocumentHxonSchema.HxonPartHole;
import cadkit.parametric.DocumentHxonSchema.HxonPartParam;
import cadkit.parametric.DocumentHxonSchema.HxonPartRevolve;
import cadkit.parametric.DocumentHxonSchema.HxonPartSketch;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetCornerFeature;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetHemFeature;
import spatialkit.Millimetres;
import spatialkit.Radians;
import std.expression.Evaluator;
import std.expression.Units;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.Quantity;

typedef ProjectionResult = {
  final canApplyInPlace:Bool;
  final dirtyPaths:Array<String>;
  final dirtyBlockIds:Array<String>;
  final projected:Null<HxonPart>;
}

@:allow(cadkit.parametric.DocumentHxon)
class DocumentHxonProjection {
  static function projectIncremental(part:HxonPart, entriesByPath:Map<String, FeatureEntry>,
      hasProjections:Bool, evaluator:Evaluator):ProjectionResult {
    final evaluated = evaluator.evaluatedKeys();
    final dirtyFieldsByPath = new Map<String, Map<String, Bool>>();
    // A changed solid can make a selector ambiguous. Resolve against the new
    // shape just as opening the edited file would, before publishing it.
    var canApplyInPlace = !hasProjections;
    for (key in evaluated) {
      final pair = key.splitOnceLast(".");
      if (pair == null || pair.before == "") {
        canApplyInPlace = false;
        continue;
      }
      final prefix = pair.before;
      final fieldName = pair.after;
      var fieldSet = dirtyFieldsByPath.get(prefix);
      if (fieldSet == null) {
        fieldSet = new Map<String, Bool>();
        dirtyFieldsByPath.set(prefix, fieldSet);
      }
      fieldSet.set(fieldName, true);

      if (prefix.startsWith("param.")) continue;
      final entry = entriesByPath.get(prefix);
      if (entry == null || !isEditableParameterField(entry.kind, fieldName)) {
        canApplyInPlace = false;
      }
    }

    final dirtyPaths:Array<String> = [];
    final dirtyBlockIds:Array<String> = [];
    for (prefix in dirtyFieldsByPath.keys()) {
      final entry = entriesByPath.get(prefix);
      if (entry == null) continue;
      dirtyPaths.push(prefix);
      final id = entry.blockId;
      if (id != null) dirtyBlockIds.push(id);
    }

    if (!canApplyInPlace) {
      return {
        canApplyInPlace: false,
        dirtyPaths: dirtyPaths,
        dirtyBlockIds: dirtyBlockIds,
        projected: null
      };
    }

    final projected = projectPartStruct(part, evaluator, dirtyFieldsByPath);
    return {
      canApplyInPlace: projected != null,
      dirtyPaths: dirtyPaths,
      dirtyBlockIds: dirtyBlockIds,
      projected: projected
    };
  }

  static function isEditableParameterField(kind:String, fieldName:String):Bool {
    return switch kind {
      case "block": fieldName == "x" || fieldName == "y" || fieldName == "z";
      case "sketch": fieldName == "width" || fieldName == "height" || fieldName == "radius";
      case "cylinder": fieldName == "radius" || fieldName == "from" || fieldName == "to";
      case "extrude": fieldName == "amount";
      case "revolve": fieldName == "angle" || fieldName == "origin_x" || fieldName == "origin_y"
        || fieldName == "origin_z";
      case "hole": fieldName == "x" || fieldName == "y" || fieldName == "diameter" || fieldName == "depth"
        || fieldName == "recess_diameter" || fieldName == "recess_depth" || fieldName == "included_angle";
      case "fillet": fieldName == "radius";
      case "chamfer": fieldName == "distance";
      case "sheetBase": fieldName == "thickness";
      case "sheetFlange": fieldName == "length" || fieldName == "angle" || fieldName == "radius"
        || fieldName == "offset" || fieldName == "gap1" || fieldName == "gap2" || fieldName == "extend1"
        || fieldName == "extend2";
      case "sheetHem": fieldName == "length" || fieldName == "gap" || fieldName == "radius";
      case "sheetCorner": fieldName == "gap" || fieldName == "overlap" || fieldName == "relief_size";
      default: false;
    };
  }

  static function applyDirtyFeatureParameters(entry:FeatureEntry, evaluator:Evaluator, mmPerUnit:Float):Void {
    final prefix = entry.path;
    final feature = entry.editableFeature;
    switch entry.kind {
      case "block":
        final blockFeature = feature as? BlockFeature ?? throw new ParametricError("expected block feature: " + prefix);
        blockFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        blockFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        blockFeature.z.set(requireLength(evaluator, prefix + ".z", mmPerUnit));
      case "sketch":
        final sketchFeature = feature as? SketchFeature
          ?? throw new ParametricError("expected sketch feature: " + prefix);
        sketchFeature.width.set(requireLength(evaluator, prefix + ".width", mmPerUnit));
        sketchFeature.height.set(requireLength(evaluator, prefix + ".height", mmPerUnit));
        final radiusParam = sketchFeature.radius;
        if (radiusParam != null) radiusParam.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "cylinder":
        final cylFeature = feature as? CylinderAlongFeature
          ?? throw new ParametricError("expected cylinder feature: " + prefix);
        cylFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
        cylFeature.from.set(requireLength(evaluator, prefix + ".from", mmPerUnit));
        cylFeature.to.set(requireLength(evaluator, prefix + ".to", mmPerUnit));
      case "extrude":
        final amt:Null<Parameter> = if (feature is PocketFeature) feature.depth
          else if (feature is ExtrudeFeature) feature.amount
          else throw new ParametricError("expected extrude or pocket feature: " + prefix);
        if (amt != null) amt.set(requireLength(evaluator, prefix + ".amount", mmPerUnit));
      case "revolve":
        final revFeature = feature as? RevolveFeature
          ?? throw new ParametricError("expected revolve feature: " + prefix);
        revFeature.angle.set(requireAngle(evaluator, prefix + ".angle"));
        revFeature.originX.set(requireLength(evaluator, prefix + ".origin_x", mmPerUnit));
        revFeature.originY.set(requireLength(evaluator, prefix + ".origin_y", mmPerUnit));
        revFeature.originZ.set(requireLength(evaluator, prefix + ".origin_z", mmPerUnit));
      case "hole":
        final holeFeature = feature as? HoleFeature ?? throw new ParametricError("expected hole feature: " + prefix);
        holeFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        holeFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        holeFeature.diameter.set(requireLength(evaluator, prefix + ".diameter", mmPerUnit));
        holeFeature.depth.set(requireLength(evaluator, prefix + ".depth", mmPerUnit));
        holeFeature.recessDiameter.set(requireLength(evaluator, prefix + ".recess_diameter", mmPerUnit));
        holeFeature.recessDepth.set(requireLength(evaluator, prefix + ".recess_depth", mmPerUnit));
        holeFeature.includedAngle.set(requireAngle(evaluator, prefix + ".included_angle"));
      case "fillet":
        final filletFeature = feature as? FilletFeature
          ?? throw new ParametricError("expected fillet feature: " + prefix);
        filletFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "chamfer":
        final chamferFeature = feature as? ChamferFeature
          ?? throw new ParametricError("expected chamfer feature: " + prefix);
        chamferFeature.distance.set(requireLength(evaluator, prefix + ".distance", mmPerUnit));
      case "sheetBase":
        final sb = feature as? SheetBaseFeature ?? throw new ParametricError("expected sheetBase feature: " + prefix);
        sb.thickness.set(requireLength(evaluator, prefix + ".thickness", mmPerUnit));
      case "sheetFlange":
        final sf = feature as? SheetEdgeFlangeFeature
          ?? throw new ParametricError("expected sheetFlange feature: " + prefix);
        sf.length.set(requireLength(evaluator, prefix + ".length", mmPerUnit));
        sf.angle.set(requireAngle(evaluator, prefix + ".angle"));
        if (!sf.useMaterialRadius) sf.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
        sf.offset.set(requireLength(evaluator, prefix + ".offset", mmPerUnit));
        sf.gap1.set(requireLength(evaluator, prefix + ".gap1", mmPerUnit));
        sf.gap2.set(requireLength(evaluator, prefix + ".gap2", mmPerUnit));
        sf.extend1.set(requireLength(evaluator, prefix + ".extend1", mmPerUnit));
        sf.extend2.set(requireLength(evaluator, prefix + ".extend2", mmPerUnit));
      case "sheetHem":
        final sh = feature as? SheetHemFeature ?? throw new ParametricError("expected sheetHem feature: " + prefix);
        sh.length.set(requireLength(evaluator, prefix + ".length", mmPerUnit));
        if (sh.gap != null) sh.gap.set(requireLength(evaluator, prefix + ".gap", mmPerUnit));
        if (sh.radius != null) sh.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "sheetCorner":
        final sc = feature as? SheetCornerFeature
          ?? throw new ParametricError("expected sheetCorner feature: " + prefix);
        sc.gap.set(requireLength(evaluator, prefix + ".gap", mmPerUnit));
        sc.overlap.set(requireLength(evaluator, prefix + ".overlap", mmPerUnit));
        sc.reliefSize.set(requireLength(evaluator, prefix + ".relief_size", mmPerUnit));
      default:
    }
  }

  static function projectPartStruct(prev:HxonPart,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):Null<HxonPart> {
    try {
      return new HxonPart(prev.header,
        prev.length_unit,
        prev.output,
        prev.material,
        prev.description,
        [for (p in prev.param) projectParam(p, evaluator, dirty)],
        prev.datumPlane,
        prev.datumAxis,
        [for (b in prev.body) projectBody(b, evaluator, dirty)],
        [for (s in prev.sketch) projectSketch(s, evaluator, dirty)],
        prev.constrained,
        prev.profile,
        [for (b in prev.block) projectBlock(b, evaluator, dirty)],
        [for (c in prev.cylinder) projectCylinder(c, evaluator, dirty)],
        [for (e in prev.extrude) projectExtrude(e, evaluator, dirty)],
        [for (r in prev.revolve) projectRevolve(r, evaluator, dirty)],
        [for (h in prev.hole) projectHole(h, evaluator, dirty)],
        [for (f in prev.fillet) projectFillet(f, evaluator, dirty)],
        [for (c in prev.chamfer) projectChamfer(c, evaluator, dirty)],
        prev.boolean, prev.linearPattern, prev.circularPattern, prev.mirror, prev.shell, prev.draft, prev.sweep,
        prev.loft, prev.sheetBase, prev.sheetFlange, prev.sheetHem, prev.sheetRip, prev.sheetCorner, prev.port,
        prev.pinnedAsset, prev.facet);
    } catch (_:Exception) {
      return null;
    }
  }

  static function projectBody(prev:HxonPartBody,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartBody {
    return new HxonPartBody(prev.header,
      prev.output,
      prev.active,
      prev.datumPlane,
      prev.datumAxis,
      [for (s in prev.sketch) projectSketch(s, evaluator, dirty)],
      prev.constrained,
      prev.profile,
      [for (b in prev.block) projectBlock(b, evaluator, dirty)],
      [for (c in prev.cylinder) projectCylinder(c, evaluator, dirty)],
      [for (e in prev.extrude) projectExtrude(e, evaluator, dirty)],
      [for (r in prev.revolve) projectRevolve(r, evaluator, dirty)],
      [for (h in prev.hole) projectHole(h, evaluator, dirty)],
      [for (f in prev.fillet) projectFillet(f, evaluator, dirty)],
      [for (c in prev.chamfer) projectChamfer(c, evaluator, dirty)],
      prev.boolean, prev.linearPattern, prev.circularPattern, prev.mirror, prev.shell, prev.draft, prev.sweep,
      prev.loft, prev.sheetBase, prev.sheetFlange, prev.sheetHem, prev.sheetRip, prev.sheetCorner);
  }

  static function projectParam(prev:HxonPartParam,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartParam {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartParam(prev.header,
      prev.value == null ? null : readJsonValue(evaluator, prefix + ".value"),
      prev.number == null ? null : readFloat(evaluator, prefix + ".number"),
      prev.description,
      prev.export,
      prev.min,
      prev.max,
      prev.choices);
  }

  static function projectSketch(prev:HxonPartSketch,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartSketch {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartSketch(prev.header,
      prev.profile,
      requireMillimetres(evaluator, prefix + ".width"),
      requireMillimetres(evaluator, prefix + ".height"),
      requireMillimetres(evaluator, prefix + ".radius"),
      prev.plane,
      prev.datum_plane,
      prev.x,
      prev.y,
      prev.z,
      prev.active);
  }

  static function projectBlock(prev:HxonPartBlock,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartBlock {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartBlock(prev.header,
      requireMillimetres(evaluator, prefix + ".x"),
      requireMillimetres(evaluator, prefix + ".y"),
      requireMillimetres(evaluator, prefix + ".z"),
      prev.align,
      prev.active);
  }

  static function projectCylinder(prev:HxonPartCylinder,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartCylinder {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartCylinder(prev.header,
      requireMillimetres(evaluator, prefix + ".radius"),
      requireMillimetres(evaluator, prefix + ".from"),
      requireMillimetres(evaluator, prefix + ".to"),
      prev.origin_x,
      prev.origin_y,
      prev.origin_z,
      prev.axis,
      prev.datum_axis,
      prev.active);
  }

  static function projectExtrude(prev:HxonPartExtrude,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartExtrude {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartExtrude(prev.header,
      prev.operation,
      prev.source,
      requireMillimetres(evaluator, prefix + ".amount"),
      prev.direction,
      prev.reversed,
      prev.symmetric,
      prev.active);
  }

  static function projectRevolve(prev:HxonPartRevolve,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartRevolve {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartRevolve(prev.header,
      prev.source,
      requireRadians(evaluator, prefix + ".angle"),
      requireMillimetres(evaluator, prefix + ".origin_x"),
      requireMillimetres(evaluator, prefix + ".origin_y"),
      requireMillimetres(evaluator, prefix + ".origin_z"),
      prev.axis,
      prev.datum_axis,
      prev.active);
  }

  static function projectHole(prev:HxonPartHole,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartHole {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartHole(prev.header,
      prev.target,
      prev.style,
      prev.mode,
      requireMillimetres(evaluator, prefix + ".x"),
      requireMillimetres(evaluator, prefix + ".y"),
      requireMillimetres(evaluator, prefix + ".diameter"),
      requireMillimetres(evaluator, prefix + ".depth"),
      requireMillimetres(evaluator, prefix + ".recess_diameter"),
      requireMillimetres(evaluator, prefix + ".recess_depth"),
      requireRadians(evaluator, prefix + ".included_angle"),
      prev.face_axis,
      prev.face_position,
      prev.face_name,
      prev.cut,
      prev.active);
  }

  static function projectFillet(prev:HxonPartFillet,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartFillet {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartFillet(prev.header,
      prev.source,
      requireMillimetres(evaluator, prefix + ".radius"),
      prev.edge_geometry,
      prev.edge_name,
      prev.edge_parallel,
      prev.edge_position,
      prev.edge_axis,
      prev.expected_count,
      prev.active,
      prev.edge);
  }

  static function projectChamfer(prev:HxonPartChamfer,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxonPartChamfer {
    final prefix = DocumentHxonCompiler.headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxonPartChamfer(prev.header,
      prev.source,
      requireMillimetres(evaluator, prefix + ".distance"),
      prev.edge_geometry,
      prev.edge_name,
      prev.edge_parallel,
      prev.edge_position,
      prev.edge_axis,
      prev.expected_count,
      prev.active,
      prev.edge);
  }

  static function readJsonValue(evaluator:Evaluator, key:String):JsonValue {
    return switch evaluator.resolve(key) {
      case Ok(Nil): JsonValue.Null;
      case Ok(Boolean(b)): JsonValue.Bool(b);
      case Ok(Text(s)): JsonValue.Text(s);
      case Ok(Number(amount, dim)) if (dim != ""):
        JsonValue.Object(JsonObject.of([
          new JsonField("amount", JsonValue.Number(amount)),
          new JsonField("dimension", JsonValue.Text(dim))
        ]));
      case Ok(Number(amount, _)):
        JsonValue.Number(amount);
      case Ok(_): throw new ParametricError('Unsupported param value for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function readQuantity(evaluator:Evaluator, key:String):Quantity {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, dim)) if (dim != ""): new Quantity(amount, dim);
      case Ok(_): throw new ParametricError('Expected dimensional quantity for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function readFloat(evaluator:Evaluator, key:String):Float {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, "")): amount;
      case Ok(_): throw new ParametricError('Expected scalar number for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function requireMillimetres(evaluator:Evaluator, key:String):Millimetres {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.LENGTH)
      throw new ParametricError('Expected length quantity for $key, got ${q.dimension}');
    return Millimetres.of(q.amount);
  }

  static function requireRadians(evaluator:Evaluator, key:String):Radians {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.ANGLE)
      throw new ParametricError('Expected angle quantity for $key, got ${q.dimension}');
    return Radians.of(q.amount);
  }

  static function requireLength(evaluator:Evaluator, key:String, mmPerUnit:Float):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.LENGTH)
      throw new ParametricError('Expected length quantity for $key, got ${q.dimension}');
    return q.amount / mmPerUnit;
  }

  static function requireAngle(evaluator:Evaluator, key:String):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.ANGLE)
      throw new ParametricError('Expected angle quantity for $key, got ${q.dimension}');
    return q.amount;
  }
}
