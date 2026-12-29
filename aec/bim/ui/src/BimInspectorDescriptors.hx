package materia.bim.ui;

import haxeon.ui.widgets.text.Text;
import materia.arch.OpeningFields;

import materia.bim.BimSchema;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionInput.DefinitionValue;
import materia.cad.parametric.Element;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import materia.cad.parametric.UnitConversion;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.project.CanonicalJson;

/** Adapts persistent CadKit values into the shared typed property inspector. */
class BimInspectorDescriptors {
  static inline final ADVANCED = "Advanced";

  /** The same properties with internal identifiers after the ones people edit. */
  public static function advancedLast(properties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return properties.filter(p -> p.category != ADVANCED).concat(properties.filter(p -> p.category == ADVANCED));

  public static function forElement(element:Element, ?edit:BimProjectEdit):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    result.push(readOnly("element:" + element.id.value + ":id", ADVANCED, "ID", element.id.value));
    result.push(readOnly("element:" + element.id.value + ":kind", ADVANCED, "Core kind", element.kind));
    result.push(nameDescriptor(element, edit));
    for (property in element.properties()) result.push(elementProperty(element, property, edit));
    return result;
  }

  public static function forDefinition(definition:Definition, ?edit:BimProjectEdit):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    result.push(readOnly("definition:" + definition.id.value + ":name", "Identity", "Type name", definition.name));
    result.push(readOnly("definition:" + definition.id.value + ":id", ADVANCED, "ID", definition.id.value));
    result.push(readOnly("definition:" + definition.id.value + ":recipe", ADVANCED, "Recipe", definition.recipe));
    for (input in definition.inputs()) result.push(inputDescriptor(definition, input, edit));
    for (property in definition.properties()) result.push(definitionProperty(definition, property, edit));
    return result;
  }

  /** The same controls edit resolved values on an individual definition instance. */
  public static function forInstanceInputs(instance:InstanceElement, ?edit:BimProjectEdit):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    for (input in instance.document.definition(instance.definitionId).inputs()) {
      result.push(instanceInputDescriptor(instance,
        input,
        edit));
    }
    return result;
  }

  private static function instanceInputDescriptor(instance:InstanceElement,
      input:DefinitionInput, ?edit:BimProjectEdit):PropertyDescriptor {
    final options = inputOptions(input, "Instance Inputs");
    final typeValue = definitionValue(instance.document.definition(instance.definitionId), input);
    final overridden = instance.typedOverrideValue(input.name) != null;
    options.defaultValue = typeValue;
    options.modified = () -> instance.typedOverrideValue(input.name) != null;
    options.reset = () -> resetInstanceInput(edit, instance, input);
    if (overridden) {
      options.description = "Overrides the type's value, " + shown(typeValue, input.unit)
        + ". Reset it to follow the type.";
    }
    return PropertyDescriptor("instance:" + instance.id.value + ":input:" + input.name,
      fieldLabel(input.name), inputType(input), () -> switch input.kind {
        case TypedProperty.TypeBoolean:
          PropertyValue.Bool(instance.resolvedBoolean(input.name));
        case TypedProperty.TypeInteger:
          PropertyValue.Int(instance.resolvedInteger(input.name));
        case TypedProperty.TypeToken:
          PropertyValue.Enum(instance.resolvedToken(input.name));
        default:
          PropertyValue.Float(UnitConversion.fromCanonical(instance.resolved(input.name), input.kind, input.unit));
      }, (_, value) -> setInstanceInput(edit, instance, input, value), options);
  }

  private static function inputOptions(input:DefinitionInput, category:String):PropertyDescriptorOptions {
    final options = PropertyDescriptorOptions {
      category,
      unit = input.isNumeric() ? input.unit : null,
      recordHistory = false
    };
    if (input.allowedValues != null) {
      for (allowed in input.allowedValues) {
        options.options.push(PropertyOption(allowed,
          allowed));
      }
    }
    return options;
  }

  private static function inputType(input:DefinitionInput):PropertyType return switch input.kind {
    case TypedProperty.TypeBoolean:
      PropertyType.Bool;
    case TypedProperty.TypeInteger:
      PropertyType.Int;
    case TypedProperty.TypeToken:
      PropertyType.Enum;
    default:
      PropertyType.Float;
  };

  private static function inputDescriptor(definition:Definition,
      input:DefinitionInput, ?edit:BimProjectEdit):PropertyDescriptor {
    final options = inputOptions(input, "Type Inputs");
    return PropertyDescriptor("definition:" + definition.id.value + ":input:" + input.name,
      fieldLabel(input.name), inputType(input), () -> definitionValue(definition, input),
      (_, value) -> setDefinitionInput(edit, definition, input, value), options);
  }

  private static function definitionValue(definition:Definition, input:DefinitionInput):PropertyValue
    return switch input.kind {
      case TypedProperty.TypeBoolean:
        PropertyValue.Bool(definition.input(input.name).defaultValue.toBool());
      case TypedProperty.TypeInteger:
        PropertyValue.Int(definition.input(input.name).defaultValue.toInt());
      case TypedProperty.TypeToken:
        PropertyValue.Enum(definition.input(input.name).defaultValue.toText());
      default:
        PropertyValue.Float(UnitConversion.fromCanonical(definition.input(input.name).defaultValue.toFloat(),
          input.kind,
          input.unit));
    };

  private static function shown(value:PropertyValue, unit:Null<String>):String return switch value {
    case PropertyValue.Bool(on): on ? "on" : "off";
    case PropertyValue.Int(number): '$number';
    case PropertyValue.Float(number): '${number.roundTo(3)}' + (unit == null ? "" : " " + unit);
    case PropertyValue.Enum(key): key;
    default: "";
  };

  private static function setInstanceInput(edit:Null<BimProjectEdit>,
      instance:InstanceElement,
      input:DefinitionInput,
      value:PropertyValue):Void {
    final before = instance.typedOverrideValue(input.name);
    apply(edit, "Set " + input.name, () -> writeInstanceInput(instance, input, value),
      () -> restoreOverride(instance, input, before));
  }

  private static function resetInstanceInput(edit:Null<BimProjectEdit>,
      instance:InstanceElement,
      input:DefinitionInput):Void {
    final before = instance.typedOverrideValue(input.name);
    if (before == null) return;
    apply(edit, "Reset " + input.name + " to type", () -> instance.removeOverride(input.name),
      () -> restoreOverride(instance, input, before));
  }

  private static function restoreOverride(instance:InstanceElement, input:DefinitionInput,
      before:Null<DefinitionValue>):Void {
    if (before == null) instance.removeOverride(input.name);
    else if (input.isNumeric()) {
      instance.setOverride(input.name,
        UnitConversion.fromCanonical(before.toFloat(), input.kind, input.unit),
        input.unit);
    }
    else {
      instance.setTypedOverride(input.name, before);
    }
  }

  private static function writeInstanceInput(instance:InstanceElement,
      input:DefinitionInput, value:PropertyValue):Void switch value {
    case PropertyValue.Bool(next):
      instance.setTypedOverride(input.name, next);
    case PropertyValue.Enum(next):
      instance.setTypedOverride(input.name, next);
    case PropertyValue.Int(next):
      if (input.kind == TypedProperty.TypeInteger) instance.setTypedOverride(input.name, next);
      else instance.setOverride(input.name, next, input.unit);
    case PropertyValue.Float(next):
      instance.setOverride(input.name, next, input.unit);
    default:
      throw "Definition input value has the wrong type";
  }

  private static function setDefinitionInput(edit:Null<BimProjectEdit>,
      definition:Definition,
      input:DefinitionInput,
      value:PropertyValue):Void {
    final before = definition.input(input.name).defaultValue;
    final beforeEditedByUser = definition.input(input.name).editedByUser;
    apply(edit, "Set " + input.name, () -> writeDefinitionInput(definition, input, value, true), () -> {
      if (input.isNumeric()) {
        definition.setDefault(input.name,
          UnitConversion.fromCanonical(before.toFloat(), input.kind, input.unit),
          input.unit);
      }
      else {
        definition.setTypedDefault(input.name, before);
      }
      definition.restoreEditedMarker(input.name, beforeEditedByUser);
    });
  }

  private static function writeDefinitionInput(definition:Definition,
      input:DefinitionInput,
      value:PropertyValue,
      userEdited:Bool = false):Void switch value {
    case PropertyValue.Bool(next):
      if (userEdited) definition.setUserEditedTypedDefault(input.name, next);
      else definition.setTypedDefault(input.name, next);
    case PropertyValue.Enum(next):
      if (userEdited) definition.setUserEditedTypedDefault(input.name, next);
      else definition.setTypedDefault(input.name, next);
    case PropertyValue.Int(next):
      if (input.kind == TypedProperty.TypeInteger) {
        if (userEdited) definition.setUserEditedTypedDefault(input.name, next);
        else definition.setTypedDefault(input.name, next);
      } else if (userEdited) definition.setUserEditedDefault(input.name, next, input.unit);
      else definition.setDefault(input.name, next, input.unit);
    case PropertyValue.Float(next):
      if (userEdited) definition.setUserEditedDefault(input.name, next, input.unit);
      else definition.setDefault(input.name, next, input.unit);
    default:
      throw "Definition input value has the wrong type";
  }

  private static function nameDescriptor(element:Element, ?edit:BimProjectEdit):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Identity", recordHistory = false};
    return PropertyDescriptor("element:" + element.id.value + ":name",
      "Name", PropertyType.Text, () -> PropertyValue.Text(element.name), (_,
      value) -> switch (value) {
        case PropertyValue.Text(next):
          final before = element.name;
          apply(edit, "Rename " + before, () -> element.rename(next), () -> element.rename(before));
        default:
          throw "Element name requires text";
      }, options);
  }

  private static function elementProperty(element:Element,
      property:TypedProperty, ?edit:BimProjectEdit):PropertyDescriptor {
    return propertyDescriptor("element:" + element.id.value, property, next -> {
      final before = element.property(property.name);
      final previous = before ?? property;
      apply(edit, "Set " + property.name, () -> element.setProperty(next), () -> element.setProperty(previous));
    });
  }

  private static function definitionProperty(definition:Definition,
      property:TypedProperty, ?edit:BimProjectEdit):PropertyDescriptor {
    return propertyDescriptor("definition:" + definition.id.value, property, next -> {
      final before = definition.property(property.name);
      final previous = before ?? property;
      apply(edit,
        "Set " + property.name,
        () -> definition.setProperty(next),
        () -> definition.setProperty(previous));
    });
  }

  static function apply(edit:Null<BimProjectEdit>, label:String, change:() -> Void, undo:() -> Void):Void {
    if (edit == null) change();
    else edit(label, change, undo);
  }

  /** An identifier in words ("frameThickness" as "frame thickness"). A schema key such as "bim.class" stays as written. */
  static function fieldLabel(name:String):String {
    if (name == "") return name;
    final first = name.slice(name.startIndex(), name.indexAfter(name.startIndex()));
    if (name.contains(".") || first == first.toUpperCase()) return name;
    final label = OpeningFields.label(name);
    return label == "" ? first : first + label.slice(label.indexAfter(label.startIndex()));
  }

  private static function propertyDescriptor(prefix:String,
      schema:TypedProperty, write:(TypedProperty) -> Void):PropertyDescriptor {
    final options = PropertyDescriptorOptions {
      category = schema.name.startsWith("bim.") ? "BIM" : "Properties",
      unit = schema.unit,
      recordHistory = false
    };
    final editorType = propertyType(schema);
    final structural = classifies(schema);
    if (editorType == null || structural) {
      options.readOnly = true;
      if (structural) options.description = "Set when the object is created. The Spatial and Types trees depend on it.";
      return PropertyDescriptor(prefix + ":property:" + schema.name,
        fieldLabel(schema.name), PropertyType.Text, () -> PropertyValue.Text(display(schema)), (_,
        _) -> {}, options);
    }
    return PropertyDescriptor(prefix + ":property:" + schema.name,
      fieldLabel(schema.name),
      editorType,
      () -> editableValue(schema),
      (_, value) -> write(edited(schema, value)),
      options);
  }

  /** Whether the model finds or relates objects by this value, so that editing it could hide them. */
  private static function classifies(property:TypedProperty):Bool
    return property.name == "bim.class" || property.tokenDomain == BimSchema.ElementClass
      || property.tokenDomain == BimSchema.DefinitionClass || property.tokenDomain == BimSchema.HostOutput;

  private static function propertyType(property:TypedProperty):Null<PropertyType> {
    return switch property.type {
      case TypedProperty.TypeBoolean:
        PropertyType.Bool;
      case TypedProperty.TypeInteger:
        PropertyType.Int;
      case TypedProperty.TypeText, TypedProperty.TypeToken:
        PropertyType.Text;
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        PropertyType.Float;
      default:
        null;
    };
  }

  private static function editableValue(property:TypedProperty):PropertyValue {
    return switch property.type {
      case TypedProperty.TypeBoolean:
        PropertyValue.Bool(property.value.asBool());
      case TypedProperty.TypeInteger:
        PropertyValue.Int(property.value.asInt());
      case TypedProperty.TypeText, TypedProperty.TypeToken:
        PropertyValue.Text(property.value.asString());
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        PropertyValue.Float(property.value.asFloat());
      default:
        PropertyValue.Unavailable;
    };
  }

  private static function edited(schema:TypedProperty, value:PropertyValue):TypedProperty {
    var next:Any;
    switch schema.type {
      case TypedProperty.TypeBoolean:
        switch value {
          case PropertyValue.Bool(result):
            next = result;
          default:
            throw "Boolean property requires a boolean";
        }
      case TypedProperty.TypeInteger:
        switch value {
          case PropertyValue.Int(result):
            next = result;
          default:
            throw "Integer property requires an integer";
        }
      case TypedProperty.TypeText, TypedProperty.TypeToken:
        switch value {
          case PropertyValue.Text(result):
            next = result;
          default:
            throw "Text property requires text";
        }
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        switch value {
          case PropertyValue.Float(result):
            next = result;
          case PropertyValue.Int(result):
            next = result;
          default:
            throw "Quantity property requires a number";
        }
      default:
        throw "This persistent property type is read-only";
    }
    return TypedProperty(schema.name, schema.type, next, schema.unit, schema.tokenDomain, schema.metadata);
  }

  private static function readOnly(id:String, category:String, label:String, value:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category, readOnly = true, recordHistory = false};
    return PropertyDescriptor(id, label, PropertyType.Text, () -> PropertyValue.Text(value), (_,
      _) -> {}, options);
  }

  private static function display(property:TypedProperty):String {
    if (property.type == TypedProperty.TypePlacement) {
      final value = property.value.asPlacement();
      final origin = value.location.plane.origin;
      return "(" + origin.x + ", " + origin.y + ", " + origin.z + ")";
    }
    if (property.value == null || (property.value is String) || (property.value is Bool) || (property.value is Int)
      || (property.value is Float)) {
      return '${property.value}';
    }
    try {
      return std.json.Json.print(CanonicalJson.toJsonValue(property.value));
    } catch (_:Exception) {
      return '${property.value}';
    }
  }
}
