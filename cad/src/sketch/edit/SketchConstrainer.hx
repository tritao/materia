package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;

/**
  Constraints applied to the selection (the constraint buttons and keys): what the selection is decides what the
  constraint means, and a selection that does not fit says why. A constraint that would leave the sketch unsolvable
  is refused; one that repeats what is already held is kept with a warning.
 */
class SketchConstrainer {
  /** The kinds `apply` understands, in the order a toolbar would list them. */
  public static function kinds():Array<String> {
    return [
      "coincident",
      "horizontal",
      "vertical",
      "auto",
      "parallel",
      "perpendicular",
      "tangent",
      "equal",
      "collinear",
      "concentric",
      "midpoint",
      "symmetric",
      "fix"
    ];
  }

  public static function apply(editor:SketchEditor, kind:String):SketchActionResult {
    final sketch = editor.sketch();
    final points = editor.selection.points();
    final entities:Array<SketchEntity> = [];
    for (id in editor.selection.entities()) {
      final found = entityNamed(sketch, id);
      if (found != null)
        entities.push(found);
    }
    final solved = editor.solution();
    if (points.length == 0 && entities.length == 0)
      return SketchActionResult.failure("select something to constrain");
    var plan:Array<ConstraintPlan> = [];
    switch kind {
      case "horizontal", "vertical":
        final lines = [for (entity in entities) if (entity.kind == "line") entity];
        if (lines.length == 0 || lines.length != entities.length || points.length > 0)
          return SketchActionResult.failure("select lines to make " + kind);
        for (line in lines)
          plan.push(ConstraintPlan(kind, line.id, null, null));
      case "auto":
        final lines = [for (entity in entities) if (entity.kind == "line") entity];
        if (lines.length == 0 || solved == null)
          return SketchActionResult.failure("select lines to make level or upright");
        for (line in lines) {
          final a = solved.point(line.first);
          final b = solved.point(line.second ?? throw "line missing end point");
          plan.push(ConstraintPlan(Math.abs(b[0] - a[0]) >= Math.abs(b[1] - a[1]) ? "horizontal" : "vertical",
            line.id, null, null));
        }
      case "coincident":
        if (points.length == 2 && entities.length == 0)
          plan.push(ConstraintPlan("coincident", points[0], points[1], null));
        else if (points.length == 1 && entities.length == 1 && entities[0] != null)
          plan.push(ConstraintPlan("pointOn", points[0], entities[0].id, null));
        else
          return SketchActionResult.failure("select two points, or a point and a curve");
      case "midpoint":
        if (points.length != 1 || entities.length != 1 || entities[0].kind != "line")
          return SketchActionResult.failure("select a point and a line");
        plan.push(ConstraintPlan("midpoint", points[0], entities[0].id, null));
      case "parallel", "perpendicular", "collinear":
        final lines = [for (entity in entities) if (entity.kind == "line") entity];
        if (lines.length < 2 || lines.length != entities.length || points.length > 0)
          return SketchActionResult.failure("select two or more lines to make " + kind);
        for (index in 1...lines.length)
          plan.push(ConstraintPlan(kind, lines[0].id, lines[index].id, null));
      case "equal":
        if (entities.length < 2 || points.length > 0)
          return SketchActionResult.failure("select two or more lines, or circles and arcs, to make equal");
        final first = entities[0];
        for (index in 1...entities.length) {
          final other = entities[index];
          if ((first.kind == "line") != (other.kind == "line"))
            return SketchActionResult.failure("equal needs lines with lines, or circles and arcs with circles and arcs");
          plan.push(ConstraintPlan("equal", first.id, other.id, null));
        }
      case "tangent":
        if (entities.length != 2 || points.length > 0)
          return SketchActionResult.failure("select two curves to make tangent");
        if (entities[0].kind == "line" && entities[1].kind == "line")
          return SketchActionResult.failure("two lines cannot be tangent; make them collinear");
        plan.push(ConstraintPlan("tangent", entities[0].id, entities[1].id, null));
      case "concentric":
        final rounds = [for (entity in entities) if (entity.kind != "line") entity];
        if (rounds.length < 2 || rounds.length != entities.length || points.length > 0)
          return SketchActionResult.failure("select two or more circles or arcs to make concentric");
        for (index in 1...rounds.length)
          plan.push(ConstraintPlan("concentric", rounds[0].id, rounds[index].id, null));
      case "symmetric":
        final lines = [for (entity in entities) if (entity.kind == "line") entity];
        if (points.length == 2 && lines.length == 1 && entities.length == 1)
          plan.push(ConstraintPlan("symmetric", points[0], points[1], lines[0].id));
        else if (points.length == 3 && entities.length == 0)
          plan.push(ConstraintPlan("pointSymmetric", points[0], points[1], points[2]));
        else
          return SketchActionResult.failure("select two points and a line, or three points (the last is the centre)");
      case "fix":
        for (id in points)
          plan.push(ConstraintPlan("fixed", id, null, null));
        for (entity in entities) {
          for (id in entity.pointIds()) {
            if (!points.contains(id))
              plan.push(ConstraintPlan("fixed", id, null, null));
          }
        }
      default:
        return SketchActionResult.failure("unknown constraint: " + kind);
    }
    // Not twice: a constraint the sketch already has is not added again.
    final existing = [for (constraint in sketch.constraints()) describe(constraint.kind, constraint.first,
      constraint.second, constraint.third)];
    plan =
      [for (item in plan) if (!existing.contains(describe(item.kind, item.first, item.second, item.third))) item];
    if (plan.length == 0)
      return SketchActionResult.failure("the sketch already has that");
    return editor.apply(kindLabel(kind), function(draft:ConstrainedSketch):Void {
      final w = SketchDraftWriter(draft);
      for (item in plan)
        w.add(make(w.fresh(item.kind), item));
    });
  }

  private static function make(id:String, item:ConstraintPlan):SketchConstraint {
    final second = item.second ?? "";
    final third = item.third ?? "";
    return switch item.kind {
      case "fixed": SketchConstraint.fixed(id, item.first);
      case "coincident": SketchConstraint.coincident(id, item.first, second);
      case "horizontal": SketchConstraint.horizontal(id, item.first);
      case "vertical": SketchConstraint.vertical(id, item.first);
      case "parallel": SketchConstraint.parallel(id, item.first, second);
      case "perpendicular": SketchConstraint.perpendicular(id, item.first, second);
      case "collinear": SketchConstraint.collinear(id, item.first, second);
      case "equal": SketchConstraint.equal(id, item.first, second);
      case "tangent": SketchConstraint.tangent(id, item.first, second);
      case "concentric": SketchConstraint.concentric(id, item.first, second);
      case "midpoint": SketchConstraint.midpoint(id, item.first, second);
      case "pointOn": SketchConstraint.pointOn(id, item.first, second);
      case "symmetric": SketchConstraint.symmetric(id, item.first, second, third);
      default: SketchConstraint.pointSymmetric(id, item.first, second, third);
    };
  }

  private static function describe(kind:String, first:String, second:Null<String>, third:Null<String>):String
    return kind + ":" + first + ":" + second + ":" + third;

  private static function kindLabel(kind:String):String
    return "Constraint: " + kind;

  private static function entityNamed(sketch:ConstrainedSketch, id:String):Null<SketchEntity> {
    for (entity in sketch.entities()) {
      if (entity.id == id)
        return entity;
    }
    return null;
  }
}

private class ConstraintPlan {

  public function new(public final kind:String, public final first:String, public final second:Null<String>,
      public final third:Null<String>) {}
}
