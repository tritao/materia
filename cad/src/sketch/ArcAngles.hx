package materia.cad.sketch;

/** Centre point ID, radius, angular endpoints, and flags for adding an arc by angles. */
typedef ArcAnglesSpec = {
  center:String,
  radius:Float,
  startAngle:Float,
  endAngle:Float,
  ?clockwise:Bool,
  ?construction:Bool
}

/**
  Arcs described by centre, radius and angles, the way sketches stored them before every curve end became a
  point. `add` turns one into an arc with end points, so older documents and drafts load, and examples and tests
  can still draw an arc by angles.
 */
class ArcAngles {
  /**
    Adds the arc `id` about the existing point `spec.center`: its start and end points (`<id>.start`, `<id>.end`,
    renamed if taken), then the arc. Returns the constraints that join each end to a point already at that
    spot (a line's end, say), which the caller adds after its own constraints; an old arc's end met its
    neighbours without a constraint, and the join keeps it there.
   */
  public static function add(sketch:ConstrainedSketch, id:String, spec:ArcAnglesSpec):Array<SketchConstraint> {
    final center = spec.center;
    final radius = spec.radius;
    final startAngle = spec.startAngle;
    final endAngle = spec.endAngle;
    final clockwise = spec.clockwise ?? false;
    final construction = spec.construction ?? false;
    var centre:Null<SketchPoint> = null;
    for (point in sketch.points()) {
      if (point.id == center)
        centre = point;
    }
    if (centre == null)
      throw "unknown sketch point: " + center;
    final existing = sketch.points();
    final tolerance = 1e-6 * Math.max(1, radius);
    final startId = unique(sketch, id + ".start");
    sketch.addPoint(SketchPoint(startId, centre.x + radius * Math.cos(startAngle),
      centre.y + radius * Math.sin(startAngle)));
    final endId = unique(sketch, id + ".end");
    sketch.addPoint(SketchPoint(endId, centre.x + radius * Math.cos(endAngle),
      centre.y + radius * Math.sin(endAngle)));
    sketch.addEntity(SketchEntity.arc(id, center, startId, endId, clockwise, construction));
    final joins:Array<SketchConstraint> = [];
    for (end in [startId, endId]) {
      final at = pointNamed(sketch, end);
      for (other in existing) {
        if (other.id == center || Math.abs(other.x - at.x) > tolerance || Math.abs(other.y - at.y) > tolerance)
          continue;
        joins.push(SketchConstraint.coincident(unique(sketch, end + "-join"), end, other.id));
        break;
      }
    }
    return joins;
  }

  /** Adds the arc and its joins to the sketch now. */
  public static function addWithJoins(sketch:ConstrainedSketch, id:String, spec:ArcAnglesSpec):Void {
    for (join in add(sketch, id, spec))
      sketch.addConstraint(join);
  }

  static function pointNamed(sketch:ConstrainedSketch, id:String):SketchPoint {
    for (point in sketch.points()) {
      if (point.id == id)
        return point;
    }
    throw "unknown sketch point: " + id;
  }

  /** `id`, or `id` with primes added until nothing in the sketch (or the joins made so far) has it. */
  static function unique(sketch:ConstrainedSketch, id:String):String {
    final taken = Map<String, Bool>();
    for (point in sketch.points()) taken.set(point.id, true);
    for (entity in sketch.entities()) taken.set(entity.id, true);
    for (constraint in sketch.constraints()) taken.set(constraint.id, true);
    var result = id;
    while (taken.exists(result))
      result += "'";
    return result;
  }
}
