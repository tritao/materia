package app;

import archkit.OpeningTypes;
import bimkit.core.Opening;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;

class OpeningTypeInspector {
  public static function append(state:ArchitectureSession, o:Opening, result:Array<PropertyDescriptor>):String {
    final plan = state.plan;
    final revision = state.revision();
    final block = plan.binding.document.byId(o.id);
    if (block == null) return "";
    final current = OpeningTypes.typeId(block);
    final choices = new PropertyDescriptorOptions();
    choices.category = "Opening type";
    choices.recordHistory = false;
    choices.readOnly = state.draft != state.accepted;
    choices.options.push(new PropertyOption(":individual", "Individual"));
    for (spec in plan.binding.document.roots[0].children) if (spec.kind == o.kind + "Type") {
      final id = spec.id ?? "";
      choices.options.push(new PropertyOption(id, spec.labels[0] + " #" + id));
    }
    if (current == "") choices.options.push(new PropertyOption(":create", "Create from opening"));
    choices.commit = (_, value, _) -> switch value {
      case Enum(id):
        if (state.plan != plan || state.revision() != revision
          || state.draft != state.accepted) Rejected("Select the opening again");
        else {
          final change = id == ":create" ? OpeningTypes.create(plan, o.id, o.label)
            : OpeningTypes.assign(plan, o.id, id == ":individual" ? "" : id);
          state.create(change) ? Applied : Rejected(state.message);
        }
      default: Rejected("Choose an opening type");
    };
    result.push(new PropertyDescriptor("opening.type." + o.id, "Type", PropertyType.Enum,
      () -> PropertyValue.Enum(current == "" ? ":individual" : current), (_, _) -> {}, choices));
    if (current == "") return "";
    final contract = OpeningTypes.parameters(o.kind);
    for (spec in contract.parameters) {
      final name = spec.key;
      final field = switch contract.inspect(plan.binding.document, plan.binding.model, o.id, name) {
        case Ok(found): found;
        case Err(reason): throw new Exception('Could not read $name of #${o.id}: $reason');
      };
      result.push(ComponentInspector.pin(field, "opening.override." + o.id + "." + name,
        "Override " + OpeningFields.label(name), "Overrides · " + OpeningFields.group(name),
        state.draft != state.accepted, value -> {
          if (state.plan != plan || state.revision() != revision || state.draft != state.accepted)
            return Rejected("Select the opening again");
          return state.create(OpeningTypes.setProperty(plan, o.id, name, value)) ? Applied : Rejected(state.message);
        }));
    }
    return current;
  }
}
