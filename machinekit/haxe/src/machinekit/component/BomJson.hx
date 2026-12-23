package machinekit.component;

/** Read the version-one BOM envelope; consumers validate the fields they use. */
class BomJson {
  public static function parse(json:String):machinekit.bomschema.BomV1.Document {
    var parsed = std.json.Json.parse(json).unwrap();
    var obj = parsed.asObject();
    if (obj == null || obj.string("schema") != "machinekit.bom" || obj.int("version") != 1)
      throw "Unsupported BOM schema or version";
    if (!obj.has("assembly") || obj.field("assembly") == Null || !obj.has("procurement")
      || obj.field("procurement") == Null)
      throw "Incomplete BOM document";
    return (cast cadkit.parametric.DocumentCodec.fromJson(parsed):machinekit.bomschema.BomV1.Document);
  }
}
