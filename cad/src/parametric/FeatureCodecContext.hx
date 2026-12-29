package materia.cad.parametric;

import materia.cad.modeling.Vector;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** What a `FeatureCodec` may use from the document being saved or restored. */
class FeatureCodecContext {
  final remapDocument:Null<(String) -> String>;

  /** `remapDocument` maps a saved document id to the one being decoded into (a clone gets a new id). */
  public function new(final document:Document, ?remapDocument:(String) -> String) {
    this.remapDocument = remapDocument;
  }

  public function resolveElementReference(documentId:String, elementId:String):ElementReference
    return ElementReference(DocumentId(remapDocument == null ? documentId : remapDocument(documentId)),
      ElementId(elementId));

  public function encodeElementReference(value:ElementReference):JsonObject
    return JsonObject.of([
      JsonField("document", JsonValue.Text(value.documentId.value)),
      JsonField("element", JsonValue.Text(value.elementId.value))
    ]);

  public function decodeElementReference(value:JsonValue):ElementReference {
    final obj = value.asObject();
    if (obj == null) throw ParametricError("document element reference is missing");
    return resolveElementReference(string(obj, "document"), string(obj, "element"));
  }

  /** Whether a payload object has a field named `name` (even if null). */
  public function has(record:JsonObject, name:String):Bool return record.has(name);

  /** An optional field of a payload object, or null when absent or JSON null. */
  public function optionalField(record:JsonObject, name:String):Null<JsonValue> {
    final value = record.field(name);
    return value == null || value == JsonValue.Null ? null : value;
  }

  /** An optional string field of a payload object, or null when absent or JSON null. */
  public function optionalString(record:JsonObject, name:String):Null<String> {
    final value = optionalField(record, name);
    if (value == null) return null;
    final text = value.asText();
    if (text == null) throw ParametricError('document field is not a string: $name');
    return text;
  }

  /** An optional number field of a payload object, or null when absent or JSON null. */
  public function optionalNumber(record:JsonObject, name:String):Null<Float> {
    final value = optionalField(record, name);
    if (value == null) return null;
    final result = value.asNumber();
    if (result == null) throw ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw ParametricError('document field is not finite: $name');
    return result;
  }

  /** An optional boolean field of a payload object, or `fallback` when absent or JSON null. */
  public function optionalBool(record:JsonObject, name:String, fallback:Bool = false):Bool {
    final value = optionalField(record, name);
    if (value == null) return fallback;
    final flag = value.asBool();
    if (flag == null) throw ParametricError('document field is not a boolean: $name');
    return flag;
  }

  /** An optional array field of a payload object, or null when absent or JSON null. */
  public function optionalArray(record:JsonObject, name:String):Null<Array<JsonValue>> {
    final value = optionalField(record, name);
    if (value == null) return null;
    final items = value.asList();
    if (items == null) throw ParametricError('document field is not an array: $name');
    return items;
  }

  /** A required array field of a payload object. */
  public function array(record:JsonObject, name:String):Array<JsonValue> {
    final value = record.field(name);
    if (value == null || value == JsonValue.Null) throw ParametricError('document field is missing: $name');
    final items = value.asList();
    if (items == null) throw ParametricError('document field is not an array: $name');
    return items;
  }

  /** A required object field of a payload object. */
  public function object(record:JsonObject, name:String):JsonObject {
    final value = record.field(name);
    if (value == null || value == JsonValue.Null) throw ParametricError('document field is missing: $name');
    final obj = value.asObject();
    if (obj == null) throw ParametricError('document field is not an object: $name');
    return obj;
  }

  /** Requires `value` to be a JSON object. */
  public function requireObject(value:JsonValue, name:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw ParametricError('document field is not an object: $name');
    return obj;
  }

  /** Requires `value` to be a string. */
  public function stringValue(value:JsonValue, name:String):String {
    final text = value.asText();
    if (text == null) throw ParametricError('document field is not a string: $name');
    return text;
  }

  /** Requires `value` to be a finite whole-number integer. */
  public function integerValue(value:JsonValue, name:String):Int {
    final number = value.asNumber();
    if (number == null) throw ParametricError('document field is not a number: $name');
    if (!Math.isFinite(number)) throw ParametricError('document field is not finite: $name');
    if (Math.ffloor(number) != number
      || Math.abs(number) > 2147483647) {
      throw ParametricError('document field is not an integer: $name');
    }
    return number.toInt();
  }

  /** An earlier feature of the document being decoded, by saved id. */
  @:borrowed public function feature(id:Int):Feature {
    final found = document.featureById(id);
    if (found == null) throw ParametricError('feature dependency is missing: $id');
    return found;
  }

  /** A feature's saved id. */
  public function featureId(feature:Feature):Int {
    if (feature.document != document) throw ParametricError("dependency belongs to another document");
    return feature.id.toInt();
  }

  public function encodeVector(value:Vector):JsonObject
    return JsonObject.of([
      JsonField("x", JsonValue.Number(value.x)),
      JsonField("y", JsonValue.Number(value.y)),
      JsonField("z", JsonValue.Number(value.z))
    ]);

  public function decodeVector(value:JsonValue):Vector {
    final obj = value.asObject();
    if (obj == null) throw ParametricError("document vector is missing");
    return Vector(number(obj, "x"), number(obj, "y"), number(obj, "z"));
  }

  /** A required finite number field of a payload object. */
  public function number(record:JsonObject, name:String):Float {
    final result = record.number(name);
    if (result == null) throw ParametricError('document field is not a number: $name');
    if (!Math.isFinite(result)) throw ParametricError('document field is not finite: $name');
    return result;
  }

  /** A required string field of a payload object. */
  public function string(record:JsonObject, name:String):String {
    final value = record.string(name);
    if (value == null) throw ParametricError('document field is not a string: $name');
    return value;
  }

  /** A required whole-number field of a payload object. */
  public function integer(record:JsonObject, name:String):Int {
    final value = number(record, name);
    if (Math.ffloor(value) != value
      || Math.abs(value) > 2147483647) {
      throw ParametricError('document field is not an integer: $name');
    }
    return value.toInt();
  }

  /** A required boolean field of a payload object. */
  public function boolean(record:JsonObject, name:String):Bool {
    final value = record.bool(name);
    if (value == null) throw ParametricError('document field is not a boolean: $name');
    return value;
  }

  /** A required field of a payload object, whatever its type. */
  public function field(record:JsonObject, name:String):JsonValue {
    final value = record.field(name);
    if (value == null || value == JsonValue.Null) throw ParametricError('document field is missing: $name');
    return value;
  }

  /** A face or edge selection rule as saved. */
  public function encodeSelection(selection:Null<SelectionRecipe>):JsonValue {
    if (selection == null) return JsonValue.Null;
    return JsonValue.Object(JsonObject.of([
      JsonField("kind", JsonValue.Text(selection.kind)),
      JsonField("geometry", JsonValue.Text(selection.geometry)),
      JsonField("parallel",
        selection.parallel == null ? JsonValue.Null : JsonValue.Object(encodeVector(selection.parallel))),
      JsonField("position", JsonValue.Text(selection.position)),
      JsonField("axis", JsonValue.Object(encodeVector(selection.axis))),
      JsonField("expectedCount", JsonValue.Integer(Int64.ofInt(selection.expectedCount))),
      JsonField("tolerance", JsonValue.Number(selection.tolerance)),
      JsonField("elementName",
        selection.elementName == null ? JsonValue.Null : JsonValue.Text(selection.elementName)),
      JsonField("picks", selection.selectionSet == null ? JsonValue.Null
        : JsonValue.List([for (member in selection.selectionSet.members()) JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(member.elementName ?? throw ParametricError("Missing edge name"))),
          JsonField("geometry", JsonValue.Text(member.geometry))
        ]))]))
    ]));
  }

  public function decodeSelection(value:JsonValue):SelectionRecipe {
    final record = value.asObject();
    if (record == null) throw ParametricError("document selection is missing");
    final picks = optionalArray(record, "picks");
    final parallel = optionalField(record, "parallel");
    return SelectionRecipe(string(record, "kind"), string(record, "geometry"),
      parallel == null ? null : decodeVector(parallel),
      string(record, "position"), decodeVector(field(record, "axis")), integer(record, "expectedCount"),
      {tolerance: number(record, "tolerance"),
      elementName: optionalString(record, "elementName"),
      selectionSet: picks == null ? null : SelectionSet([for (item in picks) {
        final pick = item.asObject() ?? throw ParametricError("Missing edge pick");
        SelectionRecipe("edge", string(pick, "geometry"), null, "all", null, 1,
          {elementName: string(pick, "name")});
      }])});
  }
}
