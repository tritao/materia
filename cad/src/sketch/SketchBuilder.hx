package materia.cad.sketch;

import materia.cad.modeling.Plane;

/**
  Code-first authoring of a constrained sketch. Points, entities and
  constraints get ids automatically (`p0`, `line1`, `distance2`…) unless one is passed, and every method
  returns the id it made, so a sketch reads as a drawing:

    var s = new SketchBuilder();
    var a = s.point(0, 0), b = s.point(40, 1), c = s.point(41, 20), d = s.point(-1, 19);
    var bottom = s.line(a, b), right = s.line(b, c), top = s.line(c, d), left = s.line(d, a);
    s.fix(a).horizontal(bottom).horizontal(top).vertical(right).vertical(left);
    s.length(bottom, 40, "width").length(right, 20, "height");
    var sketch = s.sketch();

  Dimension methods (`length`, `distance`, `radius`, `angle`) take an optional name, the constraint's id, to
  bind it to a named parameter in `DocumentBuilder.constrainedSketch`. Constraint methods return the builder.
 */
class SketchBuilder {
  private final result:ConstrainedSketch;
  private var counter:Int = 0;

  public function new(?plane:Plane, units:String = "mm", ?settings:SolverSettings) {
    result = ConstrainedSketch(plane, units, settings);
  }

  /** The sketch so far (a copy: later calls do not change it). */
  public function sketch():ConstrainedSketch
    return result.copy();

  private function next(kind:String, given:Null<String>):String
    return given ?? kind + counter++;

  // ---- Geometry -------------------------------------------------------------------------------------------

  public function point(x:Float, y:Float, ?id:String):String {
    final name = next("p", id);
    result.addPoint(SketchPoint(name, x, y));
    return name;
  }

  public function line(start:String, end:String, ?id:String, construction:Bool = false):String {
    final name = next("line", id);
    result.addEntity(SketchEntity.line(name, start, end, construction));
    return name;
  }

  /** A circle about the point `center`; `radius` is where it starts (a radius constraint fixes it). */
  public function circle(center:String, radius:Float, ?id:String, construction:Bool = false):String {
    final name = next("circle", id);
    result.addEntity(SketchEntity.circle(name, center, radius, construction));
    return name;
  }

  /** An arc from the point `start` to the point `end` about `center`, counterclockwise unless `clockwise`. */
  public function arc(center:String, start:String, end:String, clockwise:Bool = false, ?id:String,
      construction:Bool = false):String {
    final name = next("arc", id);
    result.addEntity(SketchEntity.arc(name, center, start, end, clockwise, construction));
    return name;
  }

  /**
    An arc about `center` by angles, with its end points made for it (`<arc>.start`, `<arc>.end`): their
    ids are `startPoint` and `endPoint` of the returned arc, i.e. `<id>.start` and `<id>.end`.
   */
  public function arcByAngles(center:String, radius:Float, startAngle:Float, endAngle:Float, clockwise:Bool = false,
      ?id:String,
      construction:Bool = false):String {
    final name = next("arc", id);
    ArcAngles.addWithJoins(result, name, {
      center: center,
      radius: radius,
      startAngle: startAngle,
      endAngle: endAngle,
      clockwise: clockwise,
      construction: construction
    });
    return name;
  }

  /** Four corner points and four lines of an axis-aligned rectangle; returns the line ids (bottom, right, top, left). */
  public function rectangle(x0:Float, y0:Float, x1:Float, y1:Float):Array<String> {
    final a = point(x0, y0);
    final b = point(x1, y0);
    final c = point(x1, y1);
    final d = point(x0, y1);
    return [line(a, b), line(b, c), line(c, d), line(d, a)];
  }

  // ---- Constraints ----------------------------------------------------------------------------------------

  public function fix(point:String, ?id:String):SketchBuilder
    return add(SketchConstraint.fixed(next("fixed", id), point));

  public function coincident(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.coincident(next("coincident", id), first, second));

  public function horizontal(line:String, ?id:String):SketchBuilder
    return add(SketchConstraint.horizontal(next("horizontal", id), line));

  public function vertical(line:String, ?id:String):SketchBuilder
    return add(SketchConstraint.vertical(next("vertical", id), line));

  public function equal(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.equal(next("equal", id), first, second));

  public function parallel(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.parallel(next("parallel", id), first, second));

  public function perpendicular(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.perpendicular(next("perpendicular", id), first, second));

  public function concentric(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.concentric(next("concentric", id), first, second));

  public function pointOn(point:String, entity:String, ?id:String):SketchBuilder
    return add(SketchConstraint.pointOn(next("pointOn", id), point, entity));

  public function tangent(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.tangent(next("tangent", id), first, second));

  /** `first` and `second` are mirror images across the line `axis`. */
  public function symmetric(first:String, second:String, axis:String, ?id:String):SketchBuilder
    return add(SketchConstraint.symmetric(next("symmetric", id), first, second, axis));

  /** `point` is the midpoint of `line`. */
  public function midpoint(point:String, line:String, ?id:String):SketchBuilder
    return add(SketchConstraint.midpoint(next("midpoint", id), point, line));

  /** Two lines on one line. */
  public function collinear(first:String, second:String, ?id:String):SketchBuilder
    return add(SketchConstraint.collinear(next("collinear", id), first, second));

  /** `first` and `second` are mirror images through the point `center`. */
  public function translated(first:String, second:String, vector:String, ?id:String):SketchBuilder
    return add(SketchConstraint.translated(next("translated", id), first, second, vector));

  public function rotated(first:String, second:String, center:String, radians:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.rotated(next("rotated", id), first, second, center, radians));

  public function pointSymmetric(first:String, second:String, center:String, ?id:String):SketchBuilder
    return add(SketchConstraint.pointSymmetric(next("pointSymmetric", id), first, second, center));

  /**
    Holds a whole entity where it is: every one of its points fixed, and a circle's or arc's radius too
    (as a dimension, so it can be named and edited).
   */
  public function block(entity:String, ?id:String):SketchBuilder {
    var found:Null<SketchEntity> = null;
    for (candidate in result.entities()) {
      if (candidate.id == entity)
        found = candidate;
    }
    if (found == null)
      throw "unknown sketch entity: " + entity;
    for (pointId in found.pointIds())
      fix(pointId, id == null ? null : id + "." + pointId);
    if (found.kind == "circle")
      radius(entity, found.radius, id == null ? null : id + ".radius");
    return this;
  }

  // ---- Dimensions -----------------------------------------------------------------------------------------

  public function distance(first:String, second:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.distance(next("distance", id), first, second, value));

  /** The horizontal offset from point `first` to point `second` (signed). */
  public function horizontalDistance(first:String, second:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.horizontalDistance(next("horizontalDistance", id), first, second, value));

  /** The vertical offset from point `first` to point `second` (signed). */
  public function verticalDistance(first:String, second:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.verticalDistance(next("verticalDistance", id), first, second, value));

  /** The signed perpendicular distance from a point to a line (positive on the right of its direction). */
  public function lineDistance(point:String, line:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.lineDistance(next("lineDistance", id), point, line, value));

  public function diameter(entity:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.diameter(next("diameter", id), entity, value));

  public function arcLength(arc:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.arcLength(next("arcLength", id), arc, value));

  /** A line's length. */
  public function length(line:String, value:Float, ?id:String):SketchBuilder {
    for (entity in result.entities()) {
      if (entity.id == line && entity.second != null)
        return distance(entity.first, entity.second, value, id);
    }
    throw "unknown sketch line: " + line;
  }

  public function radius(entity:String, value:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.radius(next("radius", id), entity, value));

  /** The angle from line `first` to line `second`, in radians. */
  public function angle(first:String, second:String, radians:Float, ?id:String):SketchBuilder
    return add(SketchConstraint.angle(next("angle", id), first, second, radians));

  private function add(constraint:SketchConstraint):SketchBuilder {
    result.addConstraint(constraint);
    return this;
  }
}
