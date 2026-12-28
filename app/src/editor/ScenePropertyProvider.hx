package app.editor;

import app.core.editor.ObjectKindRegistry;
import app.editor.viewport.ViewportPresentation;
import app.headless.SceneCodec;
import app.model.ScenePropertyFields;
import app.ui.EditorScene;
import app.ui.EditorSceneRenderBridge;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.project.Appearance.Appearances;
import materialkit.MaterialLibrary;

/** Builds inspector descriptors against a retained scene and stable object identity. */
class ScenePropertyProvider {
  public static function build(scene:EditorScene):Array<PropertyDescriptor> {
    final id = scene.selectedId;
    if (scene.object(id) == null) return [];
    // Capture identity in each binding: undo must still target this object after selection changes.
    final prefix = id + ":" + (scene.selectedFeatureKey ?? "object") + ":";
    final provider = ObjectKindRegistry.find(scene.requiredObject(id).kind);
    return provider == null ? common(scene, id, prefix, []) : provider.properties(scene, id, prefix);
  }

  /**
   * Shared fields stay ordered around the kind-specific fields supplied by each provider. The inspector shows a section
   * per category in the order they first appear here: Object, Transform, Geometry, Rendering, then Physics.
   */
  public static function common(scene:EditorScene,
      id:String, prefix:String, kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    final name = PropertyDescriptorOptions {category = "Object", validator = (_, value) -> switch (value) {
      case PropertyValue.Text(text):
        (text.trim() == ""
          || SceneCodec.containsNul(text)) ? "Name cannot be empty or contain NUL" : null;
      default:
        "Name requires text";
    }
    };
    result.push(PropertyDescriptor(prefix + "name", "Name", PropertyType.Text, () -> {
      final item = scene.object(id);
      if (item == null) throw "Unknown scene object: " + id;
      return PropertyValue.Text(item.label);
    }, (_, value) -> {
      switch (value) {
        case PropertyValue.Text(text):
          scene.setName(id, text);
        default:
          throw "Name requires text";
      }
    }, name));
    if (!scene.kinematicOccurrences.exists(id) && !scene.extrusionPlacement.isMounted(id)) {
      for (axis in 0...2) result.push(ScenePropertyFields.positionProperty(scene, id, axis, prefix));
    }
    final partNumber = scene.partNumbers.get(id);
    if (partNumber != null) {
      for (field in [
        {key: "partNumber", label: "Part number", value: partNumber},
        {key: "occurrencePath", label: "Occurrence path", value: ViewportPresentation.occurrenceId(id)}
      ]) {
        final identity = PropertyDescriptorOptions {category = "Identity", readOnly = true, recordHistory = false};
        final text = field.value;
        result.push(PropertyDescriptor(prefix + field.key, field.label, PropertyType.Text,
          () -> PropertyValue.Text(text), (_, _) -> {}, identity));
      }
    }
    final provider = ObjectKindRegistry.find(scene.requiredObject(id).kind);
    if (provider == null || provider.showsDimensions()) {
      for (axis in 0...3) result.push(ScenePropertyFields.dimensionProperty(scene, id, axis, prefix));
    }
    for (property in kindProperties) result.push(property);
    final visibility = PropertyDescriptorOptions();
    visibility.category = "Rendering";
    result.push(PropertyDescriptor(prefix + "visible",
      "Visible", PropertyType.Bool, () -> PropertyValue.Bool(scene.requiredObject(id).visible), (_,
      value) -> {
        switch (value) {
          case PropertyValue.Bool(next):
            scene.setVisible(id, next);
          default:
            throw "Visibility requires a boolean";
        }
      }, visibility));
    final colour = PropertyDescriptorOptions {category = "Rendering", validator = (_, value) -> switch (value) {
      case PropertyValue.Text(text):
        EditorSceneRenderBridge.decodeColour(text) == null ? "Colour requires #RRGGBB" : null;
      default:
        "Colour requires #RRGGBB";
    }
    };
    // Property history stores the displayed text. Retain exact channel snapshots so
    // undoing a hex edit restores values loaded from a document without quantizing them.
    final colourSnapshots:Map<String, Array<Float>> = Map();
    final initialColour = scene.requiredObject(id);
    colourSnapshots.set(EditorSceneRenderBridge.encodeColour(initialColour.red, initialColour.green,
      initialColour.blue),
      [initialColour.red, initialColour.green, initialColour.blue]);
    result.push(PropertyDescriptor(prefix + "colour", "Colour", PropertyType.Text, () -> {
      final item = scene.requiredObject(id);
      return PropertyValue.Text(EditorSceneRenderBridge.encodeColour(item.red, item.green, item.blue));
    }, (_, value) -> {
      switch (value) {
        case PropertyValue.Text(text):
          final key = text.toUpperCase();
          var channels = colourSnapshots.get(key);
          if (channels == null) channels = EditorSceneRenderBridge.decodeColour(key);
          if (channels == null) throw "Colour requires #RRGGBB";
          final current = scene.requiredObject(id);
          colourSnapshots.set(EditorSceneRenderBridge.encodeColour(current.red, current.green, current.blue),
            [current.red, current.green, current.blue]);
          scene.setColour(id, channels[0], channels[1], channels[2]);
        default:
          throw "Colour requires #RRGGBB";
      }
    }, colour));
    final finishOptions = PropertyDescriptorOptions();
    finishOptions.category = "Rendering";
    final sourceFinish = scene.componentFinishes.get(id);
    if (sourceFinish != null) finishOptions.options.push(PropertyOption("component", "Component finish"));
    for (material in MaterialLibrary.all()) finishOptions.options.push(PropertyOption(material.id, material.name));
    finishOptions.options.push(PropertyOption("custom", "Custom"));
    finishOptions.validator = (_, value) -> switch (value) {
      case PropertyValue.Enum(key):
        ((key == "component"
          && sourceFinish != null) || key == "custom" || MaterialLibrary.get(key) != null) ? null : "Unknown finish";
      default:
        "Finish requires a preset";
    };
    result.push(PropertyDescriptor(prefix + "finish", "Finish", PropertyType.Enum, () -> {
      final item = scene.requiredObject(id);
      final appearance = item.appearance;
      final finish = sourceFinish;
      if (finish != null && EditorSceneRenderBridge.sameFinish(appearance,
        finish.appearance) && item.red == finish.red
        && item.green == finish.green && item.blue == finish.blue) {
        return PropertyValue.Enum("component");
      }
      if (appearance == null) return PropertyValue.Enum("neutral");
      final preset = MaterialLibrary.get(appearance.finish);
      return PropertyValue.Enum((preset != null && Appearances.same(appearance,
        Appearances.forMaterial(preset.id))) ? preset.id : "custom");
    }, (_, value) -> {
      switch (value) {
        case PropertyValue.Enum("component") if (sourceFinish != null):
          scene.resetComponentFinish(id);
        case PropertyValue.Enum("custom"):
          return;
        case PropertyValue.Enum(key):
          final preset = MaterialLibrary.get(key);
          if (preset == null) throw "Unknown finish";
          scene.setFinish(id, Appearances.forMaterial(key));
        default:
          throw "Finish requires a preset";
      }
    }, finishOptions));
    for (channel in ["metallic", "roughness"]) {
      final field = channel;
      final settings = PropertyDescriptorOptions {category = "Rendering", minimum = 0.0, maximum = 1.0, step = 0.05,
        validator = (_, value) -> {
          final number:Null<Float> = switch (value) {
            case PropertyValue.Float(next):
              next;
            case PropertyValue.Int(next):
              next;
            default:
              null;
          };
          return number == null || !EditorSceneRenderBridge.validColour(number)
            ? "Value must be between 0 and 1" : null;
        }
      };
      result.push(PropertyDescriptor(prefix + field,
        field == "metallic" ? "Metallic" : "Roughness", PropertyType.Float, () -> {
          var current = scene.requiredObject(id).appearance;
          if (current == null) current = Appearances.neutral();
          return PropertyValue.Float(field == "metallic" ? current.metallic : current.roughness);
        }, (_, value) -> {
        final number:Float = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            throw "Finish value requires a number";
        };
        var current = scene.requiredObject(id).appearance;
        if (current == null) current = Appearances.neutral();
        scene.setFinish(id,
          {
            finish: current.finish,
            metallic: field == "metallic" ? number : current.metallic,
            roughness: field == "roughness" ? number : current.roughness
          });
      }, settings));
    }
    final assemblyProperties = scene.assemblyPropertyProvider;
    if (assemblyProperties != null) {
      for (property in assemblyProperties(id)) result.push(property);
    }
    result.push(ScenePropertyFields.boolProperty(scene, id,
      "collision",
      "Collision",
      item -> item.collisionEnabled,
      "Physics",
      prefix));
    result.push(ScenePropertyFields.boolProperty(scene, id,
      "dynamic",
      "Dynamic body",
      item -> item.dynamicBody,
      "Physics",
      prefix));
    result.push(ScenePropertyFields.numberProperty(scene, id, {
      key: "mass",
      label: "Mass",
      read: item -> item.mass,
      min: 0.000001,
      max: 1000000.0,
      unit: "kg",
      category: "Physics",
      prefix: prefix
    }));
    return result;
  }

}
