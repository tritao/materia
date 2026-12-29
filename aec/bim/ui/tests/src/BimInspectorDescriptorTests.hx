package materia.bim.ui.tests;

import materia.bim.ui.BimInspectorDescriptors;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;

/** The inspector descriptors of BIM elements read and edit their values. */
class BimInspectorDescriptorTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function descriptor(descriptors:Array<PropertyDescriptor>, suffix:String):PropertyDescriptor {
    for (value in descriptors) {
      if (value.id.endsWith(suffix)) return value;
    }
    throw "missing property inspector descriptor " + suffix;
  }

  static function propertyValue(element:materia.cad.parametric.Element, name:String):Bool {
    final property = element.property(name);
    if (property == null) throw "missing property " + name;
    return cast(property.value, Bool);
  }

  static function cadInspectorDescriptors():Void {
    final cad = Document(null, false);
    defer cad.close();
    final level = cad.createLevel("Base", 0);
    final elem = cad.createObject("Wall");
    elem.setProperty(TypedProperty.boolean("bim.loadBearing", true));
    elem.setProperty(TypedProperty.quantity("bim.designThickness", QuantityKind.Length, 200, "mm"));
    elem.setProperty(TypedProperty.token("bim.material", "masonry", "bim.material"));
    elem.setProperty(TypedProperty.elementReference("bim.baseLevel", ElementReference(cad.id, level.id)));

    final properties = BimInspectorDescriptors.forElement(elem);
    final loadBearing = descriptor(properties, ":property:bim.loadBearing");
    final thickness = descriptor(properties, ":property:bim.designThickness");
    final material = descriptor(properties, ":property:bim.material");
    final levelReference = descriptor(properties, ":property:bim.baseLevel");
    check(loadBearing.type == PropertyType.Bool && thickness.type == PropertyType.Float
      && thickness.unit == "mm" && material.type == PropertyType.Text && levelReference.readOnly,
      "generic property inspector maps typed values and persistent references to suitable editors");
    final editorDocument = EditorDocument("bim-inspector-test");
    final binding = PropertyBinding(loadBearing, CommandContext(editorDocument));
    switch binding.apply(PropertyValue.Bool(false)) {
      case PropertyEditResult.Applied:
      default:
        throw "boolean property edit was rejected";
    }
    check(propertyValue(elem, "bim.loadBearing") == false, "inspector descriptor writes a typed property");
    check(cad.undo() && propertyValue(elem, "bim.loadBearing") == true,
      "inspector property edits remain in CadKit's persistent undo history");
    check(cad.redo() && propertyValue(elem, "bim.loadBearing") == false, "inspector property edits remain redoable");

    final typedDefinition = cad.createDefinition("Typed controls",
      "app.test.controls",
      [
        DefinitionInput.boolean("enabled", true),
        DefinitionInput.integer("count", 2),
        DefinitionInput.token("detail", "preview", ["preview", "envelope"])
      ],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    final typedDescriptors = BimInspectorDescriptors.forDefinition(typedDefinition);
    final boolInput = descriptor(typedDescriptors, ":input:enabled");
    final countInput = descriptor(typedDescriptors, ":input:count");
    final tokenInput = descriptor(typedDescriptors, ":input:detail");
    check(boolInput.type == PropertyType.Bool
      && countInput.type == PropertyType.Int && tokenInput.type == PropertyType.Enum && tokenInput.options.length == 2,
      "typed inputs select checkbox, integer, and dropdown editors");
    PropertyBinding(boolInput, CommandContext(editorDocument)).apply(PropertyValue.Bool(false));
    PropertyBinding(countInput, CommandContext(editorDocument)).apply(PropertyValue.Int(3));
    PropertyBinding(tokenInput, CommandContext(editorDocument)).apply(PropertyValue.Enum("envelope"));
    check(typedDefinition.input("enabled").defaultValue == false
      && typedDefinition.input("count").defaultValue == 3 && typedDefinition.input("detail").defaultValue == "envelope",
      "typed inspector edits definition inputs");
  }

  public static function run():Void {
    cadInspectorDescriptors();
  }
}

@:test function bimInspectorDescriptors():Void BimInspectorDescriptorTests.run();
