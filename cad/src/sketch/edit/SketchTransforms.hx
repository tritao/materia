package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolvedSketch;

/**
  operations on the selection as a whole: move, rotate, scale, mirror, copy and paste. The selected
  entities and points, with every point the entities use, are the set. Each is one undoable `apply`; one that the sketch's constraints
  forbid (rotating a line held horizontal, say) is refused with the constraints named.
 */
class SketchTransforms {
  /** The ids the selection stands for: its points and entities, and the points its entities use. */
  private static function setOf(editor:SketchEditor, draft:ConstrainedSketch):SelectionSet {
    final entityIds = editor.selection.entities();
    final pointIds = editor.selection.points().copy();
    final entities:Array<SketchEntity> = [];
    for (entity in draft.viewEntities()) {
      if (entityIds.contains(entity.id)) {
        entities.push(entity);
        for (id in entity.pointIds()) {
          if (!pointIds.contains(id))
            pointIds.push(id);
        }
      }
    }
    return SelectionSet(pointIds, entities);
  }

  private static function inside(set:SelectionSet, constraint:SketchConstraint):Bool {
    var any = false;
    for (id in [constraint.first, constraint.second, constraint.third]) {
      if (id == null)
        continue;
      any = true;
      if (!set.points.contains(id) && !set.hasEntity(id))
        return false;
    }
    return any;
  }

  /**
    Rewrites the selected set with `place` applied to every point, and `factor` to lengths (circle radii and the length dimensions among
    the set's own points and entities). Every other point is rewritten at its solved position, so the solver starts from a consistent draft.
   */
  private static function transform(editor:SketchEditor, label:String, place:(Float, Float) -> Array<Float>,
      factor:Float):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution");
    final solution:SolvedSketch = solved;
    if (editor.selection.isEmpty())
      return SketchActionResult.failure("select something first");
    final draft = editor.peek();
    final set = setOf(editor, draft);
    final expected = Map<String, Array<Float>>();
    final result = editor.apply(label, function(d:ConstrainedSketch):Void {
      for (point in d.points()) {
        final at = solution.viewPoint(point.id);
        final moved = set.points.contains(point.id) ? place(at[0], at[1]) : at;
        if (set.points.contains(point.id))
          expected.set(point.id, moved);
        d.replacePoint(SketchPoint(point.id, moved[0], moved[1]));
      }
      if (factor != 1) {
        for (entity in set.entities) {
          if (SketchEntity.radiusIsLength(entity.kind) && SketchEntityCopy.needsEqualRadius(entity))
            d.replaceEntity(entity.withRadius(solution.radius(entity.id) * factor));
        }
      }
      if (factor != 1) {
        for (constraint in d.constraints()) {
          if (SketchConstraint.isLengthDimension(constraint.kind) && !constraint.reference && inside(set, constraint))
            d.replaceConstraint(constraint.withValue(constraint.value * factor));
        }
      }
      // What is tied to the set follows it: solve with the set pinned where it was put, and take the rest from that, so the
      // solver does not split the move between the set and its neighbours.
      final probe = d.copy();
      for (id in set.points)
        probe.addConstraint(SketchConstraint.fixed("tmp.fix." + id, id));
      try {
        final pinned = probe.solve(null, null, false);
        for (point in d.points()) {
          final at = pinned.viewPoint(point.id);
          d.replacePoint(SketchPoint(point.id, at[0], at[1]));
        }
      } catch (_:SketchSolveError) {
        // Keep the transformed set positions when the pinned follow-up solve cannot converge.
      }
    }, true);
    if (!result.ok)
      return result;
    // Constraints may pull the set back (a line held horizontal does not rotate): then the transform did not happen.
    final now = editor.solution();
    if (now == null) {
      editor.undo();
      return SketchActionResult.failure("the sketch has no solution");
    }
    for (id => value in expected) {
      final want = value;
      if (want == null)
        continue;
      final got = now.viewPoint(id);
      if (Math.abs(want[0] - got[0]) > 1e-6 * Math.max(1.0, Math.abs(want[0]))
        || Math.abs(want[1] - got[1]) > 1e-6 * Math.max(1.0, Math.abs(want[1]))) {
        editor.undo();
        return SketchActionResult.failure("its constraints hold " + id + " in place");
      }
    }
    return result;
  }

  public static function move(editor:SketchEditor, dx:Float, dy:Float):SketchActionResult
    return transform(editor, "Move", function(x:Float, y:Float):Array<Float> return [x + dx, y + dy], 1);

  /** Turns the selection by `radians` (counterclockwise) about (cx, cy). */
  public static function rotate(editor:SketchEditor, cx:Float, cy:Float, radians:Float):SketchActionResult {
    final c = Math.cos(radians);
    final s = Math.sin(radians);
    return transform(editor, "Rotate", function(x:Float, y:Float):Array<Float> return [
      cx + (x - cx) * c - (y - cy) * s,
      cy + (x - cx) * s + (y - cy) * c
    ], 1);
  }

  /** Scales the selection by `factor` about (cx, cy); its length dimensions scale with it. */
  public static function scale(editor:SketchEditor, cx:Float, cy:Float, factor:Float):SketchActionResult {
    if (!(factor > 0))
      return SketchActionResult.failure("the scale factor must be positive");
    return transform(editor, "Scale", function(x:Float, y:Float):Array<Float> return [
      cx + (x - cx) * factor,
      cy + (y - cy) * factor
    ], factor);
  }

  // ---- Mirror ---------------------------------------------------------------------------------------------

  /**
    Mirrors the selection across the line `axisId` (not itself in the selection): a copy of every selected entity, each point held
    symmetric to its original about the line (`symmetric`) and each circle or arc equal in radius. A point that lies on the line is
    shared with the copy, so a mirrored shape closes on the axis.
   */
  public static function mirror(editor:SketchEditor, axisId:String):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution");
    final solution:SolvedSketch = solved;
    final draft = editor.peek();
    var axis:Null<SketchEntity> = null;
    for (entity in draft.viewEntities()) {
      if (entity.id == axisId)
        axis = entity;
    }
    if (axis == null || axis.kind != "line")
      return SketchActionResult.failure("mirror across a line");
    final line:SketchEntity = axis;
    final lineSecond = line.second;
    if (lineSecond == null)
      return SketchActionResult.failure("the mirror line has no end point");
    final a = solution.viewPoint(line.first);
    final b = solution.viewPoint(lineSecond);
    var ux = b[0] - a[0];
    var uy = b[1] - a[1];
    final length = Math.sqrt(ux * ux + uy * uy);
    if (length < 1e-12)
      return SketchActionResult.failure("the mirror line has no length");
    ux /= length;
    uy /= length;
    final set = setOf(editor, draft);
    set.removeEntity(axisId);
    if (set.entities.length == 0)
      return SketchActionResult.failure("select what to mirror first");
    final reflect = function(x:Float, y:Float):Array<Float> {
      final px = x - a[0];
      final py = y - a[1];
      final along = px * ux + py * uy;
      return [a[0] + 2 * along * ux - px, a[1] + 2 * along * uy - py];
    };
    final side = function(x:Float, y:Float):Float return (x - a[0]) * uy - (y - a[1]) * ux;
    final tolerance = 1e-9 * Math.max(1.0, length);
    final made:Array<String> = [];
    final result = editor.apply("Mirror", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final points = Map<String, String>();
      for (id in set.points) {
        final at = solution.viewPoint(id);
        if (Math.abs(side(at[0], at[1])) < tolerance) {
          points.set(id, id);
          continue;
        }
        final image = reflect(at[0], at[1]);
        final copy = w.point(image[0], image[1]);
        points.set(id, copy);
        w.add(SketchConstraint.symmetric(w.fresh("symmetric"), id, copy, axisId));
      }
      for (entity in set.entities) {
        // Reflection reverses the sense of turning.
        final copyId = SketchEntityCopy.make(w, entity, points, SketchEntityCopy.radiusIn(entity, solution), true);
        if (entity.kind != "line")
          w.equal(entity.id, copyId);
        made.push(copyId);
      }
    });
    if (result.ok) {
      editor.selection.clear();
      for (id in made)
        editor.selection.addEntity(id);
    }
    return result;
  }

  // ---- Copy and paste -------------------------------------------------------------------------------------

  /** The selection as it is solved now, with the constraints among it (fixed and hidden external rows are left out), or null when nothing is selected. */
  public static function copy(editor:SketchEditor):Null<SketchClip> {
    final solved = editor.solution();
    if (solved == null || editor.selection.isEmpty())
      return null;
    final draft = editor.peek();
    final set = setOf(editor, draft);
    final points = [for (id in set.points) {
      final at = solved.viewPoint(id);
      SketchPoint(id, at[0], at[1]);
    }];
    final entities = [for (entity in set.entities) SketchEntityCopy.needsEqualRadius(entity)
      ? entity.withRadius(solved.radius(entity.id)) : entity];
    final constraints = [for (constraint in draft.viewConstraints()) if (constraint.kind != "fixed"
      && !constraint.id.startsWith("ext.") && inside(set, constraint)) constraint];
    return SketchClip(points, entities, constraints);
  }

  /** Puts a clip down `dx`, `dy` from where it was, with new ids (constraints among it come with it), and selects it. */
  public static function paste(editor:SketchEditor, clip:SketchClip, dx:Float, dy:Float):SketchActionResult {
    final made:Array<String> = [];
    final result = editor.apply("Paste", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final names = Map<String, String>();
      for (point in clip.points)
        names.set(point.id, w.point(point.x + dx, point.y + dy));
      for (entity in clip.entities) {
        final id = SketchEntityCopy.make(w, entity, names, entity.radius);
        names.set(entity.id, id);
        made.push(id);
      }
      for (constraint in clip.constraints) {
        final first = names.get(constraint.first);
        if (first == null)
          continue;
        final second = constraint.second == null ? null : names.get(constraint.second);
        final third = constraint.third == null ? null : names.get(constraint.third);
        w.add(SketchConstraint.raw(w.fresh("c"), constraint.kind, first, second, third,
          constraint.value).asReference(constraint.reference).asInactive(constraint.inactive));
      }
    });
    if (result.ok) {
      editor.selection.clear();
      for (id in made)
        editor.selection.addEntity(id);
    }
    return result;
  }
}

private class SelectionSet {

  public function new(public final points:Array<String>, public final entities:Array<SketchEntity>) {}

  public function hasEntity(id:String):Bool {
    for (entity in entities) {
      if (entity.id == id)
        return true;
    }
    return false;
  }

  public function removeEntity(id:String):Void {
    for (entity in entities.copy()) {
      if (entity.id == id)
        entities.remove(entity);
    }
  }
}
