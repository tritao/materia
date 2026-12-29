package materia.cad.sketch.edit;

import materia.cad.parametric.ExpressionValue;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchMeasure;
import materia.cad.sketch.SolvedSketch;

/**
  Dimensions on the selection, one command for every kind. What is selected
  decides the kind: a line is its length; a circle its radius (or diameter); an arc also its length; two points their
  distance (or horizontal or vertical distance); a point and a line the distance between them; two lines the angle.
  The new dimension starts at what the sketch measures. If it would over-constrain the sketch, it is made a reference
  (measured) dimension instead.
 */
class SketchDimensions {
  /** How many ways the selection can be dimensioned; `mode` runs 0 up to one less. */
  public static function modes(editor:SketchEditor):Int {
    final shape = classify(editor);
    return switch shape {
      case "points": 3;
      case "round": 2;
      case "arc": 3;
      default: 1;
    };
  }

  /** Dimensions the selection in the given mode (0 is the usual one). */
  public static function create(editor:SketchEditor, mode:Int = 0):SketchActionResult {
    final sketch = editor.sketch();
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to measure");
    final points = editor.selection.points();
    final entities =
      [for (id in editor.selection.entities()) for (entity in sketch.entities()) if (entity.id == id) entity];
    final id = fresh(sketch, "dimension");
    var draft:Null<SketchConstraint> = null;
    final shape = classify(editor);
    switch shape {
      case "line":
        final second = entities[0].second;
        if (second == null) return SketchActionResult.failure("that line is missing its second point");
        draft = SketchConstraint.distance(id, entities[0].first, second, 1);
      case "round":
        draft = mode == 1 ? SketchConstraint.diameter(id, entities[0].id, 1) : SketchConstraint.radius(id,
          entities[0].id, 1);
      case "arc":
        draft = if (mode == 1) SketchConstraint.diameter(id, entities[0].id, 1) else if (mode == 2)
          SketchConstraint.arcLength(id, entities[0].id, 1) else SketchConstraint.radius(id, entities[0].id, 1);
      case "points":
        draft = if (mode == 1) SketchConstraint.horizontalDistance(id, points[0], points[1], 1) else if (mode == 2)
          SketchConstraint.verticalDistance(id, points[0], points[1], 1) else SketchConstraint.distance(id,
          points[0], points[1], 1);
      case "point-line":
        draft = SketchConstraint.lineDistance(id, points[0], entities[0].id, 1);
      case "lines":
        draft = SketchConstraint.angle(id, entities[0].id, entities[1].id, 1);
      default:
        return SketchActionResult.failure("select a line, a circle or arc, two points, a point and a line, or two lines to dimension");
    }
    final created = draft;
    if (created == null)
      return SketchActionResult.failure("that cannot be measured here");
    final measured = measure(sketch, solved, created);
    if (measured == null)
      return SketchActionResult.failure("that cannot be measured here");
    var constraint:SketchConstraint = created;
    constraint = constraint.withValue(measured);
    if (SketchConstraint.mustBePositive(constraint.kind) && measured <= 0)
      return SketchActionResult.failure("that has no size to dimension");
    final add = (reference:Bool) -> function(sketchDraft:ConstrainedSketch):Void sketchDraft.addConstraint(reference
      ? constraint.asReference() : constraint);
    var result = editor.apply("Dimension", add(false));
    var reference = false;
    // A different component may already be redundant. A new driving dimension
    // removes a degree of freedom even when the overall status stays redundant.
    final after = editor.diagnostic();
    if (!result.ok || (after != null && after.status == "redundant"
      && after.degreesOfFreedom >= solved.diagnostic.degreesOfFreedom)) {
      // It would repeat or fight what is held: keep it as a measurement instead.
      if (result.ok)
        editor.undo();
      result = editor.apply("Reference dimension", add(true));
      reference = true;
    }
    if (!result.ok)
      return result;
    final finished = SketchActionResult.success(reference
      ? "added as a reference dimension: it is already determined" : "");
    finished.created = id;
    editor.selection.clear();
    editor.selection.selectConstraint(id);
    return finished;
  }

  /** Sets a dimension from what was typed: `42`, `1.5 in`, `width / 2`… (see `DimensionInput`). */
  public static function setValue(editor:SketchEditor, id:String, text:String,
      ?resolve:(String) -> Null<ExpressionValue>):SketchActionResult {
    final sketch = editor.sketch();
    var found:Null<SketchConstraint> = null;
    for (constraint in sketch.constraints()) {
      if (constraint.id == id)
        found = constraint;
    }
    final matched = found;
    if (matched == null)
      return SketchActionResult.failure("no such dimension: " + id);
    final constraint:SketchConstraint = matched;
    if (constraint.reference) return SketchActionResult.failure("reference dimensions are measured");
    if (!SketchConstraint.isDimension(constraint.kind))
      return SketchActionResult.failure("that constraint has no value");
    final kind = constraint.kind == "angle" ? ParameterKind.Angle : ParameterKind.Length;
    final input = DimensionInput.parse(text, kind, sketch.units, resolve);
    if (!input.ok)
      return SketchActionResult.failure(input.error ?? "");
    final value = kind == ParameterKind.Angle ? input.canonical : input.shown;
    if (SketchConstraint.mustBePositive(constraint.kind) && value <= 0)
      return SketchActionResult.failure("that must be larger than zero");
    final next = constraint.withValue(value);
    return editor.apply("Dimension value", function(draft:ConstrainedSketch):Void draft.replaceConstraint(next));
  }

  /** A driving dimension becomes a reference (it takes the measured value), or a reference becomes driving. */
  public static function toggleReference(editor:SketchEditor, id:String):SketchActionResult {
    final sketch = editor.sketch();
    final solved = editor.solution();
    for (constraint in sketch.constraints()) {
      if (constraint.id == id && SketchConstraint.isDimension(constraint.kind)) {
        var next = constraint.reference ? constraint.asReference(false) : constraint.asReference(true);
        if (constraint.reference && solved != null) {
          final measured = measure(sketch, solved, constraint);
          if (measured != null)
            next = next.withValue(measured);
        }
        return editor.apply("Toggle reference", function(draft:ConstrainedSketch):Void draft.replaceConstraint(next));
      }
    }
    return SketchActionResult.failure("no such dimension: " + id);
  }

  private static function classify(editor:SketchEditor):String {
    final sketch = editor.sketch();
    final points = editor.selection.points();
    final entities =
      [for (id in editor.selection.entities()) for (entity in sketch.entities()) if (entity.id == id) entity];
    if (points.length == 0 && entities.length == 1 && (entities[0].kind == "conic" || entities[0].kind == "spline"))
      return "none";
    if (points.length == 0 && entities.length == 1)
      return if (entities[0].kind == "line") "line" else if (entities[0].kind == "arc") "arc" else "round";
    if (points.length == 2 && entities.length == 0)
      return "points";
    if (points.length == 1 && entities.length == 1 && entities[0].kind == "line")
      return "point-line";
    if (points.length == 0 && entities.length == 2 && entities[0].kind == "line" && entities[1].kind == "line")
      return "lines";
    return "none";
  }

  private static function measure(sketch:ConstrainedSketch, solved:SolvedSketch,
      constraint:SketchConstraint):Null<Float> {
    final coordinates = Map<String, Array<Float>>();
    for (point in sketch.points())
      coordinates.set(point.id, solved.point(point.id));
    final radii = Map<String, Float>();
    final entities = Map<String, SketchEntity>();
    for (entity in sketch.entities()) {
      entities.set(entity.id, entity);
      if (entity.kind == "circle" || entity.kind == "arc")
        radii.set(entity.id, solved.radius(entity.id));
    }
    return SketchMeasure.value(constraint, entities, coordinates, radii);
  }

  private static function fresh(sketch:ConstrainedSketch, prefix:String):String {
    final taken = Map<String, Bool>();
    for (point in sketch.points()) taken.set(point.id, true);
    for (entity in sketch.entities()) taken.set(entity.id, true);
    for (constraint in sketch.constraints()) taken.set(constraint.id, true);
    var number = 0;
    while (taken.exists(prefix + number))
      number++;
    return prefix + number;
  }
}
