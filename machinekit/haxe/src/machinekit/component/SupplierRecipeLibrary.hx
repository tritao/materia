package machinekit.component;

/** Supplier bindings instantiate existing recipes; this class contains no geometry code.
 * Bound size/material inputs cannot be overridden. Required cut-length inputs remain explicit.
 */
class SupplierRecipeLibrary {
  final registry:ComponentRegistry;
  final bindings:Map<String, Dynamic> = [];

  public function new(text:String, registry:ComponentRegistry) {
    this.registry = registry;
    var data:Dynamic = cadkit.parametric.DocumentCodec.parseJson(text);
    if (data.schema_version != 1) throw "Unsupported supplier recipe library";
    if (!(data.recipes is Array)) throw "Unsupported supplier recipe library";
    var recipes:Array<Dynamic> = cast data.recipes;
    for (entry in recipes) {
      var key = entry.supplier_id + ":" + entry.sku;
      if (bindings.exists(key)) throw 'Duplicate supplier recipe "$key"';
      if (!(entry.type_id is String)) throw 'Invalid supplier recipe type_id for "$key"';
      var typeId:String = cast entry.type_id;
      if (!registry.has(typeId)) throw 'Unregistered supplier recipe "$typeId"';
      bindings.set(key, entry);
    }
  }

  public function create(supplierId:String, sku:String, ?requested:ComponentValues):MachineComponent {
    var entry = bindings.get(supplierId + ":" + sku);
    if (entry == null) throw "No generator binding for supplier SKU";
    if (!(entry.type_id is String)) throw "Invalid supplier recipe type_id";
    var typeId:String = cast entry.type_id;
    var type = registry.byId(typeId), values = new ComponentValues();
    if (!(entry.required_inputs is Array)) throw "Invalid supplier recipe required_inputs";
    var required:Array<String> = cast entry.required_inputs;
    if (requested != null) for (name in requested.names()) if (required.indexOf(name)
      < 0) throw 'Cannot override supplier-bound parameter "$name"';
    var valuesObj = materia.project.CanonicalJson.toJsonValue(entry.values).asObject();
    if (valuesObj != null) for (binding in valuesObj) {
      var name = binding.name;
      var found = false;
      for (parameter in type.parameters()) if (parameter.name == name) {
        found = true;
        var raw:Dynamic = cadkit.parametric.DocumentCodec.fromJson(binding.value);
        switch parameter.type {
          case Scalar, Length, Angle:
            if (!(raw is Float) && !(raw is Int)) throw 'Invalid numeric binding "$name"';
            values.setNumber(name, raw);
          case Choice(_), CatalogDesignation(_), Text:
            if (!(raw is String)) throw 'Invalid token binding "$name"';
            values.setToken(name, raw);
          case Bool:
            if (!(raw is Bool)) throw 'Invalid boolean binding "$name"';
            values.setBoolean(name, raw);
          case Count:
            if (!(raw is Int)) throw 'Invalid count binding "$name"';
            values.setInteger(name, raw);
          case Optional(_):
            throw "Optional supplier-bound inputs require an explicit codec";
        }
      }
      if (!found) throw 'Unknown recipe parameter "$name"';
    }
    for (name in required) {
      var reqValue = requested == null ? null : requested.get(name);
      if (reqValue == null) throw 'Supplier recipe requires "$name"';
      if (values.get(name) != null) throw "Required input conflicts with bound recipe value";
      values.set(name, reqValue);
    }
    return type.create(values);
  }
}
