package cadkit.parametric;

import cadkit.modeling.Vector;
import std.json.JsonObject;
import std.json.JsonValue;

/** What a `FeatureCodec` may use from the document being saved or restored. */
class FeatureCodecContext {
  final document:Document;
  final remapDocument:Null<String->String>;

  /** `remapDocument` maps a saved document id to the one being decoded into (a clone gets a new id). */
  public function new(document:Document, ?remapDocument:String->String) {
    this.document = document;
    this.remapDocument = remapDocument;
  }

  static function asObject(record:Dynamic):Null<JsonObject> {
    if (record == null) return null;
    if ((record is JsonObject)) return cast record;
    if ((record is JsonValue)) return (cast record:JsonValue).asObject();
    return DocumentCodec.toJsonValue(record).asObject();
  }

  public function encodeElementReference(value:ElementReference):Dynamic
    return {document: value.documentId.value, element: value.elementId.value};

  public function decodeElementReference(value:Dynamic):ElementReference {
    if (value == null) throw new ParametricError("document element reference is missing");
    var documentId = string(value, "document");
    return new ElementReference(new DocumentId(remapDocument == null ? documentId : remapDocument(documentId)),
      new ElementId(string(value, "element")));
  }

  /** Whether a payload object has a field named `name` (even if null). */
  public function has(record:Dynamic, name:String):Bool {
    var obj = asObject(record);
    return obj != null && obj.has(name);
  }

  /** An optional field of a payload object, or null when absent or JSON null. */
  public function optionalField(record:Dynamic, name:String):Null<JsonValue> {
    var obj = asObject(record);
    var value = obj == null ? null : obj.field(name);
    return value == null || value == JsonValue.Null ? null : value;
  }

  /** An optional string field of a payload object, or null when absent or JSON null. */
  public function optionalString(record:Dynamic, name:String):Null<String> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var text = value.asText();
    if (text == null) throw new ParametricError('document field is not a string: $name');
    return text;
  }

  /** An optional number field of a payload object, or null when absent or JSON null. */
  public function optionalNumber(record:Dynamic, name:String):Null<Float> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var result = value.asNumber();
    if (result == null) throw new ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw new ParametricError('document field is not finite: $name');
    return result;
  }

  /** An optional boolean field of a payload object, or `fallback` when absent or JSON null. */
  public function optionalBool(record:Dynamic, name:String, fallback:Bool = false):Bool {
    var value = optionalField(record, name);
    if (value == null) return fallback;
    var flag = value.asBool();
    if (flag == null) throw new ParametricError('document field is not a boolean: $name');
    return flag;
  }

  /** An optional array field of a payload object, or null when absent or JSON null. */
  public function optionalArray(record:Dynamic, name:String):Null<Array<Dynamic>> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var items = value.asList();
    if (items == null) throw new ParametricError('document field is not an array: $name');
    return [for (item in items) DocumentCodec.fromJson(item)];
  }

  /** A required array field of a payload object. */
  public function array(record:Dynamic, name:String):Array<Dynamic> {
    var obj = asObject(record);
    var value = obj == null ? null : obj.field(name);
    if (value == null || value == JsonValue.Null) throw new ParametricError('document field is missing: $name');
    var items = value.asList();
    if (items == null) throw new ParametricError('document field is not an array: $name');
    return [for (item in items) DocumentCodec.fromJson(item)];
  }

  /** An earlier feature of the document being decoded, by saved id. */
  public function feature(id:Int):Feature {
    var found = document.featureById(id);
    if (found == null) throw new ParametricError('feature dependency is missing: $id');
    return found;
  }

  /** A feature's saved id. */
  public function featureId(feature:Feature):Int {
    if (feature.document != document) throw new ParametricError("dependency belongs to another document");
    return feature.id.toInt();
  }

  public function encodeVector(value:Vector):Dynamic return {x: value.x, y: value.y, z: value.z};

  public function decodeVector(value:Dynamic):Vector {
    if (value == null) throw new ParametricError("document vector is missing");
    return new Vector(number(value, "x"), number(value, "y"), number(value, "z"));
  }

  /** A required finite number field of a payload object. */
  public function number(record:Dynamic, name:String):Float {
    var obj = asObject(record);
    var result = obj == null ? null : obj.number(name);
    if (result == null) throw new ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw new ParametricError('document field is not finite: $name');
    return result;
  }

  /** A required string field of a payload object. */
  public function string(record:Dynamic, name:String):String {
    var obj = asObject(record);
    var value = obj == null ? null : obj.string(name);
    if (value == null) throw new ParametricError('document field is not a string: $name');
    return value;
  }

  /** A required whole-number field of a payload object. */
  public function integer(record:Dynamic, name:String):Int {
    var value = number(record, name);
    if (Math.ffloor(value) != value
      || Math.abs(value) > 2147483647) throw new ParametricError('document field is not an integer: $name');
    return value.toInt();
  }

  /** A required boolean field of a payload object. */
  public function boolean(record:Dynamic, name:String):Bool {
    var obj = asObject(record);
    var value = obj == null ? null : obj.bool(name);
    if (value == null) throw new ParametricError('document field is not a boolean: $name');
    return value;
  }

  /** A required field of a payload object, whatever its type. */
  public function field(record:Dynamic, name:String):Dynamic {
    var obj = asObject(record);
    var value = obj == null ? null : obj.field(name);
    if (value == null || value == JsonValue.Null) throw new ParametricError('document field is missing: $name');
    return value;
  }

  /** A face or edge selection rule as saved. */
  public function encodeSelection(selection:Null<SelectionRecipe>):Dynamic {
    if (selection == null) return null;
    return {
      kind: selection.kind,
      geometry: selection.geometry,
      parallel: selection.parallel == null ? null : encodeVector(selection.parallel),
      position: selection.position,
      axis: encodeVector(selection.axis),
      expectedCount: selection.expectedCount,
      tolerance: selection.tolerance,
      picks: selection.selectionSet == null ? null : [for (member in selection.selectionSet.members())
        {name:member.elementName, geometry:member.geometry}],
      elementName: selection.elementName
    };
  }

  public function decodeSelection(record:Dynamic):SelectionRecipe {
    if (record == null) throw new ParametricError("document selection is missing");
    final picks = optionalArray(record, "picks");
    var parallel = optionalField(record, "parallel");
    return new SelectionRecipe(string(record, "kind"), string(record, "geometry"),
      parallel == null ? null : decodeVector(parallel),
      string(record, "position"), decodeVector(field(record, "axis")), integer(record, "expectedCount"),
      number(record, "tolerance"), optionalString(record, "elementName"),
      picks == null ? null : new SelectionSet([for (pick in picks)
        new SelectionRecipe("edge", string(pick, "geometry"), elementName:string(pick, "name"))]));
  }
}
