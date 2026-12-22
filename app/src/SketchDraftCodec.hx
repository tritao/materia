package app;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolverSettings;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Versioned persistence for the editor's isolated, possibly unfinished sketch draft. */
class SketchDraftCodec {
  public static inline var FORMAT:String = "cadkit.sketch-draft";
  public static inline var VERSION:Int = 2;
  static inline var MAX_ITEMS:Int = 10000;

  public static function encode(sketch:ConstrainedSketch, featureIndex:Int):String {
    if (sketch == null || featureIndex < -1) throw "invalid sketch draft state";
    var authoredPoints = sketch.points();
    var authoredEntities = sketch.entities();
    var authoredConstraints = sketch.constraints();
    if (authoredPoints.length > MAX_ITEMS || authoredEntities.length > MAX_ITEMS
      || authoredConstraints.length > MAX_ITEMS) throw "sketch draft exceeds the persistence item limit";
    var points:Array<JsonValue> = [for (point in authoredPoints) JsonValue.Object(JsonObject.of([
      new JsonField("id", JsonValue.Text(point.id)),
      new JsonField("x", JsonValue.Number(point.x)),
      new JsonField("y", JsonValue.Number(point.y))
    ]))];
    var entities:Array<JsonValue> = [];
    for (entity in authoredEntities) {
      var fields:Array<JsonField> = [
        new JsonField("id", JsonValue.Text(entity.id)),
        new JsonField("kind", JsonValue.Text(entity.kind)),
        new JsonField("first", JsonValue.Text(entity.first)),
        new JsonField("second", optionalJsonText(entity.second)),
        new JsonField("third", optionalJsonText(entity.third)),
        new JsonField("radius", JsonValue.Number(entity.radius)),
        new JsonField("clockwise", JsonValue.Bool(entity.clockwise)),
        new JsonField("construction", JsonValue.Bool(entity.construction))
      ];
      var fourth = entity.fourth;
      if (fourth != null) fields.push(new JsonField("fourth", JsonValue.Text(fourth)));
      if (entity.kind == "spline") {
        fields.push(new JsonField("controls", JsonValue.List([for (c in entity.controls) JsonValue.Text(c)])));
        fields.push(new JsonField("degree", JsonValue.Integer(Int64.ofInt(entity.degree))));
      }
      entities.push(JsonValue.Object(JsonObject.of(fields)));
    }
    var constraints:Array<JsonValue> = [];
    for (constraint in authoredConstraints) {
      var fields:Array<JsonField> = [
        new JsonField("id", JsonValue.Text(constraint.id)),
        new JsonField("kind", JsonValue.Text(constraint.kind)),
        new JsonField("first", JsonValue.Text(constraint.first)),
        new JsonField("second", optionalJsonText(constraint.second)),
        new JsonField("third", optionalJsonText(constraint.third)),
        new JsonField("value", JsonValue.Number(constraint.value))
      ];
      if (constraint.reference) fields.push(new JsonField("reference", JsonValue.Bool(true)));
      if (constraint.inactive) fields.push(new JsonField("inactive", JsonValue.Bool(true)));
      constraints.push(JsonValue.Object(JsonObject.of(fields)));
    }
    var encoded = Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("format", JsonValue.Text(FORMAT)),
      new JsonField("version", JsonValue.Integer(Int64.ofInt(VERSION))),
      new JsonField("featureIndex", JsonValue.Integer(Int64.ofInt(featureIndex))),
      new JsonField("sketch", JsonValue.Object(JsonObject.of([
        new JsonField("units", JsonValue.Text(sketch.units)),
        new JsonField("plane", JsonValue.Object(JsonObject.of([
          new JsonField("origin", vector(sketch.plane.origin)),
          new JsonField("xDirection", vector(sketch.plane.xDirection)),
          new JsonField("normal", vector(sketch.plane.normal))
        ]))),
        new JsonField("settings", JsonValue.Object(JsonObject.of([
          new JsonField("tolerance", JsonValue.Number(sketch.settings.tolerance)),
          new JsonField("rankTolerance", JsonValue.Number(sketch.settings.rankTolerance)),
          new JsonField("maxIterations", JsonValue.Integer(Int64.ofInt(sketch.settings.maxIterations))),
          new JsonField("initialDamping", JsonValue.Number(sketch.settings.initialDamping))
        ]))),
        new JsonField("points", JsonValue.List(points)),
        new JsonField("entities", JsonValue.List(entities)),
        new JsonField("patterns", JsonValue.List([for (p in sketch.patterns()) JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(p.id)),
          new JsonField("count", JsonValue.Integer(Int64.ofInt(p.count))),
          new JsonField("members", JsonValue.List([for (id in p.members) JsonValue.Text(id)])),
          new JsonField("helpers", JsonValue.List([for (id in p.helpers) JsonValue.Text(id)])),
          new JsonField("links", JsonValue.List([for (id in p.links) JsonValue.Text(id)]))
        ]))])),
        new JsonField("constraints", JsonValue.List(constraints))
      ])))
    ])));
    if (encoded.length > 10000000) throw "sketch draft exceeds the persistence size limit";
    return encoded;
  }

  public static function decode(text:String):SketchDraftRecord {
    if (text == null
      || text.length == 0 || text.length > 10000000 || containsNul(text)) throw "invalid sketch draft data";
    var root:JsonObject;
    try {
      var parsed = Json.parse(text).unwrap().asObject();
      if (parsed == null) throw "invalid sketch draft JSON";
      root = parsed;
    } catch (_:Exception) throw "invalid sketch draft JSON";
    if (stringField(root,
      "format") != FORMAT || integerField(root, "version") != VERSION) throw "unsupported sketch draft format";
    var featureIndex = integerField(root, "featureIndex");
    if (featureIndex < -1) throw "invalid sketch draft feature index";

    var source = objectField(root, "sketch");
    var units = stringField(source, "units");
    var planeRecord = objectField(source, "plane");
    var settingsRecord = objectField(source, "settings");
    var origin = vectorField(planeRecord, "origin");
    var xDirection = vectorField(planeRecord, "xDirection");
    var normal = vectorField(planeRecord, "normal");
    if (xDirection.length() < 1e-10 || normal.length() < 1e-10
      || Math.abs(xDirection.normalized().dot(normal.normalized())) > 1e-10) throw "invalid sketch workplane axes";
    var plane = new Plane(origin, xDirection, normal);
    var settings = new SolverSettings(positiveField(settingsRecord, "tolerance"),
      positiveField(settingsRecord, "rankTolerance"),
      boundedInteger(settingsRecord, "maxIterations", 1, 10000),
      positiveField(settingsRecord, "initialDamping"));
    var sketch = new ConstrainedSketch(plane, units, settings);
    for (entry in arrayField(source, "points")) {
      var record = requireObject(entry, "points");
      sketch.addPoint(new SketchPoint(stringField(record, "id"),
        numberField(record, "x"),
        numberField(record, "y")));
    }
    for (entry in arrayField(source, "entities")) {
      var record = requireObject(entry, "entities");
      var id = stringField(record, "id"), kind = stringField(record, "kind");
      var first = stringField(record, "first"), second = optionalString(record, "second");
      var radius = numberField(record, "radius"), clockwise = boolField(record, "clockwise");
      var construction = boolField(record, "construction");
      switch kind {
        case "line":
          if (second == null) throw "line sketch entity has no second point";
          sketch.addEntity(SketchEntity.line(id, first, second, construction));
        case "circle":
          sketch.addEntity(SketchEntity.circle(id, first, radius, construction));
        case "arc":
          var third = optionalString(record, "third");
          if (second == null || third == null) throw "arc sketch entity needs start and end points";
          sketch.addEntity(SketchEntity.arc(id, first, second, third, clockwise, construction));
        case "spline":
          var controls:Array<String> = [for (control in arrayField(record, "controls")) {
            var textValue = control.asText();
            textValue == null ? control.toString() : textValue;
          }];
          sketch.addEntity(SketchEntity.spline(id, controls, numberField(record, "degree").toInt(), construction));
        case "conic":
          var conicEnd = optionalString(record, "third");
          if (second == null || conicEnd == null) throw "conic sketch entity needs an apex and an end point";
          sketch.addEntity(SketchEntity.conic(id, first, second, conicEnd, radius, construction));
        case "ellipse":
          if (second == null) throw "ellipse sketch entity needs a major-axis end point";
          sketch.addEntity(SketchEntity.ellipse(id, first, second, radius, construction));
        case "ellipseArc":
          var start = optionalString(record, "third"), end = optionalString(record, "fourth");
          if (second == null || start == null || end == null)
            throw "elliptic arc sketch entity needs a major-axis end, a start and an end point";
          sketch.addEntity(SketchEntity.ellipseArc(id, first, second, radius, start, end, clockwise, construction));
        default:
          throw "unsupported sketch entity kind: " + kind;
      }
    }
    for (entry in arrayField(source, "constraints")) {
      var record = requireObject(entry, "constraints");
      var constraint = SketchConstraint.raw(stringField(record, "id"),
        stringField(record, "kind"),
        stringField(record, "first"),
        optionalString(record, "second"),
        optionalString(record, "third"),
        numberField(record, "value"));
      var reference = record.bool("reference");
      var inactive = record.bool("inactive");
      var restored = reference == true ? constraint.asReference() : constraint;
      sketch.addConstraint(inactive == true ? restored.asInactive() : restored);
    }
    if (source.field("patterns") != null) for (entry in arrayField(source, "patterns")) {
      var record = requireObject(entry, "patterns");
      function ids(name:String):Array<String>
        return [for (item in arrayField(record, name)) item.asText() ?? throw "invalid pattern reference"];
      sketch.addPattern(new cadkit.sketch.SketchPattern(stringField(record, "id"), integerField(record, "count"),
        ids("members"), ids("links"), record.field("helpers") == null ? [] : ids("helpers")));
    }
    return new SketchDraftRecord(featureIndex, sketch);
  }

  static function optionalJsonText(value:Null<String>):JsonValue
    return value == null ? JsonValue.Null : JsonValue.Text(value);

  static function vector(value:Vector):JsonValue
    return JsonValue.List([JsonValue.Number(value.x), JsonValue.Number(value.y), JsonValue.Number(value.z)]);

  static function vectorField(value:JsonObject, name:String):Vector {
    var components = arrayField(value, name, 3);
    if (components.length != 3) throw "sketch plane vectors need three coordinates";
    return new Vector(numberValue(components[0]), numberValue(components[1]), numberValue(components[2]));
  }

  static function requiredField(value:JsonObject, name:String):JsonValue {
    var data = value.field(name);
    if (data == null) throw "missing sketch draft field: " + name;
    return data;
  }

  static function objectField(value:JsonObject, name:String):JsonObject {
    var data = requiredField(value, name).asObject();
    if (data == null) throw "missing sketch draft field: " + name;
    return data;
  }

  static function requireObject(value:JsonValue, name:String):JsonObject {
    var data = value.asObject();
    if (data == null) throw "invalid sketch draft object in: " + name;
    return data;
  }

  static function stringField(value:JsonObject, name:String):String {
    var data = requiredField(value, name).asText();
    if (data == null) throw "sketch draft field must be text: " + name;
    if (data.length == 0 || data.length > 1024 || containsNul(data)) throw "invalid sketch draft text: " + name;
    return data;
  }

  static function optionalString(value:JsonObject, name:String):Null<String> {
    var data = value.field(name);
    if (data == null || data.match(JsonValue.Null)) return null;
    return stringField(value, name);
  }

  static function numberField(value:JsonObject, name:String):Float return numberValue(requiredField(value, name));

  static function positiveField(value:JsonObject, name:String):Float {
    var result = numberField(value, name);
    if (result <= 0) throw "sketch solver setting must be positive: " + name;
    return result;
  }

  static function numberValue(value:JsonValue):Float {
    var result = value.asNumber();
    if (result == null) throw "sketch draft value must be numeric";
    if (!Math.isFinite(result)) throw "sketch draft value must be finite";
    return result;
  }

  static function integerField(value:JsonObject, name:String):Int {
    var data = requiredField(value, name);
    var result = switch data {
      case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
      case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && v.truncate() == v): v.toInt();
      default: null;
    };
    if (result == null) throw "sketch draft field must be an integer: " + name;
    return result;
  }

  static function boundedInteger(value:JsonObject, name:String, minimum:Int, maximum:Int):Int {
    var result = integerField(value, name);
    if (result < minimum || result > maximum) throw "sketch draft field is out of range: " + name;
    return result;
  }

  static function boolField(value:JsonObject, name:String):Bool {
    var data = requiredField(value, name).asBool();
    if (data == null) throw "sketch draft field must be boolean: " + name;
    return data;
  }

  static function arrayField(value:JsonObject, name:String, ?exact:Int):Array<JsonValue> {
    var result = requiredField(value, name).asList();
    if (result == null) throw "sketch draft field must be an array: " + name;
    if (result.length > MAX_ITEMS
      || (exact != null && result.length != exact)) throw "invalid sketch draft array length: " + name;
    return result;
  }

  static function containsNul(value:String):Bool {
    for (index in 0...value.length) if (value.charCodeAt(index) == 0) return true;
    return false;
  }
}

class SketchDraftRecord {
  public final featureIndex:Int;
  public final sketch:ConstrainedSketch;
  public function new(featureIndex:Int, sketch:ConstrainedSketch) {
    this.featureIndex = featureIndex;
    this.sketch = sketch;
  }
}
