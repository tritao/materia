package materia.cad.sketch;

import materia.cad.parametric.EvaluationCancelled;

/**
  A sketch's variables and constraints as one solve sees them: point x/y
  pairs then radii, their names, the constraint list, and the solve's scale
  and tolerance. Fixed for the solve; the other solver parts read it.
 */
class SketchLayout {
  public final pointIndex:Map<String, Int> = Map();
  public final radiusIndex:Map<String, Int> = Map();
  public final points:Map<String, SketchPoint> = Map();
  public final entities:Map<String, SketchEntity> = Map();
  /** The driving constraints, solved for. */
  public final constraintList:Array<SketchConstraint>;
  /** The reference (measured) dimensions, evaluated after the solve and left out of it and its diagnosis. */
  public final referenceList:Array<SketchConstraint>;
  /** Every constraint index, ascending. */
  public final allConstraints:Array<Int>;
  /** The constraints the layout adds itself (an arc's end points on its circle); diagnoses never report them. */
  public final internalIds:Map<String, Bool> = Map();
  /** Entity ids for radius variables, in variable order starting at `sketch.viewPoints().length * 2`. */
  public final radiusEntityIds:Array<String> = [];
  var cachedVariableNames:Null<Array<String>> = null;
  /** Each variable's name (point id with #x/#y, entity id with #r), built lazily so solves that only hash ids avoid allocating strings. */
  public var variableNames:Array<String> {
    get {
      final names = cachedVariableNames;
      if (names != null) return names;
      final built:Array<String> = [];
      built.reserve(variableCount);
      for (point in sketch.viewPoints()) {
        built.push(point.id + "#x");
        built.push(point.id + "#y");
      }
      for (entityId in radiusEntityIds)
        built.push(entityId + "#r");
      cachedVariableNames = built;
      return built;
    }
  }

  public private(set) var variableCount:Int = 0;
  /** Lengths are solved divided by this (see `characteristicScale`). */
  public var normalizationScale:Float = 1;
  /** Variables that are ratios (a conic's rho), not lengths: they are solved unscaled. */
  final ratioVariables:Map<Int, Bool> = Map();

  /** What variable `index` is divided by in a solve: the sketch's scale, or 1 for a ratio. */
  public function variableScale(index:Int):Float
    return ratioVariables.exists(index) ? 1.0 : normalizationScale;

  public function isRatio(index:Int):Bool
    return ratioVariables.exists(index);
  public final solveTolerance:Float;

  public function new(public final sketch:ConstrainedSketch, final cancellationCheck:Null<() -> Bool>) {
    final rawConstraints = sketch.viewConstraints();
    final rawPoints = sketch.viewPoints();
    final rawEntities = sketch.viewEntities();
    constraintList = [];
    referenceList = [];
    constraintList.reserve(rawConstraints.length);
    for (constraint in rawConstraints) {
      if (!constraint.inactive) {
        if (constraint.reference) referenceList.push(constraint);
        else constraintList.push(constraint);
      }
    }
    // Constraints whose ids start with "ext." hold model geometry in place (see `ExternalGeometry`): they count in the solve and
    // are never reported, like an arc's own rows.
    for (constraint in constraintList) {
      if (constraint.id.startsWith("ext."))
        internalIds.set(constraint.id, true);
    }
    solveTolerance = sketch.settings.tolerance;
    var count = 0;
    for (point in rawPoints) {
      points.set(point.id, point);
      pointIndex.set(point.id, count);
      count += 2;
    }
    for (entity in rawEntities) {
      entities.set(entity.id, entity);
      if (SketchEntity.hasRadius(entity.kind)) {
        radiusIndex.set(entity.id, count);
        radiusEntityIds.push(entity.id);
        if (!SketchEntity.radiusIsLength(entity.kind)) ratioVariables.set(count, true);
        count++;
      }
      if (entity.kind == "arc") {
        // The start and end points both lie on the arc's circle: the radius is a variable too.
        final startInternal = SketchConstraint.raw(entity.id + "#start", "arcStart", entity.id, null, null, 0);
        constraintList.push(startInternal);
        internalIds.set(startInternal.id, true);
        final endInternal = SketchConstraint.raw(entity.id + "#end", "arcEnd", entity.id, null, null, 0);
        constraintList.push(endInternal);
        internalIds.set(endInternal.id, true);
      }
      if (entity.kind == "ellipseArc") {
        // The start and end points both lie on the arc's ellipse.
        final startInternal = SketchConstraint.raw(entity.id + "#start", "ellipseStart", entity.id, null, null, 0);
        constraintList.push(startInternal);
        internalIds.set(startInternal.id, true);
        final endInternal = SketchConstraint.raw(entity.id + "#end", "ellipseEnd", entity.id, null, null, 0);
        constraintList.push(endInternal);
        internalIds.set(endInternal.id, true);
      }
    }
    variableCount = count;
    allConstraints = [for (index in 0...constraintList.length) index];
  }

  /** An arc's radius at the authored pose: its start point's distance from the centre. */
  public function authoredRadius(entity:SketchEntity):Float {
    if (entity.kind != "arc") return entity.radius;
    final second = entity.second;
    if (second == null) return 0;
    final center = points.get(entity.first);
    final start = points.get(second);
    if (center == null || start == null) return 0;
    return Math.sqrt((start.x - center.x) * (start.x - center.x) + (start.y - center.y) * (start.y - center.y));
  }

  public function checkCancelled():Void {
    if (cancellationCheck != null && cancellationCheck())
      throw EvaluationCancelled();
  }

  public function invalid(message:String, ids:Array<String>):SketchSolveError
    return SketchSolveError(SolveDiagnostic({
      status: "invalid",
      converged: false,
      residual: Math.POSITIVE_INFINITY,
      degreesOfFreedom: variableCount,
      iterations: 0,
      constraintIds: ids,
      message: message
    }));

  function requirePoint(id:Null<String>, owner:String):SketchPoint {
    if (id == null)
      throw invalid("entity references a missing point", [owner]);
    final point = points.get(id);
    if (point == null)
      throw invalid("entity references a missing point", [owner]);
    return point;
  }

  /** Checks settings, points, entities and constraint values (references are checked by evaluating once). */
  public function validate():Void {
    if (sketch.units == null || sketch.units.trim() == "")
      throw invalid("sketch units must be nonempty", []);
    if (!Math.isFinite(sketch.settings.tolerance) || sketch.settings.tolerance <= 0
      || !Math.isFinite(sketch.settings.rankTolerance) || sketch.settings.rankTolerance <= 0
      || sketch.settings.maxIterations <= 0
      || !Math.isFinite(sketch.settings.initialDamping) || sketch.settings.initialDamping <= 0) {
      throw invalid("solver tolerances, iteration limit, and damping must be finite and positive", []);
    }
    for (point in sketch.viewPoints()) {
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y))
        throw invalid("point coordinates must be finite", [point.id]);
    }
    for (entity in sketch.viewEntities()) {
      for (i in 0...entity.pointCount()) {
        if (!points.exists(entity.pointAt(i)))
          throw invalid("entity references a missing point", [entity.id]);
      }
      if (entity.kind != "circle" && entity.second == null)
        throw invalid("entity references a missing point", [entity.id]);
      if ((entity.kind == "arc" || entity.kind == "ellipseArc") && entity.third == null)
        throw invalid("entity references a missing point", [entity.id]);
      if (entity.kind == "ellipseArc" && entity.fourth == null)
        throw invalid("entity references a missing point", [entity.id]);
      if (entity.kind != "line" && entity.kind != "spline"
        && !SketchEntity.hasRadius(entity.kind)) {
        throw invalid("unsupported entity kind", [entity.id]);
      }
      if (entity.kind == "spline") {
        if (entity.controls.length < entity.degree + 1 || entity.degree < 1) {
          throw invalid("a spline of degree " + entity.degree + " needs at least " + (entity.degree + 1)
            + " control points", [entity.id]);
        }
        continue;
      }
      if (entity.kind == "conic") {
        if (entity.third == null)
          throw invalid("entity references a missing point", [entity.id]);
        if (!(entity.radius > 0 && entity.radius < 1))
          throw invalid("a conic's rho must be between 0 and 1", [entity.id]);
      }
      if (entity.kind == "ellipse" || entity.kind == "ellipseArc") {
        final centre = requirePoint(entity.first, entity.id);
        final major = requirePoint(entity.second, entity.id);
        if (!Math.isFinite(entity.radius) || entity.radius <= 0)
          throw invalid("ellipse radii must be positive", [entity.id]);
        if (centre.x == major.x && centre.y == major.y)
          throw invalid("an ellipse needs a major axis", [entity.id]);
        if (entity.kind == "ellipseArc") {
          final start = requirePoint(entity.third, entity.id);
          final end = requirePoint(entity.fourth, entity.id);
          if (start.x == end.x && start.y == end.y)
            throw invalid("an arc needs different start and end points", [entity.id]);
        }
      }
      if (entity.kind == "circle" && (!Math.isFinite(entity.radius) || entity.radius <= 0))
        throw invalid("circle and arc radii must be positive", [entity.id]);
      if (entity.kind == "arc") {
        if (authoredRadius(entity) <= 0)
          throw invalid("circle and arc radii must be positive", [entity.id]);
        final start = requirePoint(entity.second, entity.id);
        final end = requirePoint(entity.third, entity.id);
        if (start.x == end.x && start.y == end.y)
          throw invalid("an arc needs different start and end points", [entity.id]);
      }
      if (entity.kind == "line") {
        final a = requirePoint(entity.first, entity.id);
        final b = requirePoint(entity.second, entity.id);
        if (a.x == b.x && a.y == b.y) throw invalid("collapsed authored line", [entity.id]);
      }
    }
    var constraintIndex = 0;
    for (constraint in constraintList) {
      if (constraintIndex++ % 16 == 0)
        checkCancelled();
      if (!Math.isFinite(constraint.value)) throw invalid("constraint values must be finite", [constraint.id]);
      if (SketchConstraint.mustBePositive(constraint.kind) && constraint.value <= 0)
        throw invalid("distance, radius, diameter and arc length constraints must be positive", [constraint.id]);
    }
    for (constraint in referenceList) {
      if (!SketchConstraint.isDimension(constraint.kind)) {
        throw invalid("only dimensions (distances, radii, angles and the like) can be reference dimensions",
          [constraint.id]);
      }
    }
  }

  /** The authored pose: point x/y pairs, then radii. */
  public function authoredPose():Array<Float> {
    final x:Array<Float> = [];
    x.reserve(variableCount);
    for (point in sketch.viewPoints()) {
      x.push(point.x);
      x.push(point.y);
    }
    for (entity in sketch.viewEntities()) {
      if (SketchEntity.hasRadius(entity.kind)) x.push(authoredRadius(entity));
    }
    return x;
  }

  /** The pose a solve starts from: `seed`'s values where it has them, the authored ones elsewhere. */
  public function seededPose(seed:Null<SolvedSketch>):Array<Float> {
    final x:Array<Float> = [];
    x.reserve(variableCount);
    for (point in sketch.viewPoints()) {
      final seeded = seed?.tryViewPoint(point.id);
      if (seeded == null) {
        x.push(point.x);
        x.push(point.y);
      } else {
        x.push(seeded[0]);
        x.push(seeded[1]);
      }
    }
    for (entity in sketch.viewEntities()) {
      if (SketchEntity.hasRadius(entity.kind)) {
        final seeded = seed?.tryRadius(entity.id);
        final radius = seeded ?? authoredRadius(entity);
        x.push(radius);
      }
    }
    return x;
  }

  /** The larger extent of the points, the largest radius or length dimension; 1 for an empty sketch. */
  public function characteristicScale(x:Array<Float>):Float {
    var minimumX = Math.POSITIVE_INFINITY;
    var maximumX = Math.NEGATIVE_INFINITY;
    var minimumY = Math.POSITIVE_INFINITY;
    var maximumY = Math.NEGATIVE_INFINITY;
    final pts = sketch.viewPoints();
    for (point in pts) {
      final index = pointIndex.get(point.id);
      if (index == null) continue;
      minimumX = Math.min(minimumX, x[index]);
      maximumX = Math.max(maximumX, x[index]);
      minimumY = Math.min(minimumY, x[index + 1]);
      maximumY = Math.max(maximumY, x[index + 1]);
    }
    var scale = pts.length == 0 ? 1 : Math.max(maximumX - minimumX, maximumY - minimumY);
    for (entity in sketch.viewEntities()) {
      if (SketchEntity.hasRadius(entity.kind)) {
        final index = radiusIndex.get(entity.id);
        if (index == null) continue;
        scale = Math.max(scale, Math.abs(x[index]));
      }
    }
    for (constraint in constraintList) {
      if (SketchConstraint.isLengthDimension(constraint.kind))
        scale = Math.max(scale, Math.abs(constraint.value));
    }
    return scale > 0 ? scale : 1;
  }

  public function norm(values:Array<Float>):Float {
    var sum = 0.0;
    for (index in 0...values.length) {
      if (index % 1024 == 0)
        checkCancelled();
      sum += values[index] * values[index];
    }
    return Math.sqrt(sum);
  }
}
