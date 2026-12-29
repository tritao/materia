package materia.cad.scene;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolverSettings;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Versioned persistence for the editor's isolated, possibly unfinished sketch draft. */
class SketchDraftCodec {
  public static inline final FORMAT:String = "cadkit.sketch-draft";
  public static inline final VERSION:Int = 2;
  static inline final MAX_ITEMS:Int = 10000;

  public static function encode(sketch:ConstrainedSketch, featureIndex:Int):String {
    if (sketch == null || featureIndex < -1) throw "invalid sketch draft state";
    final authoredPoints = sketch.points();
    final authoredEntities = sketch.entities();
    final authoredConstraints = sketch.constraints();
    if (authoredPoints.length > MAX_ITEMS || authoredEntities.length > MAX_ITEMS
      || authoredConstraints.length > MAX_ITEMS) {
      throw "sketch draft exceeds the persistence item limit";
    }
    final points:Array<JsonValue> = [for (point in authoredPoints) JsonValue.Object(JsonObject.of([
      JsonField("id", JsonValue.Text(point.id)),
      JsonField("x", JsonValue.Number(point.x)),
      JsonField("y", JsonValue.Number(point.y))
    ]))];
    final entities:Array<JsonValue> = [];
    for (entity in authoredEntities) {
      final fields:Array<JsonField> = [
        JsonField("id", JsonValue.Text(entity.id)),
        JsonField("kind", JsonValue.Text(entity.kind)),
        JsonField("first", JsonValue.Text(entity.first)),
        JsonField("second", optionalJsonText(entity.second)),
        JsonField("third", optionalJsonText(entity.third)),
        JsonField("radius", JsonValue.Number(entity.radius)),
        JsonField("clockwise", JsonValue.Bool(entity.clockwise)),
        JsonField("construction", JsonValue.Bool(entity.construction))
      ];
      final fourth = entity.fourth;
      if (fourth != null) fields.push(JsonField("fourth", JsonValue.Text(fourth)));
      if (entity.kind == "spline") {
        fields.push(JsonField("controls", JsonValue.List([for (c in entity.controls) JsonValue.Text(c)])));
        fields.push(JsonField("degree", JsonValue.Integer(Int64.ofInt(entity.degree))));
      }
      entities.push(JsonValue.Object(JsonObject.of(fields)));
    }
    final constraints:Array<JsonValue> = [];
    for (constraint in authoredConstraints) {
      final fields:Array<JsonField> = [
        JsonField("id", JsonValue.Text(constraint.id)),
        JsonField("kind", JsonValue.Text(constraint.kind)),
        JsonField("first", JsonValue.Text(constraint.first)),
        JsonField("second", optionalJsonText(constraint.second)),
        JsonField("third", optionalJsonText(constraint.third)),
        JsonField("value", JsonValue.Number(constraint.value))
      ];
      if (constraint.reference) fields.push(JsonField("reference", JsonValue.Bool(true)));
      if (constraint.inactive) fields.push(JsonField("inactive", JsonValue.Bool(true)));
      constraints.push(JsonValue.Object(JsonObject.of(fields)));
    }
    final encoded = Json.print(JsonValue.Object(JsonObject.of([
      JsonField("format", JsonValue.Text(FORMAT)),
      JsonField("version", JsonValue.Integer(Int64.ofInt(VERSION))),
      JsonField("featureIndex", JsonValue.Integer(Int64.ofInt(featureIndex))),
      JsonField("sketch", JsonValue.Object(JsonObject.of([
        JsonField("units", JsonValue.Text(sketch.units)),
        JsonField("plane", JsonValue.Object(JsonObject.of([
          JsonField("origin", vector(sketch.plane.origin)),
          JsonField("xDirection", vector(sketch.plane.xDirection)),
          JsonField("normal", vector(sketch.plane.normal))
        ]))),
        JsonField("settings", JsonValue.Object(JsonObject.of([
          JsonField("tolerance", JsonValue.Number(sketch.settings.tolerance)),
          JsonField("rankTolerance", JsonValue.Number(sketch.settings.rankTolerance)),
          JsonField("maxIterations", JsonValue.Integer(Int64.ofInt(sketch.settings.maxIterations))),
          JsonField("initialDamping", JsonValue.Number(sketch.settings.initialDamping))
        ]))),
        JsonField("points", JsonValue.List(points)),
        JsonField("entities", JsonValue.List(entities)),
        JsonField("patterns", JsonValue.List([for (p in sketch.patterns()) JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(p.id)),
          JsonField("count", JsonValue.Integer(Int64.ofInt(p.count))),
          JsonField("members", JsonValue.List([for (id in p.members) JsonValue.Text(id)])),
          JsonField("helpers", JsonValue.List([for (id in p.helpers) JsonValue.Text(id)])),
          JsonField("links", JsonValue.List([for (id in p.links) JsonValue.Text(id)]))
        ]))])),
        JsonField("constraints", JsonValue.List(constraints))
      ])))
    ])));
    if (encoded.byteLength() > 10000000) throw "sketch draft exceeds the persistence size limit";
    return encoded;
  }

  public static function decode(text:String):SketchDraftRecord {
    if (text == null
      || text == "" || text.byteLength() > 10000000 || containsNul(text)) {
      throw "invalid sketch draft data";
    }
    final root = switch Json.parse(text) {
      case Ok(Object(parsed)): parsed;
      case _: throw "invalid sketch draft JSON";
    };
    if (stringField(root,
      "format") != FORMAT || integerField(root, "version") != VERSION) {
      throw "unsupported sketch draft format";
    }
    final featureIndex = integerField(root, "featureIndex");
    if (featureIndex < -1) throw "invalid sketch draft feature index";

    final source = objectField(root, "sketch");
    final units = stringField(source, "units");
    final planeRecord = objectField(source, "plane");
    final settingsRecord = objectField(source, "settings");
    final origin = vectorField(planeRecord, "origin");
    final xDirection = vectorField(planeRecord, "xDirection");
    final normal = vectorField(planeRecord, "normal");
    if (xDirection.length() < 1e-10 || normal.length() < 1e-10
      || Math.abs(xDirection.normalized().dot(normal.normalized())) > 1e-10) {
      throw "invalid sketch workplane axes";
    }
    final plane = Plane(origin, xDirection, normal);
    final settings = SolverSettings(positiveField(settingsRecord, "tolerance"),
      positiveField(settingsRecord, "rankTolerance"),
      boundedInteger(settingsRecord, "maxIterations", 1, 10000),
      positiveField(settingsRecord, "initialDamping"));
    final sketch = ConstrainedSketch(plane, units, settings);
    for (entry in arrayField(source, "points")) {
      final record = requireObject(entry, "points");
      sketch.addPoint(SketchPoint(stringField(record, "id"),
        numberField(record, "x"),
        numberField(record, "y")));
    }
    for (entry in arrayField(source, "entities")) {
      final record = requireObject(entry, "entities");
      final id = stringField(record, "id");
      final kind = stringField(record, "kind");
      final first = stringField(record, "first");
      final second = optionalString(record, "second");
      final radius = numberField(record, "radius");
      final clockwise = boolField(record, "clockwise");
      final construction = boolField(record, "construction");
      switch kind {
        case "line":
          if (second == null) throw "line sketch entity has no second point";
          sketch.addEntity(SketchEntity.line(id, first, second, construction));
        case "circle":
          sketch.addEntity(SketchEntity.circle(id, first, radius, construction));
        case "arc":
          final third = optionalString(record, "third");
          if (second == null || third == null) throw "arc sketch entity needs start and end points";
          sketch.addEntity(SketchEntity.arc(id, first, second, third, clockwise, construction));
        case "spline":
          final controls:Array<String> = [for (control in arrayField(record, "controls")) {
            final textValue = control.asText();
            textValue ?? control.toString();
          }];
          sketch.addEntity(SketchEntity.spline(id, controls, numberField(record, "degree").toInt(), construction));
        case "conic":
          final conicEnd = optionalString(record, "third");
          if (second == null || conicEnd == null) throw "conic sketch entity needs an apex and an end point";
          sketch.addEntity(SketchEntity.conic(id, first, second, conicEnd, radius, construction));
        case "ellipse":
          if (second == null) throw "ellipse sketch entity needs a major-axis end point";
          sketch.addEntity(SketchEntity.ellipse(id, first, second, radius, construction));
        case "ellipseArc":
          final start = optionalString(record, "third");
          final end = optionalString(record, "fourth");
          if (second == null || start == null || end == null)
            throw "elliptic arc sketch entity needs a major-axis end, a start and an end point";
          sketch.addEntity(SketchEntity.ellipseArc(id, first, second, radius, start, end, {
            clockwise: clockwise,
            construction: construction
          }));
        default:
          throw "unsupported sketch entity kind: " + kind;
      }
    }
    for (entry in arrayField(source, "constraints")) {
      final record = requireObject(entry, "constraints");
      final constraint = SketchConstraint.raw(stringField(record, "id"),
        stringField(record, "kind"),
        stringField(record, "first"),
        optionalString(record, "second"),
        optionalString(record, "third"),
        numberField(record, "value"));
      final reference = record.bool("reference");
      final inactive = record.bool("inactive");
      final restored = reference == true ? constraint.asReference() : constraint;
      sketch.addConstraint(inactive == true ? restored.asInactive() : restored);
    }
    if (source.field("patterns") != null) {
      for (entry in arrayField(source, "patterns")) {
        final record = requireObject(entry, "patterns");
        function ids(name:String):Array<String>
          return [for (item in arrayField(record, name)) item.asText() ?? throw "invalid pattern reference"];
        sketch.addPattern(materia.cad.sketch.SketchPattern(stringField(record, "id"), integerField(record, "count"),
          ids("members"), ids("links"), record.field("helpers") == null ? [] : ids("helpers")));
      }
    }
    return SketchDraftRecord(featureIndex, sketch);
  }

  static function optionalJsonText(value:Null<String>):JsonValue
    return value == null ? JsonValue.Null : JsonValue.Text(value);

  static function vector(value:Vector):JsonValue
    return JsonValue.List([JsonValue.Number(value.x), JsonValue.Number(value.y), JsonValue.Number(value.z)]);

  static function vectorField(value:JsonObject, name:String):Vector {
    final components = arrayField(value, name, 3);
    if (components.length != 3) throw "sketch plane vectors need three coordinates";
    return Vector(numberValue(components[0]), numberValue(components[1]), numberValue(components[2]));
  }

  static function requiredField(value:JsonObject, name:String):JsonValue {
    final data = value.field(name);
    if (data == null) throw "missing sketch draft field: " + name;
    return data;
  }

  static function objectField(value:JsonObject, name:String):JsonObject {
    final data = requiredField(value, name).asObject();
    if (data == null) throw "missing sketch draft field: " + name;
    return data;
  }

  static function requireObject(value:JsonValue, name:String):JsonObject {
    final data = value.asObject();
    if (data == null) throw "invalid sketch draft object in: " + name;
    return data;
  }

  static function stringField(value:JsonObject, name:String):String {
    final data = requiredField(value, name).asText();
    if (data == null) throw "sketch draft field must be text: " + name;
    if (data == "" || data.byteLength() > 1024 || containsNul(data)) throw "invalid sketch draft text: " + name;
    return data;
  }

  static function optionalString(value:JsonObject, name:String):Null<String> {
    final data = value.field(name);
    if (data == null || data.match(JsonValue.Null)) return null;
    return stringField(value, name);
  }

  static function numberField(value:JsonObject, name:String):Float return numberValue(requiredField(value, name));

  static function positiveField(value:JsonObject, name:String):Float {
    final result = numberField(value, name);
    if (result <= 0) throw "sketch solver setting must be positive: " + name;
    return result;
  }

  static function numberValue(value:JsonValue):Float {
    final result = value.asNumber();
    if (result == null) throw "sketch draft value must be numeric";
    if (!Math.isFinite(result)) throw "sketch draft value must be finite";
    return result;
  }

  static function integerField(value:JsonObject, name:String):Int {
    final data = requiredField(value, name);
    final result = switch data {
      case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
      case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && v.truncate() == v): v.toInt();
      default: null;
    };
    if (result == null) throw "sketch draft field must be an integer: " + name;
    return result;
  }

  static function boundedInteger(value:JsonObject, name:String, minimum:Int, maximum:Int):Int {
    final result = integerField(value, name);
    if (result < minimum || result > maximum) throw "sketch draft field is out of range: " + name;
    return result;
  }

  static function boolField(value:JsonObject, name:String):Bool {
    final data = requiredField(value, name).asBool();
    if (data == null) throw "sketch draft field must be boolean: " + name;
    return data;
  }

  static function arrayField(value:JsonObject, name:String, ?exact:Int):Array<JsonValue> {
    final result = requiredField(value, name).asList();
    if (result == null) throw "sketch draft field must be an array: " + name;
    if (result.length > MAX_ITEMS
      || (exact != null && result.length != exact)) {
      throw "invalid sketch draft array length: " + name;
    }
    return result;
  }

  static function containsNul(value:String):Bool {
    for (code in value.codePoints()) {
      if (code == 0) return true;
    }
    return false;
  }
}

class SketchDraftRecord {
  public function new(public final featureIndex:Int, public final sketch:ConstrainedSketch) {}
}
