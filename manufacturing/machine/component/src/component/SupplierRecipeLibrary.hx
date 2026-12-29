package materia.machine.component;

import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;

/** Supplier bindings instantiate existing recipes; this class contains no geometry code.
 * Bound size/material inputs cannot be overridden. Required cut-length inputs remain explicit.
 */
class SupplierRecipeLibrary {
  final bindings:Map<String, JsonObject> = [];

  public function new(text:String, final registry:ComponentRegistry) {
    final data = JsonText.parse(text, "supplier recipe library").asObject();
    if (data == null || data.int("schema_version") != 1) throw "Unsupported supplier recipe library";
    final recipes = data.array("recipes");
    if (recipes == null) throw "Unsupported supplier recipe library";
    for (rawEntry in recipes) {
      final entry = rawEntry.asObject();
      if (entry == null) throw "Invalid supplier recipe entry";
      final supplierId = entry.string("supplier_id");
      final sku = entry.string("sku");
      if (supplierId == null || sku == null) throw "Invalid supplier recipe identity";
      final key = supplierId + ":" + sku;
      if (bindings.exists(key)) throw 'Duplicate supplier recipe "$key"';
      final typeId = entry.string("type_id");
      if (typeId == null) throw 'Invalid supplier recipe type_id for "$key"';
      if (!registry.has(typeId)) throw 'Unregistered supplier recipe "$typeId"';
      bindings.set(key, entry);
    }
  }

  public function create(supplierId:String, sku:String, ?requested:ComponentValues):MachineComponent {
    final entry = bindings.get(supplierId + ":" + sku);
    if (entry == null) throw "No generator binding for supplier SKU";
    final typeId = entry.string("type_id");
    if (typeId == null) throw "Invalid supplier recipe type_id";
    final type = registry.byId(typeId);
    final values = ComponentValues();
    final rawRequired = entry.array("required_inputs");
    if (rawRequired == null) throw "Invalid supplier recipe required_inputs";
    final required:Array<String> = [for (item in rawRequired) {
      final name = item.asText();
      if (name == null) throw "Invalid supplier recipe required_inputs";
      name;
    }];
    if (requested != null) {
      for (name in requested.names()) {
        if (!required.contains(name))
          throw 'Cannot override supplier-bound parameter "$name"';
      }
    }
    final valuesObj = entry.object("values");
    if (valuesObj != null) {
      for (binding in valuesObj) {
        final name = binding.name;
        var found = false;
        for (parameter in type.parameters()) {
          if (parameter.name == name) {
            found = true;
            switch parameter.type {
              case Scalar, Length, Angle:
                final num = binding.value.asNumber();
                if (num == null) throw 'Invalid numeric binding "$name"';
                values.setNumber(name, num);
              case Choice(_), CatalogDesignation(_), Text:
                final text = binding.value.asText();
                if (text == null) throw 'Invalid token binding "$name"';
                values.setToken(name, text);
              case Bool:
                final flag = binding.value.asBool();
                if (flag == null) throw 'Invalid boolean binding "$name"';
                values.setBoolean(name, flag);
              case Count:
                final count = switch binding.value {
                  case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
                  case _: null;
                };
                if (count == null) throw 'Invalid count binding "$name"';
                values.setInteger(name, count);
              case Optional(_):
                throw "Optional supplier-bound inputs require an explicit codec";
            }
          }
        }
        if (!found) throw 'Unknown recipe parameter "$name"';
      }
    }
    for (name in required) {
      final reqValue = requested?.get(name);
      if (reqValue == null) throw 'Supplier recipe requires "$name"';
      if (values.get(name) != null) throw "Required input conflicts with bound recipe value";
      values.set(name, reqValue);
    }
    return type.create(values);
  }
}
