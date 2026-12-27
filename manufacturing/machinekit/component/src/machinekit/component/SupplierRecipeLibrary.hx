package machinekit.component;

import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;

/** Supplier bindings instantiate existing recipes; this class contains no geometry code.
 * Bound size/material inputs cannot be overridden. Required cut-length inputs remain explicit.
 */
class SupplierRecipeLibrary {
  final registry:ComponentRegistry;
  final bindings:Map<String, JsonObject> = [];

  public function new(text:String, registry:ComponentRegistry) {
    this.registry = registry;
    var data = JsonText.parse(text, "supplier recipe library").asObject();
    if (data == null || data.int("schema_version") != 1) throw "Unsupported supplier recipe library";
    var recipes = data.array("recipes");
    if (recipes == null) throw "Unsupported supplier recipe library";
    for (rawEntry in recipes) {
      var entry = rawEntry.asObject();
      if (entry == null) throw "Invalid supplier recipe entry";
      var supplierId = entry.string("supplier_id");
      var sku = entry.string("sku");
      if (supplierId == null || sku == null) throw "Invalid supplier recipe identity";
      var key = supplierId + ":" + sku;
      if (bindings.exists(key)) throw 'Duplicate supplier recipe "$key"';
      var typeId = entry.string("type_id");
      if (typeId == null) throw 'Invalid supplier recipe type_id for "$key"';
      if (!registry.has(typeId)) throw 'Unregistered supplier recipe "$typeId"';
      bindings.set(key, entry);
    }
  }

  public function create(supplierId:String, sku:String, ?requested:ComponentValues):MachineComponent {
    var entry = bindings.get(supplierId + ":" + sku);
    if (entry == null) throw "No generator binding for supplier SKU";
    var typeId = entry.string("type_id");
    if (typeId == null) throw "Invalid supplier recipe type_id";
    var type = registry.byId(typeId), values = new ComponentValues();
    var rawRequired = entry.array("required_inputs");
    if (rawRequired == null) throw "Invalid supplier recipe required_inputs";
    var required:Array<String> = [for (item in rawRequired) {
      var name = item.asText();
      if (name == null) throw "Invalid supplier recipe required_inputs";
      name;
    }];
    if (requested != null) {
      for (name in requested.names()) {
        if (!required.contains(name))
          throw 'Cannot override supplier-bound parameter "$name"';
      }
    }
    var valuesObj = entry.object("values");
    if (valuesObj != null) {
      for (binding in valuesObj) {
        var name = binding.name;
        var found = false;
        for (parameter in type.parameters()) {
          if (parameter.name == name) {
            found = true;
            switch parameter.type {
              case Scalar, Length, Angle:
                var num = binding.value.asNumber();
                if (num == null) throw 'Invalid numeric binding "$name"';
                values.setNumber(name, num);
              case Choice(_), CatalogDesignation(_), Text:
                var text = binding.value.asText();
                if (text == null) throw 'Invalid token binding "$name"';
                values.setToken(name, text);
              case Bool:
                var flag = binding.value.asBool();
                if (flag == null) throw 'Invalid boolean binding "$name"';
                values.setBoolean(name, flag);
              case Count:
                var count = switch binding.value {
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
      var reqValue = requested?.get(name);
      if (reqValue == null) throw 'Supplier recipe requires "$name"';
      if (values.get(name) != null) throw "Required input conflicts with bound recipe value";
      values.set(name, reqValue);
    }
    return type.create(values);
  }
}
