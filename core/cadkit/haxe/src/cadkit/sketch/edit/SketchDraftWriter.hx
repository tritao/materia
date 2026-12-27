package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/**
  What a tool uses inside one edit to add geometry to the draft: ids are made as needed (`p7`, `line3`, `horizontal2`),
  a snap becomes the point it names or a new point with the constraint that goes with it, and constraints are added in
  one call each. It holds no state beyond the draft it writes to.
 */
class SketchDraftWriter {
  public final draft:ConstrainedSketch;

  public function new(draft:ConstrainedSketch) {
    this.draft = draft;
  }

  /** An id starting with `prefix` that nothing in the draft uses. */
  public function fresh(prefix:String):String {
    var taken = new Map<String, Bool>();
    for (point in draft.points()) taken.set(point.id, true);
    for (entity in draft.entities()) taken.set(entity.id, true);
    for (constraint in draft.constraints()) taken.set(constraint.id, true);
    for (pattern in draft.patterns()) taken.set(pattern.id, true);
    var number = 0;
    while (taken.exists(prefix + number))
      number++;
    return prefix + number;
  }

  public function point(x:Float, y:Float):String {
    var id = fresh("p");
    draft.addPoint(new SketchPoint(id, x, y));
    return id;
  }

  /**
    The point a snap stands for: the existing point it snapped to, or a new one at its position, held on the
    line's midpoint or on the curve it snapped to.
   */
  public function snapped(snap:SketchSnap):String {
    if (snap.pointId != null)
      return snap.pointId;
    var id = point(snap.x, snap.y);
    if (snap.kind == "midpoint" && snap.entityId != null)
      add(SketchConstraint.midpoint(fresh("midpoint"), id, snap.entityId));
    else if (snap.kind == "curve" && snap.entityId != null)
      add(SketchConstraint.pointOn(fresh("pointOn"), id, snap.entityId));
    return id;
  }

  public static function attached(snap:SketchSnap):Bool return snap.pointId != null || snap.entityId != null;

  public function fixFree(id:String, snap:SketchSnap):Void {
    if (!attached(snap)) add(SketchConstraint.fixed(fresh("fixed"), id));
  }

  public function line(start:String, end:String, construction:Bool = false):String {
    var id = fresh("line");
    draft.addEntity(SketchEntity.line(id, start, end, construction));
    return id;
  }

  public function circle(center:String, radius:Float, construction:Bool = false):String {
    var id = fresh("circle");
    draft.addEntity(SketchEntity.circle(id, center, radius, construction));
    return id;
  }

  /** An ellipse about `center` whose major semi-axis ends at the point `majorEnd`, with minor semi-axis `minorRadius`. */
  public function ellipse(center:String, majorEnd:String, minorRadius:Float, construction:Bool = false):String {
    var id = fresh("ellipse");
    draft.addEntity(SketchEntity.ellipse(id, center, majorEnd, minorRadius, construction));
    return id;
  }

  /** A spline of the given degree with the control points `controls` (point ids). */
  public function spline(controls:Array<String>, degree:Int = 3, construction:Bool = false):String {
    var id = fresh("spline");
    draft.addEntity(SketchEntity.spline(id, controls, degree, construction));
    return id;
  }

  public function arc(center:String, start:String, end:String, clockwise:Bool = false,
      construction:Bool = false):String {
    var id = fresh("arc");
    draft.addEntity(SketchEntity.arc(id, center, start, end, clockwise, construction));
    return id;
  }

  /** Adds a constraint built with an id from `fresh` (or any unused one); returns it. */
  public function add(constraint:SketchConstraint):SketchConstraint {
    draft.addConstraint(constraint);
    return constraint;
  }

  public function horizontal(line:String):Void add(SketchConstraint.horizontal(fresh("horizontal"), line));
  public function vertical(line:String):Void add(SketchConstraint.vertical(fresh("vertical"), line));
  public function parallel(first:String,
      second:String):Void add(SketchConstraint.parallel(fresh("parallel"), first, second));
  public function perpendicular(first:String,
      second:String):Void add(SketchConstraint.perpendicular(fresh("perpendicular"), first, second));
  public function equal(first:String, second:String):Void add(SketchConstraint.equal(fresh("equal"), first, second));
  public function tangent(first:String,
      second:String):Void add(SketchConstraint.tangent(fresh("tangent"), first, second));
  public function coincident(first:String,
      second:String):Void add(SketchConstraint.coincident(fresh("coincident"), first, second));
  public function pointOn(point:String,
      entity:String):Void add(SketchConstraint.pointOn(fresh("pointOn"), point, entity));
  public function distance(first:String, second:String, value:Float):String
    return add(SketchConstraint.distance(fresh("distance"), first, second, value)).id;
  public function radius(entity:String, value:Float):String
    return add(SketchConstraint.radius(fresh("radius"), entity, value)).id;
}
