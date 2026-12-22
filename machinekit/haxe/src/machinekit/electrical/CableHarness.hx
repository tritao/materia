package machinekit.electrical;

import cadkit.Shape;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;

/** Nominal cable layout geometry from cable_assembly.py's validated geometry plan.
 * Units mm. Housings are drawing-sized envelopes; contacts and hidden wire are omitted.
 * This is not a manufacturing model or a source of electrical/mass properties.
 */
class CableHarness {
  final plan:Dynamic;

  public function new(text:String) {
    plan = cadkit.parametric.DocumentCodec.parseJson(text);
    if (plan.schema_version != 1 || plan.units != "mm"
      || plan.manufacturing_qualified != false) throw "Expected reference cable geometry plan v1 in mm";
    var wires = requireArray(plan.wires, "Cable plan needs wires and ends"),
      ends = requireArray(plan.ends, "Cable plan needs wires and ends");
    if (wires.length == 0 || ends.length == 0) throw "Cable plan needs wires and ends";
    var ids:Map<String, Bool> = [];
    for (wire in wires) {
      checkId(wire.id, ids);
      positive(wire.diameter_mm);
      if (wire.geometry_status != "nominal_route_envelope") throw "Unsupported wire geometry status";
      var points = requireArray(wire.route, "Wire route needs two points");
      if (points.length < 2) throw "Wire route needs two points";
      var first = point(points[0]), last = point(points[points.length - 1]);
      var direction = last.subtract(first), length = direction.length();
      positive(length);
      var previous = 0.0;
      for (i in 1...points.length) {
        var delta = point(points[i]).subtract(first), distance = delta.dot(direction) / length;
        if (delta.cross(direction).length() > 1e-6
          || distance <= previous || distance > length + 1e-6) throw "Geometry v1 requires a straight ordered route";
        previous = distance;
      }
    }
    for (end in ends) {
      checkId(end.id, ids);
      var dimensions = requireArray(end.dimensions_mm, "Expected housing dimensions");
      if (dimensions.length != 3) throw "Expected housing dimensions";
      for (dimension in dimensions) positive(dimension);
      if (end.geometry_status != "nominal_envelope") throw "Unsupported housing geometry status";
      point(end.origin);
      var exit = point(end.exit_direction), up = point(end.up);
      if (Math.abs(exit.length() - 1) > 1e-8 || Math.abs(up.length() - 1) > 1e-8
        || Math.abs(exit.dot(up)) > 1e-8) throw "Connector frame must be orthonormal";
    }
  }

  static function checkId(id:Dynamic, ids:Map<String, Bool>):Void {
    if (!(id is String) || id == "" || ids.exists(id)) throw "Missing or duplicate cable geometry ID";
    ids.set(id, true);
  }
  static function positive(value:Dynamic):Void {
    if ((!(value is Float) && !(value is Int)) || !Math.isFinite(value)
      || value <= 0) throw "Expected finite positive cable dimension";
  }
  static function requireArray(raw:Dynamic, message:String):Array<Dynamic> {
    if (!(raw is Array)) throw message;
    return cast raw;
  }
  static function point(raw:Dynamic):Vector {
    var values = requireArray(raw, "Expected cable 3-vector");
    if (values.length != 3) throw "Expected cable 3-vector";
    for (value in values) if ((!(value is Float) && !(value is Int))
      || !Math.isFinite(value)) throw "Expected finite cable coordinates";
    return new Vector(values[0], values[1], values[2]);
  }

  /** Independently owned compound with one solid per wire and connector envelope. */
  public function geometry():Part {
    var parts:Array<Part> = [];
    defer {
      for (part in parts) part.close();
    }
    var wires = requireArray(plan.wires, "Cable plan needs wires and ends"),
      ends = requireArray(plan.ends, "Cable plan needs wires and ends");
    for (wire in wires) {
      var route = requireArray(wire.route, "Wire route needs two points");
      var start = point(route[0]), delta = point(route[route.length - 1]).subtract(start);
      parts.push(Part.cylinderAlong(wire.diameter_mm / 2, start, delta, delta.length()));
    }
    for (end in ends) {
      var dimensions:Array<Float> = cast requireArray(end.dimensions_mm, "Expected housing dimensions");
      var exit = point(end.exit_direction), up = point(end.up), right = exit.cross(up);
      // Local +Y is exit direction; housing extends behind the rear-face datum.
      var centre = point(end.origin).subtract(exit.scale(dimensions[1] / 2));
      var blank = Part.box(dimensions[0], dimensions[1], dimensions[2], Center, Center, Center);
      defer blank.close();
      parts.push(blank.placed(new Location(new Plane(centre, right, up))));
    }
    var result = new Part(Shape.compound([for (part in parts) part.shape]));
    return result;
  }
}
