package materia.bim.ui;

import app.core.hxon.ComponentInspector;
import haxeon.ui.hxon.HxonSchemaInspector;
import materia.arch.OpeningFields;
import materia.arch.OpeningTypes;
import materia.bim.core.Opening;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;

class OpeningTypeInspector {
  public static function append(state:ArchitectureSession, o:Opening, result:Array<PropertyDescriptor>):String {
    final plan = state.plan;
    final revision = state.revision();
    final block = plan.binding.document.byId(o.id);
    if (block == null) return "";
    final current = OpeningTypes.typeId(block);
    final policy = ArchitectureInspector.schemaPolicy(state, plan, (_, _, _, value) -> switch value {
      case Enum(id):
        if (state.plan != plan || state.revision() != revision
          || state.draft != state.accepted) {
          PropertyEditResult.Rejected("Select the opening again");
        }
        else {
          final change = id == ":create" ? OpeningTypes.create(plan, o.id, o.label)
            : OpeningTypes.assign(plan, o.id, id == ":individual" ? "" : id);
          state.create(change) ? PropertyEditResult.Applied : PropertyEditResult.Rejected(state.message);
        }
      default: PropertyEditResult.Rejected("Choose an opening type");
    });
    policy.descriptorIdFor = (_, _, _) -> "opening.type." + o.id;
    policy.categoryFor = (_, _, _) -> "Opening type";
    policy.labelFor = (_, _, _, _, isFormula) -> isFormula ? "Type (fx)" : "Type";
    policy.choicesFor = (b, _, rule) -> {
      final opts = [PropertyOption(":individual", "Individual")];
      for (opt in HxonSchemaInspector.referenceOptions(plan.binding.document, b, rule, o.kind + "Type")) {
        if (opt.key != HxonSchemaInspector.NONE_KEY) opts.push(opt);
      }
      if (current == "") opts.push(PropertyOption(":create", "Create from opening"));
      return opts;
    };
    policy.valueFor = (_, _, _, _, _) -> PropertyValue.Enum(current == "" ? ":individual" : current);
    final descriptor = HxonSchemaInspector.singleField(block, "type", policy);
    if (descriptor != null) result.push(descriptor);
    if (current == "") return "";
    final contract = OpeningTypes.parameters(o.kind);
    for (paramSpec in contract.parameters) {
      final name = paramSpec.key;
      final field = switch contract.inspect(plan.binding.document, plan.binding.model, o.id, name) {
        case Ok(found): found;
        case Err(reason): throw Exception('Could not read $name of #${o.id}: $reason');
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
