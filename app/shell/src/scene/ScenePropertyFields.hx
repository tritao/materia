package app.scene;

import app.scene.EditorScene.EditorSceneObject;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;

/** Generic inspector fields of scene objects, each bound to a stable object id. */
class ScenePropertyFields {
  public static function positionProperty(scene:EditorScene, id:String, axis:Int, prefix:String):PropertyDescriptor {
    final settings = PropertyDescriptorOptions {
      category = "Transform",
      unit = "m",
      step = 0.1,
      inlineGroup = "Position",
      inlineAxis = axis == 0 ? "X" : "Y"
    };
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
      recordHistory = !scene.isCadKind(scene.requiredObject(id).kind), unit = "m", minimum = 0.000001,
      maximum = 1000000.0,
      step = 0.1,
      inlineGroup = "Size",
      inlineAxis = ["W", "H", "D"][axis],
      validator = (_, value) -> {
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
}
