package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Immutable convex polygon extrusion, in press-frame mm. Curves must be decomposed before construction. */
class ConvexPrism {
  final base:Array<Vector>;
  final corners:Array<Vector>;
  final normal:Vector;

  public function new(public final id:String, polygon:Array<Vector>, public final extrusion:Vector) {
    if (id == null
      || id == "" || polygon == null || polygon.length < 3
      || extrusion == null) {
      throw SheetDiagnosis("press.convex-prism",
        "A prism needs an identity, polygon and extrusion");
    }
    base = polygon.copy();
    for (point in base) {
      if (point == null) failFor(id, "Polygon has a null vertex");
    }
    final origin = base[0];
    var area = Vector();
    for (i in 0...base.length) {
      area = area.add(base[i].subtract(origin).cross(base[(i
        + 1) % base.length].subtract(origin)));
    }
    if (area.length() <= 1e-8) failFor(id, "Polygon has zero area");
    normal = area.normalized();
    if (Math.abs(extrusion.dot(normal)) <= 1e-8) failFor(id, "Extrusion has no thickness perpendicular to the polygon");
    for (point in base) {
      if (Math.abs(point.subtract(origin).dot(normal)) > 1e-8) failFor(id, "Polygon is not planar");
    }
    corners = base.copy();
    for (point in base) corners.push(point.add(extrusion));
    for (i in 0...base.length) {
      final edge = base[(i + 1) % base.length].subtract(base[i]);
      if (edge.length() <= 1e-8) fail("Polygon has a zero-length edge");
      final inward = normal.cross(edge).normalized();
      for (point in base) {
        if (point.subtract(base[i]).dot(inward) < -1e-8) fail("Polygon is not convex");
      }
    }
  }
  static function failFor(id:String, reason:String):Void throw SheetDiagnosis("press.convex-prism", reason, [id]);
  function fail(reason:String):Void failFor(id, reason);
  public function vertices():ReadonlyArray<Vector> return corners;
  /** Euclidean inset of every physical face plane; null means no resolvable inset material remains. */
  public function inset(distance:Float):Null<ConvexPrism> {
    if (!Math.isFinite(distance) || distance < 0) fail("Inset distance must be finite nonnegative mm");
    if (distance == 0) return this;
    final thickness = Math.abs(extrusion.dot(normal));
    if (thickness - 2 * distance <= 1e-8) return null;
    var center = Vector();
    for (point in base) center = center.add(point.scale(1.0 / base.length));
    var polygon = base.copy();
    for (i in 0...base.length) {
      final origin = base[i];
      final edge = base[(i + 1) % base.length].subtract(origin);
      var inward = edge.cross(extrusion).normalized();
      if (center.subtract(origin).dot(inward) < 0) inward = inward.scale(-1);
      final clipped:Array<Vector> = [];
      for (j in 0...polygon.length) {
        final a = polygon[j];
        final b = polygon[(j + 1) % polygon.length];
        final da = a.subtract(origin).dot(inward) - distance;
        final db = b.subtract(origin).dot(inward) - distance;
        if (da >= 0) clipped.push(a);
        if ((da >= 0) != (db >= 0)) clipped.push(a.add(b.subtract(a).scale(da / (da - db))));
      }
      polygon = [];
      for (point in clipped) {
        if (polygon.length == 0
          || point.subtract(polygon[polygon.length - 1]).length() > 1e-8) {
          polygon.push(point);
        }
      }
      if (polygon.length > 1 && polygon[0].subtract(polygon[polygon.length - 1]).length() <= 1e-8) {
        polygon.pop();
      }
      if (polygon.length < 3) return null;
    }
    var area = Vector();
    final origin = polygon[0];
    for (i in 0...polygon.length) {
      area = area.add(polygon[i].subtract(origin).cross(polygon[(i
        + 1) % polygon.length].subtract(origin)));
    }
    if (area.length() <= 1e-8) return null;
    final capShift = extrusion.scale(distance / thickness);
    return ConvexPrism(id,
      [for (point in polygon) point.add(capShift)],
      extrusion.scale(1 - 2 * distance / thickness));
  }
  public function placed(location:Location):ConvexPrism return ConvexPrism(id,
    [for (point in base) location.plane.toWorld(point)],
    location.direction(extrusion));
}
