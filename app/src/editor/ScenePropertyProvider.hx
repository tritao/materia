package app.editor;

import app.editor.extrusion.ExtrusionObjectKind;
import app.editor.viewport.ViewportPresentation;
import app.model.ScenePropertyFields;
import app.project.SceneCodec;
import app.ui.EditorScene;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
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
    final name = new PropertyDescriptorOptions {category = "Object", validator = (_, value) -> switch (value) {
      case PropertyValue.Text(text):
        (text.trim() == ""
          || SceneCodec.containsNul(text)) ? "Name cannot be empty or contain NUL" : null;
      default:
        "Name requires text";
    }
    };
    result.push(new PropertyDescriptor(prefix + "name", "Name", PropertyType.Text, () -> {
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
      for (axis in 0...2) result.push(scene.positionProperty(id, axis, prefix));
    }
    final partNumber = scene.partNumbers.get(id);
    if (partNumber != null) {
      for (field in [
        {key: "partNumber", label: "Part number", value: partNumber},
        {key: "occurrencePath", label: "Occurrence path", value: ViewportPresentation.occurrenceId(id)}
      ]) {
        final identity = new PropertyDescriptorOptions {category = "Identity", readOnly = true, recordHistory = false};
        final text = field.value;
        result.push(new PropertyDescriptor(prefix + field.key, field.label, PropertyType.Text,
          () -> PropertyValue.Text(text), (_, _) -> {}, identity));
      }
    }
    final importedShape = scene.requiredObject(id).kind == "cad-step"
      || scene.requiredObject(id).kind == ExtrusionObjectKind.KIND;
    final genericPart = scene.requiredObject(id).kind == "cad-part";
    if (importedShape) {
      final model = scene.cadSession(id).model;
      if ((model is app.cad.CadImportedModel)) {
        final product = model.supplierProduct();
        if (product != null) {
          final supplierOptions = new PropertyDescriptorOptions {category = "Supplier", readOnly = true};
          function field(key:String, label:String, text:String):Void result.push(new PropertyDescriptor(prefix + key,
            label, PropertyType.Text, () -> PropertyValue.Text(text), (_, _) -> {}, supplierOptions));
          field("supplier-sku", "Motedis SKU", product.sku);
          field("supplier-article", "Article number", product.articleNumber);
          field("supplier-url", "Product page", product.productUrl);
          field("supplier-cad", "CAD correspondence", scene.requiredObject(id).kind == "cad-step"
            ? "User-selected STEP; not independently verified"
            : (model is app.cad.CadExtrusionModel) && model.supplierHardware() != null
            ? "Pinned supplier hardware CAD and nominal mounting frames"
            : "Verified nominal supplier profile section");
        }
      }
    }
    if (!importedShape && !genericPart) {
      for (axis in 0...3) result.push(scene.dimensionProperty(id, axis, prefix));
    }
    for (property in kindProperties) result.push(property);
    ScenePropertyFields.appendSheetProperties(scene, result, id, prefix);
    final selectedFeature = scene.selectedCadFeature(id);
    if (selectedFeature is ExtrudeFeature && selectedFeature.active) {
      if (selectedFeature.amount != null) {
        result.push(scene.extrusionDepthProperty(id, selectedFeature.id.toInt(),
          prefix));
      }
    }
    if (selectedFeature != null && selectedFeature.active
      && (selectedFeature is FilletFeature)) {
      result.push(scene.filletRadiusProperty(id,
        selectedFeature.id.toInt(),
        prefix));
    }
    final sketchEdit = scene.activeSketchEdit;
    if (sketchEdit != null && scene.activeSketchObjectId == id) {
      scene.appendSketchDraftProperties(result,
        sketchEdit,
        prefix);
    }
    final visibility = new PropertyDescriptorOptions();
    visibility.category = "Rendering";
    result.push(new PropertyDescriptor(prefix + "visible",
      "Visible", PropertyType.Bool, () -> PropertyValue.Bool(scene.requiredObject(id).visible), (_,
      value) -> {
        switch (value) {
          case PropertyValue.Bool(next):
            scene.setVisible(id, next);
          default:
            throw "Visibility requires a boolean";
        }
      }, visibility));
    final colour = new PropertyDescriptorOptions {category = "Rendering", validator = (_, value) -> switch (value) {
      case PropertyValue.Text(text):
        EditorScene.decodeColour(text) == null ? "Colour requires #RRGGBB" : null;
      default:
        "Colour requires #RRGGBB";
    }
    };
    // Property history stores the displayed text. Retain exact channel snapshots so
    // undoing a hex edit restores values loaded from a document without quantizing them.
    final colourSnapshots:Map<String, Array<Float>> = new Map();
    final initialColour = scene.requiredObject(id);
    colourSnapshots.set(EditorScene.encodeColour(initialColour.red, initialColour.green, initialColour.blue),
      [initialColour.red, initialColour.green, initialColour.blue]);
    result.push(new PropertyDescriptor(prefix + "colour", "Colour", PropertyType.Text, () -> {
      final item = scene.requiredObject(id);
      return PropertyValue.Text(EditorScene.encodeColour(item.red, item.green, item.blue));
    }, (_, value) -> {
      switch (value) {
        case PropertyValue.Text(text):
          final key = text.toUpperCase();
          var channels = colourSnapshots.get(key);
          if (channels == null) channels = EditorScene.decodeColour(key);
          if (channels == null) throw "Colour requires #RRGGBB";
          final current = scene.requiredObject(id);
          colourSnapshots.set(EditorScene.encodeColour(current.red, current.green, current.blue),
            [current.red, current.green, current.blue]);
          scene.setColour(id, channels[0], channels[1], channels[2]);
        default:
          throw "Colour requires #RRGGBB";
      }
    }, colour));
    final finishOptions = new PropertyDescriptorOptions();
    finishOptions.category = "Rendering";
    final sourceFinish = scene.componentFinishes.get(id);
    if (sourceFinish != null) finishOptions.options.push(new PropertyOption("component", "Component finish"));
    for (material in MaterialLibrary.all()) finishOptions.options.push(new PropertyOption(material.id, material.name));
    finishOptions.options.push(new PropertyOption("custom", "Custom"));
    finishOptions.validator = (_, value) -> switch (value) {
      case PropertyValue.Enum(key):
        ((key == "component"
          && sourceFinish != null) || key == "custom" || MaterialLibrary.get(key) != null) ? null : "Unknown finish";
      default:
        "Finish requires a preset";
    };
    result.push(new PropertyDescriptor(prefix + "finish", "Finish", PropertyType.Enum, () -> {
      final item = scene.requiredObject(id);
      final appearance = item.appearance;
      final finish = sourceFinish;
      if (finish != null && EditorScene.sameFinish(appearance,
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
      final settings = new PropertyDescriptorOptions {category = "Rendering", minimum = 0.0, maximum = 1.0, step = 0.05,
        validator = (_, value) -> {
          final number:Null<Float> = switch (value) {
            case PropertyValue.Float(next):
              next;
            case PropertyValue.Int(next):
              next;
            default:
              null;
          };
          return number == null || !EditorScene.validColour(number) ? "Value must be between 0 and 1" : null;
        }
      };
      result.push(new PropertyDescriptor(prefix + field,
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
    result.push(scene.boolProperty(id,
      "collision",
      "Collision",
      item -> item.collisionEnabled,
      "Physics",
      prefix));
    result.push(scene.boolProperty(id,
      "dynamic",
      "Dynamic body",
      item -> item.dynamicBody,
      "Physics",
      prefix));
    result.push(scene.numberProperty(id,
      "mass",
      "Mass",
      item -> item.mass,
      0.000001,
      1000000.0,
      "kg",
      "Physics",
      prefix));
    return result;
  }

}
