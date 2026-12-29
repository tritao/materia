package materia.machine.document;

import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.TypedProperty;
import materia.machine.component.Bom;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.ToolSpec;

/** Definition construction and BOM extraction for MachineKit document instances. */
class MachineKitDocuments {
  public static function define(document:Document, type:ComponentType, ?values:ComponentValues):Definition {
    MachineKitRecipes.register();
    MachineKitRecipes.bind(document, type);
    final resolved = type.resolve(values);
    final component = type.create(resolved);
    final inputs:Array<DefinitionInput> = [];
    for (parameter in type.parameters()) {
      final value = resolved.get(parameter.name);
      if (value == null) throw 'Missing resolved component input "${parameter.name}"';
      inputs.push(definitionInput(parameter.name, parameter, value));
    }
    for (tool in component.toolSpecs()) {
      final defaults = tool.defaults();
      for (parameter in tool.parameters()) {
        final defaultVal = defaults.get(parameter.name);
        if (defaultVal == null) throw 'Missing default tool input "${parameter.name}"';
        inputs.push(definitionInput(ToolSpec.inputName(tool.name, parameter.name), parameter, defaultVal));
      }
    }
    inputs.push(DefinitionInput.token("detail", "preview", ["preview", "envelope"]));
    final outputs = [DefinitionOutput("body", DefinitionOutput.Geometry)];
    for (tool in component.toolSpecs()) outputs.push(DefinitionOutput(tool.name, DefinitionOutput.Tool));
    final definition = document.createDefinition(type.label(), type.id, inputs, outputs);
    definition.restoreProperty("machinekit.type", TypedProperty.text("machinekit.type", type.id));
    return definition;
  }

  public static function partNumber(instance:materia.cad
    .parametric.InstanceElement):String return MachineKitRecipes.component(instance)
    .bom.partNumber;

  public static function material(instance:materia.cad
    .parametric.InstanceElement):String return MachineKitRecipes.component(instance)
    .materialId;

  public static function catalogSource(instance:materia.cad.parametric.InstanceElement):Null<String> {
    final type = MachineKitRecipes.instanceType(instance);
    if (type == null) return null;
    for (parameter in type.parameters()) {
      if (parameter.type is CatalogDesignation(index)) {
        final designation = instance.resolvedValue(parameter.name).toText();
        final source = index.metadata(designation).source;
        if (source != null) return source;
      }
    }
    return null;
  }

  public static function bom(document:Document):Bom {
    final result = Bom();
    for (instance in document.allElements()) {
      if (instance is materia.cad.parametric.InstanceElement) {
        if (MachineKitRecipes.instanceType(instance) != null)
          result.addComponent(MachineKitRecipes.component(instance));
      }
    }
    return result;
  }

  static function number(value:ComponentValue):Float return switch value {
    case Number(v):
      v;
    default:
      throw "Expected numeric component input";
  };
  static function integer(value:ComponentValue):Int return switch value {
    case Integer(v):
      v;
    default:
      throw "Expected integer component input";
  };
  static function boolean(value:ComponentValue):Bool return switch value {
    case Boolean(v):
      v;
    default:
      throw "Expected boolean component input";
  };
  static function token(value:ComponentValue):String return switch value {
    case Token(v):
      v;
    default:
      throw "Expected token component input";
  };

  static function definitionInput(name:String,
      parameter:ComponentParameter, value:ComponentValue):DefinitionInput return switch parameter.type {
        case Optional(_):
          DefinitionInput(name, "text", "1", switch value {
            case Unset:
              "null";
            case Number(number):
              materia.project.CanonicalJson.write(number);
            case Token(text):
              materia.project.CanonicalJson.write(text);
            case _:
              throw 'Unsupported optional input "$name"';
          });
        case Scalar:
          DefinitionInput(name, "scalar", "1", number(value));
        case Length:
          DefinitionInput(name, "length", parameter.unit ?? "mm", number(value));
        case Angle:
          DefinitionInput(name, "angle", parameter.unit ?? "deg", number(value));
        case Count:
          DefinitionInput.integer(name, integer(value));
        case Bool:
          DefinitionInput.boolean(name, boolean(value));
        case Text:
          DefinitionInput(name, "text", "1", token(value));
        case Choice(options):
          DefinitionInput.token(name, token(value), options);
        case CatalogDesignation(index):
          DefinitionInput.token(name, token(value), index.designations());
      };

}
