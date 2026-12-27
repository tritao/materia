package cadkit.sketch;

/**
  A dimension's value measured on solved geometry, as its driving rows define it: a distance between two points,
  the signed horizontal, vertical and point-to-line distances, a diameter, an arc length, and the signed angle from
  the first line's direction to the second's. Used for reference dimensions and to find where a dimension edit starts.
 */
class SketchMeasure {
  /** The measured value (length unit, or radians), or null when the geometry the constraint names is missing or the wrong kind. */
  public static function value(constraint:SketchConstraint, entities:Map<String, SketchEntity>,
      coordinates:Map<String, Array<Float>>,
      radii:Map<String, Float>):Null<Float> {
    var second = constraint.second;
    switch constraint.kind {
      case "distance", "horizontalDistance", "verticalDistance":
        var a = coordinates.get(constraint.first), b = second == null ? null : coordinates.get(second);
        if (a == null || b == null) return null;
        if (constraint.kind == "horizontalDistance") return b[0] - a[0];
        if (constraint.kind == "verticalDistance") return b[1] - a[1];
        return Math.sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]));
      case "radius":
        return radii.get(constraint.first);
      case "diameter":
        var r = radii.get(constraint.first);
        return r == null ? null : 2 * r;
      case "lineDistance":
        var p = coordinates.get(constraint.first), line = second == null ? null : entities.get(second);
        if (p == null || line == null || line.kind != "line" || line.second == null) return null;
        var a = coordinates.get(line.first), b = coordinates.get(line.second);
        if (a == null || b == null) return null;
        var d = [b[0] - a[0], b[1] - a[1]], length = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
        return length < 1e-12 ? null : ((p[0] - a[0]) * d[1] - (p[1] - a[1]) * d[0]) / length;
      case "arcLength":
        var arc = entities.get(constraint.first), r = radii.get(constraint.first);
        if (arc == null || arc.kind != "arc" || r == null || arc.second == null || arc.third == null) return null;
        var c = coordinates.get(arc.first), s = coordinates.get(arc.second), t = coordinates.get(arc.third);
        if (c == null || s == null || t == null) return null;
        var turn = Math.atan2((s[0] - c[0]) * (t[1] - c[1]) - (s[1] - c[1]) * (t[0] - c[0]),
          (s[0] - c[0]) * (t[0] - c[0]) + (s[1] - c[1]) * (t[1] - c[1]));
        var sweep = (arc.clockwise ? -1.0 : 1.0) * turn;
        while (sweep <= 1e-12) sweep += 2 * Math.PI;
        return r * sweep;
      case "angle":
        if (second == null) return null;
        var u = direction(constraint.first, entities, coordinates), v = direction(second, entities, coordinates);
        if (u == null || v == null) return null;
        return Math.atan2(u[0] * v[1] - u[1] * v[0], u[0] * v[0] + u[1] * v[1]);
      default:
        return null;
    }
  }

  private static function direction(id:String, entities:Map<String, SketchEntity>,
      coordinates:Map<String, Array<Float>>):Null<Array<Float>> {
    var line = entities.get(id);
    if (line == null || line.kind != "line" || line.second == null) return null;
    var a = coordinates.get(line.first), b = coordinates.get(line.second);
    return a == null || b == null ? null : [b[0] - a[0], b[1] - a[1]];
  }
}
