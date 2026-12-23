package cadkit.sketch;

import cadkit.modeling.Plane;
import cadkit.sketch.SketchSolver;
import spatialkit.LengthUnit;
import std.collections.HashMap;
import std.collections.ReadonlyArray;

/** Authored constraint system. Successful solutions are snapshots and never mutate this model. */
class ConstrainedSketch {
  public final plane:Plane;
  public final units:String;
  public final settings:SolverSettings;
  private final pointValues:Array<SketchPoint>;
  private final entityValues:Array<SketchEntity>;
  private final constraintValues:Array<SketchConstraint>;
  private final patternValues:Array<SketchPattern> = [];
  private var committed:Null<SolvedSketch>;
  /** Every point, entity and constraint id in use, so an id is checked and a sketch copied in time linear in its size. */
  private final usedIds:HashMap<String, Bool>;

  public function new(?plane:Plane, units:String = "mm", ?settings:SolverSettings) {
    if (LengthUnit.tryMillimetresPerUnit(units) == null)
      throw "unsupported sketch length unit: " + units;
    this.plane = plane == null ? Plane.XY() : plane;
    this.units = units;
    this.settings = settings == null ? new SolverSettings() : settings;
    pointValues = [];
    entityValues = [];
    constraintValues = [];
    committed = null;
    usedIds = new HashMap();
  }

  public function patterns():Array<SketchPattern> return patternValues.copy();

  public function addPattern(pattern:SketchPattern):Void {
    requireUnique(pattern.id);
    pattern.validate(this);
    patternValues.push(pattern);
    usedIds.set(pattern.id, true);
  }

  public function removePattern(id:String):Void {
    removeById(patternValues, id, p -> p.id, "pattern");
  }

  public function replacePattern(pattern:SketchPattern):Void {
    pattern.validate(this);
    replaceById(patternValues, pattern.id, pattern, p -> p.id, "pattern");
  }

  public function addPoint(point:SketchPoint):ConstrainedSketch {
    requireUnique(point.id);
    pointValues.push(point);
    usedIds.set(point.id, true);
    return this;
  }
  public function addEntity(entity:SketchEntity):ConstrainedSketch {
    requireUnique(entity.id);
    entityValues.push(entity);
    usedIds.set(entity.id, true);
    return this;
  }
  public function addConstraint(constraint:SketchConstraint):ConstrainedSketch {
    requireUnique(constraint.id);
    constraintValues.push(constraint);
    usedIds.set(constraint.id, true);
    return this;
  }
  /**
		The points without copying them, for loops that run on every pointer move: the sketch's own
		array, which later edits change. Use `points()` to keep a list across edits.
	*/
  public function viewPoints():ReadonlyArray<SketchPoint> return pointValues;
  /** The entities without copying them (see `viewPoints`). */
  public function viewEntities():ReadonlyArray<SketchEntity> return entityValues;
  /** The constraints without copying them (see `viewPoints`). */
  public function viewConstraints():ReadonlyArray<SketchConstraint> return constraintValues;
  public function points():Array<SketchPoint> return pointValues.copy();
  public function entities():Array<SketchEntity> return entityValues.copy();
  public function constraints():Array<SketchConstraint> return constraintValues.copy();
  public function lastSolution():Null<SolvedSketch> return committed;
  /** An independent copy. The ids were checked when they were added, so copying them again needs no checks. */
  public function copy():ConstrainedSketch {
    var result = new ConstrainedSketch(plane, units, settings);
    result.pointValues.reserve(pointValues.length);
    result.entityValues.reserve(entityValues.length);
    result.constraintValues.reserve(constraintValues.length);
    result.patternValues.reserve(patternValues.length);
    result.usedIds.reserve(pointValues.length + entityValues.length + constraintValues.length + patternValues.length);
    for (point in pointValues)
      result.pointValues.push(point);
    for (entity in entityValues)
      result.entityValues.push(entity);
    for (constraint in constraintValues)
      result.constraintValues.push(constraint);
    for (pattern in patternValues) result.patternValues.push(pattern);
    for (id in usedIds.keys())
      result.usedIds.set(id, true);
    return result;
  }

  /** The same sketch on another plane (its coordinates are unchanged: they are measured in the plane). */
  public function withPlane(next:Plane):ConstrainedSketch {
    var result = new ConstrainedSketch(next, units, settings);
    result.pointValues.reserve(pointValues.length);
    result.entityValues.reserve(entityValues.length);
    result.constraintValues.reserve(constraintValues.length);
    result.patternValues.reserve(patternValues.length);
    result.usedIds.reserve(pointValues.length + entityValues.length + constraintValues.length + patternValues.length);
    for (point in pointValues)
      result.pointValues.push(point);
    for (entity in entityValues)
      result.entityValues.push(entity);
    for (constraint in constraintValues)
      result.constraintValues.push(constraint);
    for (pattern in patternValues) result.patternValues.push(pattern);
    for (id in usedIds.keys())
      result.usedIds.set(id, true);
    return result;
  }

  public function removeConstraint(id:String):Void {
    removeById(constraintValues, id, c -> c.id, "constraint");
  }

  public function removeEntity(id:String):Void {
    for (constraint in constraintValues)
      if (constraint.first == id || constraint.second == id || constraint.third == id)
        throw "entity is referenced by constraint: " + constraint.id;
    removeById(entityValues, id, e -> e.id, "entity");
  }

  public function removePoint(id:String):Void {
    for (entity in entityValues)
      if (entity.first == id || entity.second == id)
        throw "point is referenced by entity: " + entity.id;
    for (constraint in constraintValues)
      if (constraint.first == id || constraint.second == id || constraint.third == id)
        throw "point is referenced by constraint: " + constraint.id;
    removeById(pointValues, id, p -> p.id, "point");
  }

  public function replaceConstraint(value:SketchConstraint):Void {
    replaceById(constraintValues, value.id, value, c -> c.id, "constraint");
  }

  public function replacePoint(value:SketchPoint):Void {
    replaceById(pointValues, value.id, value, p -> p.id, "point");
  }

  public function replaceEntity(value:SketchEntity):Void {
    replaceById(entityValues, value.id, value, e -> e.id, "entity");
  }

  private function removeById<T>(values:Array<T>, id:String, idOf:T->String, kind:String):Void {
    for (index in 0...values.length) {
      if (idOf(values[index]) == id) {
        values.splice(index, 1);
        usedIds.remove(id);
        return;
      }
    }
    throw "unknown sketch " + kind + ": " + id;
  }

  private function replaceById<T>(values:Array<T>, id:String, value:T, idOf:T->String, kind:String):Void {
    for (index in 0...values.length) {
      if (idOf(values[index]) == id) {
        values[index] = value;
        return;
      }
    }
    throw "unknown sketch " + kind + ": " + id;
  }

  private function requireUnique(id:String):Void {
    if (id == null || id.trim() == "") throw "sketch IDs must be nonempty";
    if (usedIds.exists(id)) throw "duplicate sketch ID: " + id;
  }

  /**
		Solve into a temporary snapshot. A failure throws and leaves lastSolution unchanged. With `diagnose` false
		(while dragging), parts that re-solve report their previous diagnosis instead of a new one
		(`SolveDiagnostic.diagnosed` is then false); solve normally on release.
	*/
  public function solve(?seed:SolvedSketch, ?cancellationCheck:Void->Bool, diagnose:Bool = true):SolvedSketch {
    var start = seed == null ? committed : seed;
    var candidate:SolvedSketch;
    try {
      candidate = SketchSolver.solve(this, start, cancellationCheck, diagnose);
    } catch (error:SketchSolveError) {
      // A solve that stalls after dimensions moved a long way may reach the end by walking there.
      var walked = start != null
        && (error.diagnostic.status == "conflicting" || error.diagnostic.status == "nonconvergent")
        ? SketchContinuation.solve(this, start, cancellationCheck, diagnose) : null;
      if (walked == null)
        throw error;
      candidate = walked;
    }
    if (start != null && diagnose && SketchContinuation.moved(this, start) && flipped(start, candidate)) {
      // It converged, but to the mirror image of the shape it started from: walk instead, and keep what the walk finds.
      var walked = SketchContinuation.solve(this, start, cancellationCheck, diagnose);
      if (walked != null)
        candidate = walked;
    }
    committed = candidate;
    return candidate;
  }

  /** Whether `after` faces the other way from `before` somewhere that mattered (see `SketchChirality`). */
  private function flipped(before:SolvedSketch, after:SolvedSketch):Bool {
    var beforeSignature = signatureOf(before), afterSignature = signatureOf(after);
    return beforeSignature != null && afterSignature != null
      && SketchChirality.flipped(beforeSignature, afterSignature);
  }

  private function signatureOf(solved:SolvedSketch):Null<Map<String, Float>> {
    var coordinates = new Map<String, Array<Float>>();
    for (point in pointValues) {
      var resolved = solved.tryViewPoint(point.id);
      if (resolved != null) coordinates.set(point.id, resolved);
    }
    var radii = new Map<String, Float>();
    for (entity in entityValues) {
      var resolved = solved.tryRadius(entity.id);
      if (resolved != null) radii.set(entity.id, resolved);
    }
    return SketchChirality.signature(this, coordinates, radii);
  }

  /**
		One step of a soft drag (plan C5.3): the solution with each point in `targets` (sketch coordinates) pulled
		as close to its target as the constraints allow, which all still hold. Seeded from `seed` (the previous step;
		the last solution by default) and not diagnosed, as a drag should be; solve normally on release. The
		authored points are unchanged: write the solution back to keep the dragged shape.
	*/
  public function drag(targets:Map<String, Array<Float>>, ?seed:SolvedSketch,
      ?cancellationCheck:Void->Bool):SolvedSketch {
    var candidate = SketchSolver.solve(this, seed == null ? committed : seed, cancellationCheck, false, targets);
    committed = candidate;
    return candidate;
  }
}
