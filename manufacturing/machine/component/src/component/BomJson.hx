package materia.machine.component;

import materia.machine.bomschema.BomV1.Item;
import materia.machine.bomschema.BomV1.Line;
import materia.machine.bomschema.BomV1.Procurement;
import materia.machine.bomschema.BomV1.Quantity;
import materia.project.JsonText;
import std.json.JsonObject;
import std.json.JsonValue;

/** Read the version-one BOM envelope; consumers validate the fields they use. */
class BomJson {
  public static function parse(json:String):materia.machine.bomschema.BomV1.Document {
    final parsed = JsonText.parse(json, "BOM");
    final obj = parsed.asObject();
    if (obj == null || obj.string("schema") != "machinekit.bom" || obj.int("version") != 1)
      throw "Unsupported BOM schema or version";
    final assembly = obj.field("assembly");
    final procurement = obj.field("procurement");
    if (assembly == null || assembly == Null || procurement == null || procurement == Null)
      throw "Incomplete BOM document";
    final lines = procurement.asList() ?? throw "Incomplete BOM document: procurement";
    return {
      schema: "machinekit.bom",
      version: 1,
      machineId: text(obj, "machineId"),
      sourceCommit: text(obj, "sourceCommit"),
      generatedAt: text(obj, "generatedAt"),
      assembly: assembly,
      procurement: [for (value in lines) line(value)]
    };
  }

  static function line(value:JsonValue):Line {
    final row = object(value, "procurement line");
    return {item: item(object(row.field("item"), "item")),
      uses: [for (use in rows(row, "uses")) {
        final entry = object(use, "use");
        {kind: text(entry, "kind"), path: text(entry, "path"), quantity: quantity(entry)};
      }]};
  }

  static function item(row:JsonObject):Item return {partNumber: text(row, "partNumber"),
    description: text(row, "description"),
    quantity: quantity(row),
    material: row.string("material"),
    typeId: row.string("typeId"),
    valuesKey: row.string("valuesKey"),
    familyId: row.string("familyId"),
    manufacturingVariant: row.string("manufacturingVariant"),
    manufacturingProcess: row.string("manufacturingProcess"),
    properties: row.field("properties"),
    cuts: [for (cut in rows(row, "cuts")) {
      final entry = object(cut, "cut");
      {length: number(entry, "length"), count: entry.int("count") ?? throw "Incomplete BOM document: count"};
    }],
      includedIn: row.string("includedIn"),
      procurement: procurement(row.object("procurement")),
      maturity: row.string("maturity"),
      requirements: [for (requirement in rows(row, "requirements")) {
    final entry = object(requirement, "requirement");
    {
      name: text(entry, "name"),
      min: entry.string("min"),
      max: entry.string("max"),
      nominal: entry.string("nominal"),
      unit: text(entry, "unit")
    };
  }],
    fingerprint: row.string("fingerprint"),
    releasedRevision: row.string("releasedRevision"),
    releaseCurrent: row.bool("releaseCurrent")};

  static function procurement(row:Null<JsonObject>):Null<Procurement> return row == null ? null : {
    kind: text(row, "kind"),
    process: row.string("process"),
    manufacturer: row.string("manufacturer"),
    mpn: row.string("mpn"),
    standard: row.string("standard")
  };

  static function quantity(owner:JsonObject):Quantity {
    final row = object(owner.field("quantity"), "quantity");
    return {value: number(row, "value"), unit: text(row, "unit")};
  }

  static function rows(obj:JsonObject, name:String):Array<JsonValue>
    return obj.array(name) ?? throw 'Incomplete BOM document: $name';

  static function object(value:Null<JsonValue>, name:String):JsonObject
    return value?.asObject() ?? throw 'Incomplete BOM document: $name';

  static function number(obj:JsonObject, name:String):Float
    return obj.number(name) ?? throw 'Incomplete BOM document: $name';

  static function text(obj:JsonObject, name:String):String {
    final value = obj.string(name);
    if (value == null) throw 'Incomplete BOM document: $name';
    return value;
  }
}
