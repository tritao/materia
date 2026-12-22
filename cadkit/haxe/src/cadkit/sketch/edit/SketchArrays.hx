package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;

/**
	Patterns of the selection: copies that stay tied to the original, so editing the original moves them all.
	Each copy's points are held a fixed step from the previous copy's by a constraint (`translated` along a construction line that is the
	step, which can be dimensioned like any line; `rotated` about a centre point by a fixed angle), and circles are held equal. The
	constraints of an array share the id prefix `arrN.`, which is how an array is found again.
*/
class SketchArrays {
  /**
		`count` copies in all, the original included, each (dx, dy) from the one before. The step is drawn as a construction line from the middle of the
		selection, with its horizontal and vertical extents as dimensions. Returns the array's id (`arr0`, …) in the result's `created`.
	*/
  public static function linear(editor:SketchEditor, dx:Float, dy:Float, count:Int):SketchActionResult {
    if (count < 2)
      return SketchActionResult.failure("an array needs at least two copies");
    if (dx == 0 && dy == 0)
      return SketchActionResult.failure("the step must be more than nothing");
    return build(editor, count, function(w:SketchDraftWriter, group:String, middle:Array<Float>):CopyRule {
      var s = w.point(middle[0], middle[1]), e = w.point(middle[0] + dx, middle[1] + dy);
      var vector = w.line(s, e, true);
      w.add(SketchConstraint.horizontalDistance(group + ".dx", s, e, dx));
      w.add(SketchConstraint.verticalDistance(group + ".dy", s, e, dy));
      return new CopyRule(function(at:Array<Float>, copy:Int):Array<Float> return [at[0] + dx * copy,
        at[1] + dy * copy],
        function(w:SketchDraftWriter, id:String, from:String,
          to:String):Void w.add(SketchConstraint.translated(id, to, from, vector)));
    });
  }

  /**
		`count` copies in all about (cx, cy): each turned `step` radians (counterclockwise) from the one before. An existing point at the
		centre is used, otherwise one is made. `step` is the angle between neighbours; use `fullTurn` for copies spread round a circle.
	*/
  public static function polar(editor:SketchEditor, cx:Float, cy:Float, step:Float, count:Int):SketchActionResult {
    if (count < 2)
      return SketchActionResult.failure("an array needs at least two copies");
    if (step == 0)
      return SketchActionResult.failure("the step must be more than nothing");
    // A constrained point can solve away from its authored seed.
    var solved = editor.solution();
    if (solved == null) return SketchActionResult.failure("the sketch has no solution");
    var centre:Null<String> = null;
    for (point in editor.peek().viewPoints())
      if (Math.abs(solved.x(point.id) - cx) < 1e-9 && Math.abs(solved.y(point.id) - cy) < 1e-9) {
        centre = point.id;
        break;
      }
    return build(editor, count, function(w:SketchDraftWriter, group:String, middle:Array<Float>):CopyRule {
      var pivot:String = centre ?? w.point(cx, cy);
      return new CopyRule(function(at:Array<Float>, copy:Int):Array<Float> {
        var c = Math.cos(step * copy), t = Math.sin(step * copy);
        return [cx + (at[0] - cx) * c - (at[1] - cy) * t, cy + (at[0] - cx) * t + (at[1] - cy) * c];
      }, function(w:SketchDraftWriter, id:String, from:String,
          to:String):Void w.add(SketchConstraint.rotated(id, to, from, pivot, step)));
    });
  }

  /** The angle between neighbours that spreads `count` copies evenly round a full circle. */
  public static function fullTurn(count:Int):Float
    return 2 * Math.PI / count;

  /** Changes the step of a polar array (every rotation constraint of the array takes the new angle). */
  public static function setStep(editor:SketchEditor, group:String, step:Float):SketchActionResult {
    if (step == 0)
      return SketchActionResult.failure("the step must be more than nothing");
    var found = false;
    for (constraint in editor.sketch().viewConstraints())
      found = found || (constraint.kind == "rotated" && constraint.id.startsWith(group + "."));
    if (!found)
      return SketchActionResult.failure("no polar array named " + group);
    return editor.apply("Array step", function(d:ConstrainedSketch):Void {
      for (constraint in d.constraints())
        if (constraint.kind == "rotated" && constraint.id.startsWith(group + "."))
          d.replaceConstraint(constraint.withValue(step));
    }, true);
  }

  /** The ids of the arrays in a sketch (`arr0`, …). */
  public static function arrays(sketch:ConstrainedSketch):Array<String> {
    var result:Array<String> = [];
    for (constraint in sketch.viewConstraints())
      if (constraint.id.startsWith("arr")) {
        var dot = constraint.id.indexOf(".");
        var group = dot < 0 ? constraint.id : constraint.id.substr(0, dot);
        if (result.indexOf(group) < 0)
          result.push(group);
      }
    return result;
  }

  private static function build(editor:SketchEditor, count:Int,
      start:(SketchDraftWriter, String, Array<Float>) -> CopyRule):SketchActionResult {
    var solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution");
    var solution = solved;
    if (editor.selection.isEmpty())
      return SketchActionResult.failure("select what to repeat first");
    var draft = editor.peek();
    var entityIds = editor.selection.entities(), pointIds = editor.selection.points();
    var entities:Array<SketchEntity> = [];
    for (entity in draft.viewEntities())
      if (entityIds.indexOf(entity.id) >= 0) {
        entities.push(entity);
        for (id in entity.pointIds())
          if (pointIds.indexOf(id) < 0)
            pointIds.push(id);
      }
    var sx = 0.0, sy = 0.0;
    for (id in pointIds) {
      var at = solved.viewPoint(id);
      sx += at[0];
      sy += at[1];
    }
    var middle = [sx / pointIds.length, sy / pointIds.length];
    var made:Array<String> = [];
    var created = "";
    var result = editor.apply("Array", function(d:ConstrainedSketch):Void {
      var w = new SketchDraftWriter(d);
      var number = 0;
      var taken = arrays(d);
      while (taken.indexOf("arr" + number) >= 0)
        number++;
      var group = "arr" + number;
      created = group;
      var rule = start(w, group, middle);
      var previous = new Map<String, String>();
      for (id in pointIds)
        previous.set(id, id);
      var previousEntities = new Map<String, String>();
      for (entity in entities)
        previousEntities.set(entity.id, entity.id);
      var serial = 0;
      for (copy in 1...count) {
        var names = new Map<String, String>();
        for (id in pointIds) {
          var at = solution.viewPoint(id);
          // Each copy starts where its rule puts it, so the solve has nothing to do.
          var spot = rule.place(at, copy);
          var fresh = w.point(spot[0], spot[1]);
          names.set(id, fresh);
          var prevPoint = previous.get(id);
          if (prevPoint == null) throw "missing previous point in array: " + id;
          rule.tie(w, group + "." + serial++, prevPoint, fresh);
        }
        for (entity in entities) {
          var id = SketchEntityCopy.make(w, entity, names, SketchEntityCopy.radiusIn(entity, solution));
          if (SketchEntityCopy.needsEqualRadius(entity)) {
            var prevEntity = previousEntities.get(entity.id);
            if (prevEntity == null) throw "missing previous entity in array: " + entity.id;
            d.addConstraint(SketchConstraint.equal(group + "." + serial++, prevEntity, id));
          }
          previousEntities.set(entity.id, id);
          made.push(id);
        }
        previous = names;
      }
    }, true);
    if (result.ok) {
      result.created = created;
      editor.selection.clear();
      for (id in made)
        editor.selection.addEntity(id);
    }
    return result;
  }
}

/** How copies are made: where copy number k of a point lies, and the constraint that ties a copy's point to the previous copy's. */
private class CopyRule {
  public final place:(Array<Float>, Int) -> Array<Float>;
  public final tie:(SketchDraftWriter, String, String, String) -> Void;

  public function new(place:(Array<Float>, Int) -> Array<Float>,
      tie:(SketchDraftWriter, String, String, String) -> Void) {
    this.place = place;
    this.tie = tie;
  }
}
