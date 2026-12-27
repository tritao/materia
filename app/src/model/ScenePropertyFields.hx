package app.model;

import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.EditorSceneRenderBridge;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadPlateModel;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchPoint;
import cadkit.ui.CadSketchEditSession;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import spatialkit.Degrees;
import spatialkit.Radians;

/** Inspector fields of scene objects, CAD features and sketch drafts, each bound to a stable object or feature id. */
class ScenePropertyFields {
  public static function positionProperty(scene:EditorScene, id:String, axis:Int, prefix:String):PropertyDescriptor {
    final settings = PropertyDescriptorOptions {category = "Transform", unit = "m", step = 0.1};
    return PropertyDescriptor(prefix + (axis == 0 ? "position-x" : "position-y"),
      axis == 0 ? "Position X" : "Position Y", PropertyType.Float,
      () -> PropertyValue.Float(axis == 0 ? scene.requiredObject(id).x : scene.requiredObject(id).y), (_,
      value) -> {
        switch (value) {
          case PropertyValue.Float(next):
            scene.setPosition(id, axis, next);
          case PropertyValue.Int(next):
            scene.setPosition(id, axis, next);
          default:
            throw "Position requires a number";
        }
      }, settings);
  }

  public static function dimensionProperty(scene:EditorScene, id:String, axis:Int, prefix:String):PropertyDescriptor {
    final settings = PropertyDescriptorOptions {category = "Geometry",
      recordHistory = !EditorScene.isCadKind(scene.requiredObject(id).kind), unit = "m", minimum = 0.000001,
      maximum = 1000000.0,
      step = 0.1, validator = (_, value) -> {
        final number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return number == null || !EditorSceneRenderBridge.validDimension(number)
          ? "Dimension must be finite and positive" : null;
      }
    };
    final key = ["width", "height", "depth"][axis];
    final label = ["Width", "Height", "Depth"][axis];
    return PropertyDescriptor(prefix + key, label, PropertyType.Float, () -> {
      final item = scene.requiredObject(id);
      return PropertyValue.Float(if (axis == 0) item.width else if (axis == 1) item.height else item.depth);
    }, (_, value) -> {
      final item = scene.requiredObject(id);
      final number:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Dimension requires a number";
      };
      scene.setDimensions(id,
        axis == 0 ? number : item.width,
        axis == 1 ? number : item.height,
        axis == 2 ? number : item.depth);
    }, settings);
  }

  public static function cadProperty(scene:EditorScene, id:String, name:String, label:String, signed:Bool,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false, category = "Geometry", unit = "m", step = 0.001,
      minimum = signed ? -1000000.0 : 0.000001, maximum = 1000000.0, validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            null;
        };
        if (number == null || !Math.isFinite(number) || (!signed
          && number <= 0)) {
          return signed ? "Position must be finite" : "Dimension must be finite and positive";
        }
        return null;
      }
    };
    return PropertyDescriptor(prefix + name, label, PropertyType.Float, () -> {
      final values = scene.cadPlateModel(id).parameters();
      return PropertyValue.Float(if (name == CadPlateModel.HOLE_DIAMETER) values.holeDiameter
        else if (name == CadPlateModel.HOLE_X) values.holeX else values.holeY);
    }, (_, value) -> {
      final number:Float = switch value {
        case Float(v):
          v;
        case Int(v):
          v;
        default:
          throw label + " requires a number";
      };
      scene.setCadParameter(id, name, number);
    }, options);
  }

  public static function bracketProperty(scene:EditorScene, id:String,
      key:String,
      label:String,
      read:(CadBracketModel) -> Float,
      write:(Float) -> Void,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false, category = "Geometry", unit = "m", step = 0.001,
      minimum = 0.000001, maximum = 1000000.0, validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            null;
        };
        return number == null || !Math.isFinite(number) || number <= 0 ? "Dimension must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + key, label, PropertyType.Float, () -> {
      return PropertyValue.Float(read(scene.cadBracketModel(id)));
    }, (_, value) -> {
      final number:Float = switch value {
        case Float(v):
          v;
        case Int(v):
          v;
        default:
          throw label + " requires a number";
      };
      write(number);
    }, options);
  }

  public static function extrusionDepthProperty(scene:EditorScene, id:String, featureId:Int,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false, category = "Feature", unit = "mm",
      minimum = 0.000001, maximum = 1000000.0, step = 1.0, validator = (_, value) -> {
        final number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return (number == null
          || !Math.isFinite(number) || number <= 0) ? "Extrusion depth must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + "extrusion-depth", "Extrusion depth", PropertyType.Float, () -> {
      final extrusion = scene.requireCadSession(id).document.featureById(featureId) as? ExtrudeFeature
        ?? throw Exception("selected extrusion is no longer available");
      if (extrusion.amount == null) throw "extrusion has no editable depth parameter";
      return PropertyValue.Float(extrusion.amount.value);
    }, (_, value) -> {
      final depth:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Extrusion depth requires a number";
      };
      scene.setExtrusionDepth(id, featureId, depth);
    }, options);
  }

  public static function filletRadiusProperty(scene:EditorScene, id:String, featureId:Int,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false, category = "Feature", unit = "mm",
      minimum = 0.000001, maximum = 1000000.0, step = 0.5, validator = (_, value) -> {
        final number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return (number == null
          || !Math.isFinite(number) || number <= 0) ? "Fillet radius must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + "fillet-radius", "Fillet radius", PropertyType.Float, () -> {
      final fillet = scene.requireCadSession(id).document.featureById(featureId) as? FilletFeature
        ?? throw Exception("selected fillet is no longer available");
      return PropertyValue.Float(fillet.radius.value);
    }, (_, value) -> {
      final radius:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Fillet radius requires a number";
      };
      scene.setFilletRadius(id, featureId, radius);
    }, options);
  }

  public static function boolProperty(scene:EditorScene, id:String,
      key:String,
      label:String,
      read:(EditorSceneObject) -> Bool,
      category:String,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions();
    options.category = category;
    return PropertyDescriptor(prefix + key,
      label, PropertyType.Bool, () -> PropertyValue.Bool(read(scene.requiredObject(id))), (_,
      value) -> switch value {
        case Bool(next):
          final data = scene.records();
          for (item in data) {
            if (item.id == id) {
              if (key == "collision") item.collisionEnabled = next;
              else item.dynamicBody = next;
            }
          }
          scene.replaceObjects(data, scene.selectedId);
        default:
          throw label + " requires a boolean";
      }, options);
  }

  public static function numberProperty(scene:EditorScene, id:String, spec:{final key:String;
  final label:String;
  final read:(EditorSceneObject) -> Float;
  final min:Float;
  final max:Float;
  final unit:String;
  final category:String;
  final prefix:String;
  }):PropertyDescriptor {
    final label = spec.label;
    final min = spec.min;
    final max = spec.max;
    final options = PropertyDescriptorOptions {
      category = spec.category,
      minimum = min,
      maximum = max,
      unit = spec.unit,
      step = 0.1
    };
    return PropertyDescriptor(spec.prefix + spec.key,
      label, PropertyType.Float, () -> PropertyValue.Float(spec.read(scene.requiredObject(id))), (_,
      value) -> {
        final next:Float = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            throw label + " requires a number";
        };
        if (!Math.isFinite(next) || next < min || next > max) throw label + " is out of range";
        final data = scene.records();
        for (item in data) {
          if (item.id == id) item.mass = next;
        }
        scene.replaceObjects(data, scene.selectedId);
      }, options);
  }

  public static function appendSheetProperties(scene:EditorScene, result:Array<PropertyDescriptor>, id:String,
      prefix:String):Void {
    final selected = scene.selectedCadFeature(id);
    final base = selected as? SheetBaseFeature;
    final flange = selected as? SheetEdgeFlangeFeature;
    final fields:Array<{name:String, label:String, unit:String}> = [];
    if (base != null) fields.push({name: "sheet.thickness", label: "Sheet thickness", unit: "mm"});
    if (flange != null) {
      fields.push({name: "sheet.length", label: "Flange length", unit: "mm"});
      fields.push({name: "sheet.angle", label: "Bend angle", unit: "deg"});
      if (!flange.useMaterialRadius) fields.push({name: "sheet.radius", label: "Inner bend radius", unit: "mm"});
      for (field in [
        {name: "offset", label: "Flange offset"},
        {name: "gap1", label: "Start gap"},
        {name: "gap2", label: "End gap"},
        {name: "extend1", label: "Start extension"},
        {name: "extend2", label: "End extension"}
      ]) {
        fields.push({
          name: "sheet." + field.name,
          label: field.label,
          unit: "mm"
        });
      }
    }
    if (selected == null || !selected.active) return;
    final featureId = selected.id.toInt();
    final sheet = selected as? SheetFeature;
    if (sheet != null) {
      final viewSettings = PropertyDescriptorOptions {category = "Sheet metal", recordHistory = false};
      result.push(PropertyDescriptor(prefix + "sheet.flat-view", "Flat pattern",
        PropertyType.Bool, () -> PropertyValue.Bool(scene.requireCadSession(id).sheetFlatView), (_,
        value) -> {
          final flat = switch value {
            case Bool(v):
              v;
            default:
              throw "Flat pattern requires a boolean";
          };
          scene.requireCadSession(id).setSheetFlatView(flat);
          scene.clearSelectedCadFace();
          scene.syncCadSession(id);
          scene.refreshSelectionRevision();
        }, viewSettings));
    }
    for (field in fields) {
      final entry = field;
      final isDegrees = entry.unit == "deg";
      final settings = PropertyDescriptorOptions {category = "Sheet metal", unit = entry.unit, recordHistory = false};
      result.push(PropertyDescriptor(prefix + entry.name, entry.label, PropertyType.Float, () -> {
        final current = scene.requireCadSession(id).document.featureById(featureId);
        if (current == null) throw "The sheet feature is no longer available";
        final raw = current.parameter(entry.name).value;
        return PropertyValue.Float(isDegrees ? Radians.of(raw).toDegrees().value : raw);
      }, (_, value) -> {
        final number:Float = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            throw "A sheet dimension requires a number";
        };
        scene.setCadFeatureParameter(id,
          featureId,
          entry.name,
          isDegrees ? Degrees.of(number).toRadians().value : number);
      }, settings));
    }
  }

  public static function appendSketchDraftProperties(scene:EditorScene, result:Array<PropertyDescriptor>,
      draft:CadSketchEditSession, prefix:String):Void {
    final authored = draft.sketch.snapshot();
    for (point in authored.points()) {
      final pointId = point.id;
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-x",
        "Point " + pointId + " X", authored.units,
        false, () -> sketchPoint(scene, pointId).x, value -> editSketchDraft(scene, sketch -> {
          final current = sketchPoint(scene, pointId);
          sketch.replacePoint(SketchPoint(pointId, value, current.y));
        })));
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-y",
        "Point " + pointId + " Y", authored.units,
        false, () -> sketchPoint(scene, pointId).y, value -> editSketchDraft(scene, sketch -> {
          final current = sketchPoint(scene, pointId);
          sketch.replacePoint(SketchPoint(pointId, current.x, value));
        })));
    }
    for (constraint in authored.constraints()) {
      if (!SketchConstraint.isDimension(constraint.kind)) continue;
      final constraintId = constraint.id;
      final unit = constraint.kind == "angle" ? "rad" : authored.units;
      final positive = constraint.kind != "angle";
      if (constraint.reference) {
        // A reference dimension shows what the solved sketch measures; it cannot be edited.
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Reference " + constraintId,
          unit,
          false,
          () -> measuredDimension(scene, constraintId),
          null));
      } else {
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Dimension " + constraintId,
          unit,
          positive,
          () -> sketchConstraint(scene, constraintId).value,
          value -> editSketchDraft(scene, sketch -> sketch.replaceConstraint(sketchConstraint(scene, constraintId)
          .withValue(value)))));
      }
      result.push(sketchReferenceProperty(scene, prefix + "sketch-dimension-" + constraintId + "-reference",
        constraintId));
    }
  }

  /** A reference dimension's measured value in the draft's solution (its stored value until it has one). */
  static function measuredDimension(scene:EditorScene, constraintId:String):Float {
    final solution = scene.sketchController.solution();
    if (solution != null) {
      try return solution.measured(constraintId) catch (_:Exception) {
        // The solution has no measurement for it yet: the stored value stands.
      }
    }
    return sketchConstraint(scene, constraintId).value;
  }

  /**
   * Whether a dimension is a reference (measured) one. Made driving again, it takes its measured value, so the
   * sketch does not jump.
   */
  static function sketchReferenceProperty(scene:EditorScene, key:String, constraintId:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Sketch draft", recordHistory = false};
    return PropertyDescriptor(key, "Reference " + constraintId + " (measured)",
      PropertyType.Bool, () -> PropertyValue.Bool(sketchConstraint(scene, constraintId).reference), (_,
      value) -> switch (value) {
        case PropertyValue.Bool(reference):
          final current = sketchConstraint(scene, constraintId);
          if (current.reference == reference) return;
          final measured = reference ? current.value : measuredDimension(scene, constraintId);
          editSketchDraft(scene, sketch -> sketch.replaceConstraint(current.withValue(measured)
            .asReference(reference)));
        default:
          throw "A reference setting must be boolean";
      }, options);
  }

  /** A sketch draft number; without `write` it is read-only. */
  static function sketchDraftNumberProperty(key:String,
      label:String,
      unit:String,
      positive:Bool,
      read:() -> Float,
      write:Null<(Float) -> Void>):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Sketch draft", recordHistory = false, readOnly = write
      == null, unit, minimum = positive ? 0.000001 : null, step = 0.1, validator = (_, value) -> {
        final number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return if (number == null || !Math.isFinite(number)
          || (positive && number <= 0))(if (positive) "Value must be finite and positive" else "Value must be finite")
          else null;
      }
    };
    final descriptor = PropertyDescriptor(key,
      label, PropertyType.Float, () -> PropertyValue.Float(read()), (_,
      value) -> {
        final number:Float = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            throw "Sketch values must be numeric";
        };
        if (!Math.isFinite(number)
          || (positive && number <= 0)) {
          throw (positive
            ? "Value must be finite and positive" : "Value must be finite");
        }
        final apply = write;
        if (apply == null) throw "This value is measured, not edited";
        apply(number);
      }, options);
    return descriptor;
  }

  static function sketchPoint(scene:EditorScene, id:String):SketchPoint {
    final draft = scene.activeSketchEdit;
    if (draft == null) throw "Sketch draft is no longer active";
    for (point in draft.sketch.snapshot().points()) {
      if (point.id == id) return point;
    }
    throw "Sketch draft point no longer exists: " + id;
  }

  static function sketchConstraint(scene:EditorScene, id:String):SketchConstraint {
    final draft = scene.activeSketchEdit;
    if (draft == null) throw "Sketch draft is no longer active";
    for (constraint in draft.sketch.snapshot().constraints()) {
      if (constraint.id == id) return constraint;
    }
    throw "Sketch draft constraint no longer exists: " + id;
  }

  static function editSketchDraft(scene:EditorScene,
      change:(ConstrainedSketch) -> Void):Void scene.sketchController.edit(change);
}
