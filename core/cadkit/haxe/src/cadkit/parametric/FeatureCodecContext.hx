package cadkit.parametric;

import cadkit.modeling.Vector;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** What a `FeatureCodec` may use from the document being saved or restored. */
class FeatureCodecContext {
  final document:Document;
  final remapDocument:Null<(String) -> String>;

  /** `remapDocument` maps a saved document id to the one being decoded into (a clone gets a new id). */
  public function new(document:Document, ?remapDocument:(String) -> String) {
    this.document = document;
    this.remapDocument = remapDocument;
  }

  public function resolveElementReference(documentId:String, elementId:String):ElementReference
    return new ElementReference(new DocumentId(remapDocument == null ? documentId : remapDocument(documentId)),
      new ElementId(elementId));

  public function encodeElementReference(value:ElementReference):JsonObject
    return JsonObject.of([
      new JsonField("document", JsonValue.Text(value.documentId.value)),
      new JsonField("element", JsonValue.Text(value.elementId.value))
    ]);

  public function decodeElementReference(value:JsonValue):ElementReference {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError("document element reference is missing");
    return resolveElementReference(string(obj, "document"), string(obj, "element"));
  }

  /** Whether a payload object has a field named `name` (even if null). */
  public function has(record:JsonObject, name:String):Bool return record.has(name);

  /** An optional field of a payload object, or null when absent or JSON null. */
  public function optionalField(record:JsonObject, name:String):Null<JsonValue> {
    var value = record.field(name);
    return value == null || value == JsonValue.Null ? null : value;
  }

  /** An optional string field of a payload object, or null when absent or JSON null. */
  public function optionalString(record:JsonObject, name:String):Null<String> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var text = value.asText();
    if (text == null) throw new ParametricError('document field is not a string: $name');
    return text;
  }

  /** An optional number field of a payload object, or null when absent or JSON null. */
  public function optionalNumber(record:JsonObject, name:String):Null<Float> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var result = value.asNumber();
    if (result == null) throw new ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw new ParametricError('document field is not finite: $name');
    return result;
  }

  /** An optional boolean field of a payload object, or `fallback` when absent or JSON null. */
  public function optionalBool(record:JsonObject, name:String, fallback:Bool = false):Bool {
    var value = optionalField(record, name);
    if (value == null) return fallback;
    var flag = value.asBool();
    if (flag == null) throw new ParametricError('document field is not a boolean: $name');
    return flag;
  }

  /** An optional array field of a payload object, or null when absent or JSON null. */
  public function optionalArray(record:JsonObject, name:String):Null<Array<JsonValue>> {
    var value = optionalField(record, name);
    if (value == null) return null;
    var items = value.asList();
    if (items == null) throw new ParametricError('document field is not an array: $name');
    return items;
  }

  /** A required array field of a payload object. */
  public function array(record:JsonObject, name:String):Array<JsonValue> {
    var value = record.field(name);
    if (value == null || value == JsonValue.Null) throw new ParametricError('document field is missing: $name');
    var items = value.asList();
    if (items == null) throw new ParametricError('document field is not an array: $name');
    return items;
  }

  /** A required object field of a payload object. */
  public function object(record:JsonObject, name:String):JsonObject {
    var value = record.field(name);
    if (value == null || value == JsonValue.Null) throw new ParametricError('document field is missing: $name');
    var obj = value.asObject();
    if (obj == null) throw new ParametricError('document field is not an object: $name');
    return obj;
  }

  /** Requires `value` to be a JSON object. */
  public function requireObject(value:JsonValue, name:String):JsonObject {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError('document field is not an object: $name');
    return obj;
  }

  /** Requires `value` to be a string. */
  public function stringValue(value:JsonValue, name:String):String {
    var text = value.asText();
    if (text == null) throw new ParametricError('document field is not a string: $name');
    return text;
  }

  /** Requires `value` to be a finite whole-number integer. */
  public function integerValue(value:JsonValue, name:String):Int {
    var number = value.asNumber();
    if (number == null) throw new ParametricError('document field is not a number: $name');
    if (!Math.isFinite(number)) throw new ParametricError('document field is not finite: $name');
    if (Math.ffloor(number) != number
      || Math.abs(number) > 2147483647) {
      throw new ParametricError('document field is not an integer: $name');
    }
    return number.toInt();
  }

  /** An earlier feature of the document being decoded, by saved id. */
  @:borrowed public function feature(id:Int):Feature {
    var found = document.featureById(id);
    if (found == null) throw new ParametricError('feature dependency is missing: $id');
    return found;
  }

  /** A feature's saved id. */
  public function featureId(feature:Feature):Int {
    if (feature.document != document) throw new ParametricError("dependency belongs to another document");
    return feature.id.toInt();
  }

  public function encodeVector(value:Vector):JsonObject
    return JsonObject.of([
      new JsonField("x", JsonValue.Number(value.x)),
      new JsonField("y", JsonValue.Number(value.y)),
      new JsonField("z", JsonValue.Number(value.z))
    ]);

  public function decodeVector(value:JsonValue):Vector {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError("document vector is missing");
    return new Vector(number(obj, "x"), number(obj, "y"), number(obj, "z"));
  }

  /** A required finite number field of a payload object. */
  public function number(record:JsonObject, name:String):Float {
    var result = record.number(name);
    if (result == null) throw new ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw new ParametricError('document field is not finite: $name');
    return result;
  }

  /** A required string field of a payload object. */
  public function string(record:JsonObject, name:String):String {
    var value = record.string(name);
    if (value == null) throw new ParametricError('document field is not a string: $name');
    return value;
  }

  /** A required whole-number field of a payload object. */
  public function integer(record:JsonObject, name:String):Int {
    var value = number(record, name);
    if (Math.ffloor(value) != value
      || Math.abs(value) > 2147483647) {
      throw new ParametricError('document field is not an integer: $name');
    }
    return value.toInt();
  }

  /** A required boolean field of a payload object. */
  public function boolean(record:JsonObject, name:String):Bool {
    var value = record.bool(name);
    if (value == null) throw new ParametricError('document field is not a boolean: $name');
    return value;
  }

  /** A required field of a payload object, whatever its type. */
  public function field(record:JsonObject, name:String):JsonValue {
    var value = record.field(name);
    if (value == null || value == JsonValue.Null) throw new ParametricError('document field is missing: $name');
    return value;
  }

  /** A face or edge selection rule as saved. */
  public function encodeSelection(selection:Null<SelectionRecipe>):JsonValue {
    if (selection == null) return JsonValue.Null;
    return JsonValue.Object(JsonObject.of([
      new JsonField("kind", JsonValue.Text(selection.kind)),
      new JsonField("geometry", JsonValue.Text(selection.geometry)),
      new JsonField("parallel",
        selection.parallel == null ? JsonValue.Null : JsonValue.Object(encodeVector(selection.parallel))),
      new JsonField("position", JsonValue.Text(selection.position)),
      new JsonField("axis", JsonValue.Object(encodeVector(selection.axis))),
      new JsonField("expectedCount", JsonValue.Integer(Int64.ofInt(selection.expectedCount))),
      new JsonField("tolerance", JsonValue.Number(selection.tolerance)),
      new JsonField("elementName",
        selection.elementName == null ? JsonValue.Null : JsonValue.Text(selection.elementName)),
      new JsonField("picks", selection.selectionSet == null ? JsonValue.Null
        : JsonValue.List([for (member in selection.selectionSet.members()) JsonValue.Object(JsonObject.of([
          new JsonField("name", JsonValue.Text(member.elementName ?? throw new ParametricError("Missing edge name"))),
          new JsonField("geometry", JsonValue.Text(member.geometry))
        ]))]))
    ]));
  }

  public function decodeSelection(value:JsonValue):SelectionRecipe {
    var record = value.asObject();
    if (record == null) throw new ParametricError("document selection is missing");
    final picks = optionalArray(record, "picks");
    var parallel = optionalField(record, "parallel");
    return new SelectionRecipe(string(record, "kind"), string(record, "geometry"),
      parallel == null ? null : decodeVector(parallel),
      string(record, "position"), decodeVector(field(record, "axis")), integer(record, "expectedCount"),
      number(record, "tolerance"), optionalString(record, "elementName"),
      picks == null ? null : new SelectionSet([for (item in picks) {
        final pick = item.asObject() ?? throw new ParametricError("Missing edge pick");
        new SelectionRecipe("edge", string(pick, "geometry"), elementName: string(pick, "name"));
      }]));
  }
}
