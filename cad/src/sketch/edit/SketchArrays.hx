package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPattern;

/**
  Patterns of the selection: copies that stay tied to the original, so editing the original moves them all.
  Each copy's points are held a fixed step from the previous copy's by a constraint (`translated` along a construction line that is the
  step, which can be dimensioned like any line; `rotated` about a centre point by a fixed angle), and circles are held equal. Membership lives in SketchPattern.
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
    return build(editor, count,
      function(w:SketchDraftWriter, group:String, middle:Array<Float>, helpers:Array<String>):CopyRule {
        final s = w.point(middle[0], middle[1]), e = w.point(middle[0] + dx, middle[1] + dy);
        final vector = w.line(s, e, true);
        w.add(SketchConstraint.horizontalDistance(group + ".dx", s, e, dx));
        w.add(SketchConstraint.verticalDistance(group + ".dy", s, e, dy));
        helpers.push(vector);
        helpers.push(group + ".dx");
        helpers.push(group + ".dy");
        return translation(vector, dx, dy);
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
    final solved = editor.solution();
    if (solved == null) return SketchActionResult.failure("the sketch has no solution");
    var centre:Null<String> = null;
    for (point in editor.peek().viewPoints()) {
      if (Math.abs(solved.x(point.id) - cx) < 1e-9 && Math.abs(solved.y(point.id) - cy) < 1e-9) {
        centre = point.id;
        break;
      }
    }
    return build(editor, count,
      function(w:SketchDraftWriter, group:String, middle:Array<Float>, helpers:Array<String>):CopyRule {
        final pivot:String = centre ?? w.point(cx, cy);
        if (centre == null) helpers.push(pivot);
        return rotation(pivot, cx, cy, step);
      });
  }

  /** The angle between neighbours that spreads `count` copies evenly round a full circle. */
  public static function fullTurn(count:Int):Float
    return 2 * Math.PI / count;

  public static function respaced(angle:Float, oldCount:Int, count:Int):Float
    return Math.abs(angle - fullTurn(oldCount)) < 1e-10 ? fullTurn(count) : angle;

  static function translation(vector:String, dx:Float, dy:Float):CopyRule {
    return CopyRule(index -> PatternPlacement(dx, dy, 0, index),
      function(w:SketchDraftWriter, id:String, from:String,
        to:String):Void w.add(SketchConstraint.translated(id, to, from, vector)));
  }

  static function rotation(pivot:String, cx:Float, cy:Float, step:Float):CopyRule {
    return CopyRule(index -> PatternPlacement(cx, cy, step, index),
      function(w:SketchDraftWriter, id:String, from:String,
        to:String):Void w.add(SketchConstraint.rotated(id, to, from, pivot, step)));
  }

  public static function arrays(sketch:ConstrainedSketch):Array<String>
    return [for (pattern in sketch.patterns()) pattern.id];

  /** Keep IDs of surviving instances. Only the tail can be removed or appended. */
  public static function resize(editor:SketchEditor, group:String, count:Int):SketchActionResult {
    final draft = editor.peek();
    final pattern = draft.patterns().find(p -> p.id == group);
    final pose = editor.solution();
    if (pattern == null || pose == null) return SketchActionResult.failure("select a solved pattern");
    if (count < 2 || count > 256 || count == pattern.count)
      return SketchActionResult.failure("choose a different total between 2 and 256");
    final p:SketchPattern = pattern;
    final solved:materia.cad.sketch.SolvedSketch = pose;
    final rows = [for (c in draft.constraints()) c.id => c];
    final shapes = [for (e in draft.entities()) e.id => e];
    final first = p.first(draft);
    final anchor = first.third ?? throw "missing pattern anchor";
    var step = first.value;
    if (first.kind == "rotated") step = respaced(step, p.count, count);
    final members = p.members.copy();
    final links = p.links.copy();
    final removed = members.splice(p.width() * count, members.length);
    final discarded = links.splice(p.stride() * (count - 1), links.length);
    final points:Array<String> = [];
    for (id in discarded) {
      final c = rows.get(id) ?? throw "missing pattern link";
      if (c.kind != "equal") points.push(c.first);
    }
    final issues = SketchPatternActions.blockers(draft, p, count);
    if (issues.length > 0) return SketchActionResult.failure(issues[0].describe());
    return editor.apply("Resize pattern", function(d:ConstrainedSketch):Void {
      for (id in discarded) d.removeConstraint(id);
      for (id in removed) d.removeEntity(id);
      for (id in points) d.removePoint(id);
      if (step != first.value) rotate(d, p, anchor, step);
      if (count > p.count) {
        final seed = [for (id in members.slice(0, p.width())) shapes.get(id) ?? throw "missing seed"];
        final source:Array<String> = [];
        final previous:Array<String> = [];
        for (j in 0...p.stride()) {
          final row = rows.get(links[j]) ?? throw "missing pattern link";
          if (row.kind == "equal") continue;
          source.push(row.second ?? throw "missing source");
          final tail = rows.get(links[links.length - p.stride() + j]) ?? throw "missing last link";
          previous.push(tail.first);
        }
        var rule:CopyRule;
        if (first.kind == "rotated") {
          rule = rotation(anchor, solved.x(anchor), solved.y(anchor), step);
        } else {
          final vector = shapes.get(anchor) ?? throw "missing pattern vector";
          final end = vector.second ?? throw "missing vector end";
          rule = translation(anchor, solved.x(end) - solved.x(vector.first), solved.y(end) - solved.y(vector.first));
        }
        append(SketchDraftWriter(d), solved, rule, {
          source: source,
          previous: previous,
          seed: seed,
          members: members,
          links: links,
          start: p.count,
          count: count
        });
      }
      d.replacePattern(SketchPattern(group, count, members, links, p.helpers));
    }, true);
  }

  static function rotate(d:ConstrainedSketch, p:SketchPattern, pivot:String, step:Float):Void {
    final owned = [for (id in p.links) id => true];
    for (c in d.constraints()) {
      if (owned.exists(c.id) && c.kind == "rotated")
        d.replaceConstraint(SketchConstraint.rotated(c.id, c.first, c.second ?? throw "missing source", pivot, step));
    }
  }

  public static function setStep(editor:SketchEditor, group:String, step:Float, ?center:String):SketchActionResult {
    final draft = editor.peek();
    final pattern = draft.patterns().find(p -> p.id == group);
    if (pattern == null || pattern.first(draft).kind != "rotated" || !Math.isFinite(step) || step == 0)
      return SketchActionResult.failure("choose a circular pattern and a nonzero angle");
    final p:SketchPattern = pattern;
    final pivot = center ?? p.first(draft).third ?? throw "missing center";
    if (draft.points().find(point -> point.id == pivot) == null)
      return SketchActionResult.failure("select a center point");
    final owned = [for (id in p.links) id => true];
    for (row in draft.constraints()) {
      if (row.kind == "rotated" && owned.exists(row.id) && (row.first == pivot || row.second == pivot))
        return SketchActionResult.failure("choose a center outside the repeated geometry");
    }
    return editor.apply("Edit circular pattern", d -> {
      rotate(d, p, pivot, step);
      if (p.helpers.length > 0 && p.helpers[0] != pivot) {
        d.replacePattern(SketchPattern(group, p.count, p.members, p.links));
        SketchPatternActions.releaseHelpers(d, p);
      }
    }, true);
  }

  static function append(w:SketchDraftWriter, solution:materia.cad.sketch.SolvedSketch, rule:CopyRule,
      spec:PatternAppendSpec):Void {
    final source = spec.source;
    final previous = spec.previous;
    final seed = spec.seed;
    final members = spec.members;
    final links = spec.links;
    for (copy in spec.start...spec.count) {
      final transform = rule.place(copy);
      final names = Map<String, String>();
      for (i in 0...source.length) {
        final spot = transform.point(solution.viewPoint(source[i]));
        final fresh = w.point(spot[0], spot[1]);
        names.set(source[i], fresh);
        final id = w.fresh("patternLink");
        rule.tie(w, id, previous[i], fresh);
        links.push(id);
        previous[i] = fresh;
      }
      for (entity in seed) {
        final id = SketchEntityCopy.make(w, entity, names, SketchEntityCopy.radiusIn(entity, solution));
        if (SketchEntityCopy.needsEqualRadius(entity)) {
          final link = w.fresh("equal");
          w.add(SketchConstraint.equal(link, members[members.length - seed.length], id));
          links.push(link);
        }
        members.push(id);
      }
    }
  }

  private static function build(editor:SketchEditor, count:Int,
      start:(SketchDraftWriter, String, Array<Float>, Array<String>) -> CopyRule):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution");
    final solution = solved;
    if (editor.selection.isEmpty())
      return SketchActionResult.failure("select what to repeat first");
    final draft = editor.peek();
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
    var sx = 0.0;
    var sy = 0.0;
    for (id in pointIds) {
      final at = solved.viewPoint(id);
      sx += at[0];
      sy += at[1];
    }
    final middle = [sx / pointIds.length, sy / pointIds.length];
    var made:Array<String> = [];
    var created = "";
    final result = editor.apply("Array", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final group = w.fresh("arr");
      created = group;
      final helpers:Array<String> = [];
      final rule = start(w, group, middle, helpers);
      final members = [for (e in entities) e.id];
      final links:Array<String> = [];
      append(w, solution, rule, {
        source: pointIds,
        previous: pointIds.copy(),
        seed: entities,
        members: members,
        links: links,
        start: 1,
        count: count
      });
      made = members.slice(entities.length);
      d.addPattern(SketchPattern(group, count, members, links, helpers));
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

private typedef PatternAppendSpec = {
  source:Array<String>,
  previous:Array<String>,
  seed:Array<SketchEntity>,
  members:Array<String>,
  links:Array<String>,
  start:Int,
  count:Int
}

/** How copies are made: where copy number k of a point lies, and the constraint that ties a copy's point to the previous copy's. */
private class CopyRule {

  public function new(public final place:(Int) -> PatternPlacement,
      public final tie:(SketchDraftWriter, String, String, String) -> Void) {}
}
