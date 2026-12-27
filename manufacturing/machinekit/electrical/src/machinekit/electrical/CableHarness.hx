package machinekit.electrical;

import cadkit.Shape;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.features.BlockFeature;
import machinekit.component.PartRecordings;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Nominal cable layout geometry from cable_assembly.py's validated geometry plan.
 * Units mm. Housings are drawing-sized envelopes; contacts and hidden wire are omitted.
 * This is not a manufacturing model or a source of electrical/mass properties.
 */
class CableHarness {
  final plan:JsonObject;

  public function new(text:String) {
    var root = JsonText.parse(text, "cable geometry plan").asObject();
    if (root == null) throw "Expected reference cable geometry plan v1 in mm";
    plan = root;
    if (plan.int("schema_version") != 1 || plan.string("units") != "mm"
      || plan.bool("manufacturing_qualified") != false) {
      throw "Expected reference cable geometry plan v1 in mm";
    }
    var wires = requireArray(plan.field("wires"), "Cable plan needs wires and ends"),
      ends = requireArray(plan.field("ends"), "Cable plan needs wires and ends");
    if (wires.length == 0 || ends.length == 0) throw "Cable plan needs wires and ends";
    var ids:Map<String, Bool> = [];
    for (rawWire in wires) {
      var wire = requireObject(rawWire, "Expected cable wire object");
      checkId(wire.string("id"), ids);
      positive(wire.number("diameter_mm"));
      if (wire.string("geometry_status") != "nominal_route_envelope") throw "Unsupported wire geometry status";
      var points = requireArray(wire.field("route"), "Wire route needs two points");
      if (points.length < 2) throw "Wire route needs two points";
      var first = point(points[0]), last = point(points[points.length - 1]);
      var direction = last.subtract(first), length = direction.length();
      positive(length);
      var previous = 0.0;
      for (i in 1...points.length) {
        var delta = point(points[i]).subtract(first), distance = delta.dot(direction) / length;
        if (delta.cross(direction).length() > 1e-6
          || distance <= previous || distance > length + 1e-6) {
          throw "Geometry v1 requires a straight ordered route";
        }
        previous = distance;
      }
    }
    for (rawEnd in ends) {
      var end = requireObject(rawEnd, "Expected cable end object");
      checkId(end.string("id"), ids);
      var dimensions = requireArray(end.field("dimensions_mm"), "Expected housing dimensions");
      if (dimensions.length != 3) throw "Expected housing dimensions";
      for (dimension in dimensions) positive(dimension.asNumber());
      if (end.string("geometry_status") != "nominal_envelope") throw "Unsupported housing geometry status";
      point(end.field("origin"));
      var exit = point(end.field("exit_direction")), up = point(end.field("up"));
      if (Math.abs(exit.length() - 1) > 1e-8 || Math.abs(up.length() - 1) > 1e-8
        || Math.abs(exit.dot(up)) > 1e-8) {
        throw "Connector frame must be orthonormal";
      }
    }
  }

  static function checkId(id:Null<String>, ids:Map<String, Bool>):Void {
    if (id == null || id == "" || ids.exists(id)) throw "Missing or duplicate cable geometry ID";
    ids.set(id, true);
  }
  static function positive(value:Null<Float>):Void {
    if (value == null || !Math.isFinite(value)
      || value <= 0) {
      throw "Expected finite positive cable dimension";
    }
  }
  static function requireObject(raw:JsonValue, message:String):JsonObject {
    var obj = raw.asObject();
    if (obj == null) throw message;
    return obj;
  }
  static function requireArray(raw:Null<JsonValue>, message:String):Array<JsonValue> {
    var items = raw?.asList();
    if (items == null) throw message;
    return items;
  }
  static function point(raw:Null<JsonValue>):Vector {
    var values = requireArray(raw, "Expected cable 3-vector");
    if (values.length != 3) throw "Expected cable 3-vector";
    var coords:Array<Float> = [];
    for (value in values) {
      var num = value.asNumber();
      if (num == null || !Math.isFinite(num)) throw "Expected finite cable coordinates";
      coords.push(num);
    }
    return new Vector(coords[0], coords[1], coords[2]);
  }

  /** Independently owned compound with one solid per wire and connector envelope. */
  public function geometry():Part {
    var parts:Array<Part> = [];
    defer {
      for (part in parts) part.close();
    }
    var wires = requireArray(plan.field("wires"), "Cable plan needs wires and ends"),
      ends = requireArray(plan.field("ends"), "Cable plan needs wires and ends");
    for (rawWire in wires) {
      var wire = requireObject(rawWire, "Expected cable wire object");
      var route = requireArray(wire.field("route"), "Wire route needs two points");
      var diameter = wire.number("diameter_mm");
      if (diameter == null) throw "Expected finite positive cable dimension";
      var start = point(route[0]), delta = point(route[route.length - 1]).subtract(start);
      parts.push(PartRecordings.evaluate(b -> b.cylinderAlong(start, delta, diameter / 2, 0, delta.length())));
    }
    for (rawEnd in ends) {
      var end = requireObject(rawEnd, "Expected cable end object");
      var rawDims = requireArray(end.field("dimensions_mm"), "Expected housing dimensions");
      var dimensions:Array<Float> = [for (d in rawDims) {
        var n = d.asNumber();
        if (n == null) throw "Expected finite positive cable dimension";
        n;
      }];
      var exit = point(end.field("exit_direction")), up = point(end.field("up")), right = exit.cross(up);
      // Local +Y is exit direction; housing extends behind the rear-face datum.
      var centre = point(end.field("origin")).subtract(exit.scale(dimensions[1] / 2));
      parts.push(PartRecordings.evaluate(b -> b.placeIn(b.block(dimensions[0], dimensions[1], dimensions[2],
        [BlockFeature.CENTRE, BlockFeature.CENTRE, BlockFeature.CENTRE]), new Plane(centre, right, up))));
    }
    var result = new Part(Shape.compound([for (part in parts) part.shape]));
    return result;
  }
}
