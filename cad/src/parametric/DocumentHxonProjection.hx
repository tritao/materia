package materia.cad.parametric;

import materia.cad.parametric.DocumentHxonCompiler.FeatureEntry;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.SketchFeature;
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
class DocumentHxonProjection {
  internal static function analyzeIncremental(entriesByPath:Map<String, FeatureEntry>,
      hasProjections:Bool, evaluator:Evaluator, ?extensions:Array<PartHxonExtension>):ProjectionResult {
    final evaluated = evaluator.evaluatedKeys();
    final dirtyFieldsByPath = Map<String, Map<String, Bool>>();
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
        fieldSet = Map<String, Bool>();
        dirtyFieldsByPath.set(prefix, fieldSet);
      }
      fieldSet.set(fieldName, true);

      if (prefix.startsWith("param.")) continue;
      final entry = entriesByPath.get(prefix);
      if (entry == null || !isEditableParameterField(entry.kind, fieldName, extensions)
        || !canEditEntryInPlace(entry)) {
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

  static function canEditEntryInPlace(entry:FeatureEntry):Bool {
    return switch entry.kind {
      case "sketch":
        if (entry.editableFeature is SketchFeature) {
          final sf:SketchFeature = entry.editableFeature;
          sf.primitiveSpec == null && sf.cutoutSpecs.length == 0;
        } else {
          false;
        }
      case "hole": entry.editableFeature is HoleFeature;
      case "extrude":
        if (entry.editableFeature is ExtrudeFeature) entry.editableFeature.amount != null
        else entry.editableFeature is PocketFeature;
      default: true;
    };
  }

  static function isEditableParameterField(kind:String, fieldName:String,
      ?extensions:Array<PartHxonExtension>):Bool {
    return switch kind {
      case "block": fieldName == "x" || fieldName == "y" || fieldName == "z";
      case "sketch": fieldName == "width" || fieldName == "height" || fieldName == "radius";
      case "cylinder": fieldName == "radius" || fieldName == "from" || fieldName == "to";
      case "extrude": fieldName == "amount" || fieldName == "distance";
      case "revolve": fieldName == "angle" || fieldName == "origin_x" || fieldName == "origin_y"
        || fieldName == "origin_z";
      case "hole": fieldName == "x" || fieldName == "y" || fieldName == "diameter" || fieldName == "depth"
        || fieldName == "recess_diameter" || fieldName == "recess_depth" || fieldName == "included_angle";
      case "fillet": fieldName == "radius";
      case "chamfer": fieldName == "distance";
      default:
        if (extensions != null) {
          for (ext in extensions) {
            if (ext.isEditableField(kind, fieldName)) return true;
          }
        }
        false;
    };
  }

  internal static function applyDirtyFeatureParameters(entry:FeatureEntry, evaluator:Evaluator, mmPerUnit:Float,
      ?extensions:Array<PartHxonExtension>):Void {
    final prefix = entry.path;
    final feature = entry.editableFeature;
    switch entry.kind {
      case "block":
        final blockFeature = feature as? BlockFeature ?? throw ParametricError("expected block feature: " + prefix);
        blockFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        blockFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        blockFeature.z.set(requireLength(evaluator, prefix + ".z", mmPerUnit));
      case "sketch":
        final sketchFeature = feature as? SketchFeature
          ?? throw ParametricError("expected sketch feature: " + prefix);
        if (evaluator.hasBinding(prefix + ".width"))
          sketchFeature.width.set(requireLength(evaluator, prefix + ".width", mmPerUnit));
        if (evaluator.hasBinding(prefix + ".height"))
          sketchFeature.height.set(requireLength(evaluator, prefix + ".height", mmPerUnit));
        final radiusParam = sketchFeature.radius;
        if (radiusParam != null && evaluator.hasBinding(prefix + ".radius"))
          radiusParam.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "cylinder":
        final cylFeature = feature as? CylinderAlongFeature
          ?? throw ParametricError("expected cylinder feature: " + prefix);
        cylFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
        cylFeature.from.set(requireLength(evaluator, prefix + ".from", mmPerUnit));
        cylFeature.to.set(requireLength(evaluator, prefix + ".to", mmPerUnit));
      case "extrude":
        final amt:Null<Parameter> = if (feature is PocketFeature) feature.depth
          else if (feature is ExtrudeFeature) feature.amount
          else throw ParametricError("expected extrude or pocket feature: " + prefix);
        final lengthKey = evaluator.hasBinding(prefix + ".amount") ? (prefix + ".amount") : (prefix + ".distance");
        amt?.set(requireLength(evaluator, lengthKey, mmPerUnit));
      case "revolve":
        final revFeature = feature as? RevolveFeature
          ?? throw ParametricError("expected revolve feature: " + prefix);
        revFeature.angle.set(requireAngle(evaluator, prefix + ".angle"));
        revFeature.originX.set(requireLength(evaluator, prefix + ".origin_x", mmPerUnit));
        revFeature.originY.set(requireLength(evaluator, prefix + ".origin_y", mmPerUnit));
        revFeature.originZ.set(requireLength(evaluator, prefix + ".origin_z", mmPerUnit));
      case "hole":
        final holeFeature = feature as? HoleFeature ?? throw ParametricError("expected hole feature: " + prefix);
        holeFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        holeFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        holeFeature.diameter.set(requireLength(evaluator, prefix + ".diameter", mmPerUnit));
        holeFeature.depth.set(requireLength(evaluator, prefix + ".depth", mmPerUnit));
        holeFeature.recessDiameter.set(requireLength(evaluator, prefix + ".recess_diameter", mmPerUnit));
        holeFeature.recessDepth.set(requireLength(evaluator, prefix + ".recess_depth", mmPerUnit));
        holeFeature.includedAngle.set(requireAngle(evaluator, prefix + ".included_angle"));
      case "fillet":
        final filletFeature = feature as? FilletFeature
          ?? throw ParametricError("expected fillet feature: " + prefix);
        filletFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "chamfer":
        final chamferFeature = feature as? ChamferFeature
          ?? throw ParametricError("expected chamfer feature: " + prefix);
        chamferFeature.distance.set(requireLength(evaluator, prefix + ".distance", mmPerUnit));
      default:
        if (extensions != null) {
          for (ext in extensions) {
            if (ext.blockKinds().contains(entry.kind)) {
              ext.applyDirtyParameters(entry.kind, prefix, feature, evaluator, mmPerUnit);
              break;
            }
          }
        }
    }
  }

  static function readQuantity(evaluator:Evaluator, key:String):Quantity {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, dim)) if (dim != ""): Quantity(amount, dim);
      case Ok(_): throw ParametricError('Expected dimensional quantity for $key');
      case Err(message): throw ParametricError(message);
    };
  }

  public static function requireLength(evaluator:Evaluator, key:String, mmPerUnit:Float):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.LENGTH)
      throw ParametricError('Expected length quantity for $key, got ${q.dimension}');
    return q.amount / mmPerUnit;
  }

  public static function requireAngle(evaluator:Evaluator, key:String):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.ANGLE)
      throw ParametricError('Expected angle quantity for $key, got ${q.dimension}');
    return q.amount;
  }
}
