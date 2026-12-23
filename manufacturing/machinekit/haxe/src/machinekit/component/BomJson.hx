package machinekit.component;

import materia.project.JsonText;

/** Read the version-one BOM envelope; consumers validate the fields they use. */
class BomJson {
  public static function parse(json:String):machinekit.bomschema.BomV1.Document {
    var parsed = JsonText.parse(json, "BOM");
    var obj = parsed.asObject();
    if (obj == null || obj.string("schema") != "machinekit.bom" || obj.int("version") != 1)
      throw "Unsupported BOM schema or version";
    var assembly = obj.field("assembly"), procurement = obj.field("procurement");
    if (assembly == null || assembly == Null || procurement == null || procurement == Null)
      throw "Incomplete BOM document";
    return {
      schema: "machinekit.bom",
      version: 1,
      machineId: text(obj, "machineId"),
      sourceCommit: text(obj, "sourceCommit"),
      generatedAt: text(obj, "generatedAt"),
      assembly: assembly,
      procurement: (cast cadkit.parametric.DocumentCodec.fromJson(procurement): Array<machinekit.bomschema.BomV1.Line>)
    };
  }

  static function text(obj:std.json.JsonObject, name:String):String {
    var value = obj.string(name);
    if (value == null) throw 'Incomplete BOM document: $name';
    return value;
  }
}
