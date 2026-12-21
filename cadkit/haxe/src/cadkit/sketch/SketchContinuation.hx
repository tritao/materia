package cadkit.sketch;

/**
	Solving a dimension edit by walking to it. A solve seeded from the last solution
	can stall, or land on a mirror image, when the dimensions moved a long way at once. Here every driving dimension
	is moved from the value it has on the seed to its own value in steps, each solved from the one before, so the
	sketch follows the same branch a drag would. The step halves where a step fails and grows back where they succeed.
*/
class SketchContinuation {
  /** The most solves a walk may spend, so a sketch that is truly in conflict does not cost much more than failing. */
  static inline var MAX_SOLVES:Int = 48;
  static inline var MIN_STEP:Float = 1.0 / 128.0;

  /** Whether some driving dimension of `sketch` has a value different from the one it has on `seed`: whether a walk has anywhere to go. */
  public static function moved(sketch:ConstrainedSketch, seed:SolvedSketch):Bool
    return start(sketch, seed) != null;

  /**
		The solution of `sketch`, reached from `seed`, or null when there is nothing to walk (no driving dimension
		differs from the seed's) or no step size reaches the end.
	*/
  public static function solve(sketch:ConstrainedSketch, seed:SolvedSketch, cancellationCheck:Null<Void->Bool>,
      diagnose:Bool):Null<SolvedSketch> {
    var plan = start(sketch, seed);
    if (plan == null)
      return null;
    var walked = plan.walked, starts = plan.starts;
    var current = seed, at = 0.0, step = 0.25, solves = 0;
    while (at < 1 && solves < MAX_SOLVES) {
      var next = Math.min(1.0, at + step);
      var target = next >= 1 ? sketch : stepped(sketch, walked, starts, next);
      solves++;
      try {
        current = SketchSolver.solve(target, current, cancellationCheck, diagnose && next >= 1);
        at = next;
        step = Math.min(0.5, step * 1.5);
      } catch (error:SketchSolveError) {
        step /= 2;
        if (step < MIN_STEP)
          return null;
      }
    }
    return at >= 1 ? current : null;
  }

  /** The driving dimensions that differ from the seed's, and the values they have on it; null when none do (or the seed lacks geometry). */
  private static function start(sketch:ConstrainedSketch, seed:SolvedSketch):Null<ContinuationStart> {
    var coordinates = new Map<String, Array<Float>>();
    for (point in sketch.points()) {
      var at = pointOf(seed, point.id);
      if (at == null)
        return null;
      coordinates.set(point.id, at);
    }
    var radii = new Map<String, Float>();
    var entities = new Map<String, SketchEntity>();
    for (entity in sketch.entities()) {
      entities.set(entity.id, entity);
      if (SketchEntity.hasRadius(entity.kind)) {
        var radius = radiusOf(seed, entity.id);
        if (radius == null)
          return null;
        radii.set(entity.id, radius);
      }
    }
    var walked:Array<SketchConstraint> = [];
    var starts:Array<Float> = [];
    for (constraint in sketch.constraints()) {
      if (constraint.reference || constraint.inactive || !SketchConstraint.isDimension(constraint.kind))
        continue;
      var value = SketchMeasure.value(constraint, entities, coordinates, radii);
      if (value == null || Math.abs(value - constraint.value) <= 1e-9 * Math.max(1, Math.abs(constraint.value)))
        continue;
      walked.push(constraint);
      starts.push(value);
    }
    return walked.length == 0 ? null : new ContinuationStart(walked, starts);
  }

  private static function stepped(sketch:ConstrainedSketch, walked:Array<SketchConstraint>, starts:Array<Float>,
      t:Float):ConstrainedSketch {
    var result = sketch.copy();
    for (index in 0...walked.length)
      result.replaceConstraint(walked[index].withValue(starts[index] + (walked[index].value - starts[index]) * t));
    return result;
  }

  private static function pointOf(solved:SolvedSketch, id:String):Null<Array<Float>> {
    try return solved.point(id) catch (_:Dynamic) return null;
  }

  private static function radiusOf(solved:SolvedSketch, id:String):Null<Float> {
    try return solved.radius(id) catch (_:Dynamic) return null;
  }
}

/** The dimensions a walk moves and where they start. */
class ContinuationStart {
  public final walked:Array<SketchConstraint>;
  public final starts:Array<Float>;

  public function new(walked:Array<SketchConstraint>, starts:Array<Float>) {
    this.walked = walked;
    this.starts = starts;
  }
}
