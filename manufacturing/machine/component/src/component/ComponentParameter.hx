package materia.machine.component;

import materia.machine.component.ComponentParameterType.Angle;
import materia.machine.component.ComponentParameterType.CatalogDesignation;
import materia.machine.component.ComponentParameterType.Choice;
import materia.machine.component.ComponentParameterType.ComponentParameterType;
import materia.machine.component.ComponentParameterType.Count;
import materia.machine.component.ComponentParameterType.Length;
import materia.machine.component.ComponentParameterType.Optional;
import materia.machine.component.ComponentParameterType.Scalar;
import materia.machine.component.ComponentParameterType.Text;
import materia.machine.component.ComponentValue.Boolean;
import materia.machine.component.ComponentValue.ComponentValue;
import materia.machine.component.ComponentValue.Integer;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValue.Unset;

/** Description and validation of one editable generator input. */
class ComponentParameter {
  public final unit:Null<String>;
  public final minimum:Null<Float>;
  public final maximum:Null<Float>;

  public function new(public final name:String,
      public final type:ComponentParameterType,
      public final defaultValue:ComponentValue,
      ?unit:String,
      ?minimum:Float,
      ?maximum:Float) {
    if (name == null || name == "") throw "Component parameter needs a name";
    this.unit = unit;
    this.minimum = minimum;
    this.maximum = maximum;
    if (!(switch (defaultValue) {
      case Unset: true;
      default: false;
    })) {
      validate(defaultValue);
    }
  }

  public function validate(value:ComponentValue):Void {
    if ((switch (value) {
      case Unset: true;
      default: false;
    })) {
      switch type {
        case Optional(_):
        case _:
          throw 'Missing component parameter "$name"';
      }
    }
    if (value == null) throw 'Missing component parameter "$name"';
    switch type {
      case Optional(inner):
        if (!(switch (value) {
          case Unset: true;
          default: false;
        })) {
          ComponentParameter(name, inner, value, unit, minimum, maximum);
        }
      case Scalar | Length | Angle:
        switch value {
          case Number(v):
            validateNumber(v);
          default:
            wrongType();
        }
      case Count:
        switch value {
          case Integer(v):
            validateNumber(v);
          default:
            wrongType();
        }
      case Bool:
        switch value {
          case Boolean(_):
          default:
            wrongType();
        }
      case Text:
        switch value {
          case Token(v):
            if (v == null) wrongType();
          default:
            wrongType();
        }
      case Choice(options):
        switch value {
          case Token(v):
            if (!options.contains(v)) throw 'Invalid choice "$v" for component parameter "$name"';
          default:
            wrongType();
        }
      case CatalogDesignation(index):
        switch value {
          case Token(v):
            if (v == null || !index.designations().contains(v))
              throw 'Unknown catalog designation "$v" for component parameter "$name"';
          default:
            wrongType();
        }
    }
  }

  function validateNumber(value:Float):Void {
    if (!Math.isFinite(value)) throw 'Non-finite component parameter "$name"';
    if (minimum != null && value < minimum) throw 'Component parameter "$name" is below its minimum';
    if (maximum != null && value > maximum) throw 'Component parameter "$name" is above its maximum';
  }

  function wrongType():Void throw 'Wrong value type for component parameter "$name"';
}
