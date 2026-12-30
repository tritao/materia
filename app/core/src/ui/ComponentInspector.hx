package app.core.ui;

import materia.component.ComponentContract;
import materia.component.ComponentContract.ParameterState;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.expression.Value;

/** Row metadata for `ComponentInspector.scalar`. */
typedef ScalarFieldSpec = {
  id:String,
  label:String,
  category:String,
  locked:Bool,
  ?step:Float
}

/** Snapshot rows. The host checks freshness and owns validation and history. */
class ComponentInspector {
  static function settings(field:ParameterState, category:String, locked:Bool):PropertyDescriptorOptions {
    final options = PropertyDescriptorOptions {
      recordHistory = false,
      category,
      readOnly = locked || field.formula
    };
    final origin = switch field.source {
      case Authored: "Authored here";
      case Inherited(id): "Inherited from #" + id;
      case SchemaDefault: "";
    };
    if (origin == "" && !field.formula) {
      options.description = null;
      return options;
    }
    final fallback = switch field.spec.fallback {
      case null: "";
      case Decimal(n, suffix): " · Default " + n + suffix;
      case Negative(Decimal(n, suffix)): " · Default -" + n + suffix;
      case Text(s): ' · Default "$s"';
      case Boolean(b): " · Default " + b;
      case Nil: " · Default null";
      default: " · Computed default";
    };
    final prefix = if (origin == "") {
      "Formula";
    } else if (field.formula) {
      origin + " · Formula";
    } else {
      origin;
    };
    options.description = prefix + fallback;
    return options;
  }

  public static function scalar(contract:ComponentContract, field:ParameterState, spec:ScalarFieldSpec,
      escaping submit:(Value) -> PropertyEditResult):PropertyDescriptor {
    final options = settings(field, spec.category, spec.locked);
    final hints = field.spec.hints;
    final integer = field.spec.type == "Int" || field.spec.type == "Null<Int>";
    var type = PropertyType.Text;
    final current:PropertyValue = switch field.value {
      case Number(n, dimension):
        if (dimension == "length") options.step = spec.step;
        options.unit = contract.unitSuffix(dimension);
        options.minimum = hints.minimum;
        options.maximum = hints.maximum;
        if (integer) {
          type = PropertyType.Int;
          Int(n.toInt());
        } else {
          type = PropertyType.Float;
          Float(n);
        }
      case Boolean(b):
        type = PropertyType.Bool;
        Bool(b);
      case Text(s) if (hints.choices.length > 0):
        type = PropertyType.Enum;
        for (choice in hints.choices) options.options.push(PropertyOption(choice, choice));
        Enum(s);
      case Text(s): Text(s);
      default:
        options.readOnly = true;
        Text(switch field.value {
          case Nil: "null";
          default: "Structured value";
        });
    };
    final readOnly = options.readOnly;
    options.commit = (_, value, _) -> {
      if (readOnly) return Rejected("Read-only parameter");
      return switch [field.value, value] {
        case [Number(_, dim), Float(n)] if (type == PropertyType.Float): submit(Number(n, dim));
        case [Number(_, dim), Int(n)] if (type == PropertyType.Int): submit(Number(n, dim));
        case [Boolean(_), Bool(b)]: submit(Boolean(b));
        case [Text(_), Text(s)] if (type == PropertyType.Text): submit(Text(s));
        case [Text(_), Enum(s)] if (hints.choices.contains(s)): submit(Text(s));
        default: Rejected("Invalid value for " + field.spec.key);
      };
    };
    return PropertyDescriptor(spec.id, spec.label, type, () -> current, (_, _) -> {}, options);
  }

  /** Presence changes independently of value equality. */
  public static function pin(field:ParameterState, id:String, label:String, category:String, locked:Bool,
      escaping submit:(Null<Value>) -> PropertyEditResult, resetPending:Bool = false):PropertyDescriptor {
    final local = !resetPending && switch field.source {
      case Authored: true;
      default: false;
    };
    final options = settings(field, category, locked || (local && !field.canReset));
    if (resetPending) options.description = "Reset on Apply. Enable to keep the current assignment.";
    final readOnly = options.readOnly;
    options.commit = (_, value, _) -> switch value {
      case Bool(on) if (!readOnly): on == local ? Unchanged : submit(on ? field.value : null);
      default: Rejected("Cannot change this override");
    };
    return PropertyDescriptor(id, label, PropertyType.Bool, () -> PropertyValue.Bool(local), (_, _) -> {}, options);
  }
}
