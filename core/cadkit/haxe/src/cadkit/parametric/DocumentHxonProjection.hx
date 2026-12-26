package cadkit.parametric;

import cadkit.parametric.DocumentHxonCompiler.FeatureEntry;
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
import std.expression.Evaluator;
import std.expression.Units;
import std.schema.Quantity;

typedef ProjectionResult = {
  final canApplyInPlace:Bool;
  final dirtyPaths:Array<String>;
  final dirtyBlockIds:Array<String>;
}

/**
 * Classifies dirty keys from `Evaluator.evaluatedKeys()` and applies editable parameter updates
 * in-place to live CadKit features so clean OCCT features stay cached.
 *
 * Typed `HxonPart` struct decoding is delegated directly to `Binding.editProjected`'s schema decoder
 * so adding fields or blocks to `parametric.schema.hxon` requires zero manual struct-copy boilerplate.
 */
@:allow(cadkit.parametric.DocumentHxon)
class DocumentHxonProjection {
  static function analyzeIncremental(entriesByPath:Map<String, FeatureEntry>,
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

    return {
      canApplyInPlace: canApplyInPlace,
      dirtyPaths: dirtyPaths,
      dirtyBlockIds: dirtyBlockIds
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

  static function readQuantity(evaluator:Evaluator, key:String):Quantity {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, dim)) if (dim != ""): new Quantity(amount, dim);
      case Ok(_): throw new ParametricError('Expected dimensional quantity for $key');
      case Err(message): throw new ParametricError(message);
    };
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
