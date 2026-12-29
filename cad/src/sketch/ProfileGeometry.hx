package materia.cad.sketch;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import std.collections.ReadonlyArray;

/** Validated exact regions; native profiles and downstream models consume this same solved geometry. */
class ProfileGeometry {
  final regionData:Array<ProfileRegion>;
  public function new(public final plane:Plane, regions:Array<ProfileRegion>) {
    regionData = regions.copy();
  }
  public function regions():ReadonlyArray<ProfileRegion> {
    return regionData;
  }

  public function build():Sketch {
    final curves:Array<Curve> = [];
    var result:Null<Sketch> = null;
    try {
      for (region in regionData) {
        final outer = wire(region.outer());
        curves.push(outer);
        final holes:Array<Curve> = [];
        for (hole in region.holes()) {
          final curve = wire(hole);
          curves.push(curve);
          holes.push(curve);
        }
        final face = Sketch.named(Sketch.face(outer, holes, plane), region.id);
        if (result == null) {
          result = face;
        }
        else {
          try {
            final combined = result.combine(face);
            result.close();
            face.close();
            result = combined;
          } catch (error:Exception) {
            face.close();
            throw error;
          }
        }
      }
      if (result == null) throw ProfileError("ambiguous", [], "profile has no outer boundary");
      for (curve in curves) curve.close();
      return result;
    } catch (error:Exception) {
      for (curve in curves) curve.close();
      result?.close();
      if ((error is ProfileError)) throw error;
      final ids:Array<String> = [];
      for (region in regionData) {
        for (curve in region.outer()) ids.push(curve.entityId);
        for (hole in region.holes()) {
          for (curve in hole) ids.push(curve.entityId);
        }
      }
      throw ProfileError("invalid", ids, "native profile construction failed: " + '$error');
    }
  }
  function wire(data:ReadonlyArray<ProfileCurve>):Curve {
    final parts:Array<Curve> = [];
    defer {
      for (part in parts) part.close();
    }
    for (curve in data) {
      var part:Curve;
      final through = curve.through;
      if (through != null) part = Curve.spline([for (point in through) plane.toWorld(point)]);
      else if (curve.center == null) {
        part = Curve.line(plane.toWorld(curve.start), plane.toWorld(curve.end));
      }
      else {
        final center = curve.arcCenter();
        if (Math.abs(curve.sweep) == 2 * Math.PI) {
          part = Curve.circle(curve.radius,
            Plane(plane.toWorld(center), plane.xDirection, plane.normal));
        }
        else {
          final a = curve.startAngle + curve.sweep / 2;
          final middle = Vector(center.x + curve.radius * Math.cos(a), center.y + curve.radius * Math.sin(a));
          part = Curve.arc(plane.toWorld(curve.start), plane.toWorld(middle), plane.toWorld(curve.end));
        }
      }
      parts.push(Curve.named(part, "e." + curve.entityId));
    }
    final result = Curve.wire(parts);
    return result;
  }
}
