package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchPattern;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;

/** Selection and lifetime of a pattern, shared by document and desktop editors. */
class SketchPatternActions {
  /** Related members are highlighted without widening the input to other sketch tools. */
  public static function related(editor:SketchEditor):Array<SketchPattern> {
    var selection = editor.selection;
    if (selection.isEmpty()) return [];
    var sketch = editor.peek();
    var patterns = sketch.patterns();
    if (patterns.length == 0) return [];
    var hits = new Map<String, Bool>();
    for (id in selection.entities().concat(selection.constraints())) hits.set(id, true);
    for (c in sketch.viewConstraints())
      if ((c.kind == "rotated" || c.kind == "translated")
          && (selection.hasPoint(c.first) || (c.second != null && selection.hasPoint(c.second))))
        hits.set(c.id, true);
    var result:Array<SketchPattern> = [];
    for (p in patterns)
      for (key in p.members.concat(p.links).concat(p.helpers))
        if (hits.exists(key)) {
          result.push(p);
          break;
        }
    return result;
  }

  public static function select(editor:SketchEditor, group:String):SketchActionResult {
    var draft = editor.peek();
    var p = draft.patterns().find(item -> item.id == group);
    if (p == null) return SketchActionResult.failure("Unknown pattern " + group);
    var entities = [for (id in p.members) id => true];
    var covered = new Map<String, Bool>();
    editor.selection.clear();
    for (e in draft.viewEntities()) if (entities.exists(e.id)) {
      editor.selection.addEntity(e.id);
      for (id in e.pointIds()) covered.set(id, true);
    }
    // A pattern can also contain standalone points.
    var links = [for (id in p.links) id => true];
    for (c in draft.viewConstraints()) if (links.exists(c.id) && c.kind != "equal") {
      if (!covered.exists(c.first)) editor.selection.addPoint(c.first);
      var other = c.second;
      if (other != null && !covered.exists(other)) editor.selection.addPoint(other);
    }
    return SketchActionResult.success();
  }

  /** Shared by shrinking, removing all copies, and collecting unused construction geometry. */
  public static function dependency(draft:ConstrainedSketch, geometry:Array<String>, rows:Array<String>):Null<String> {
    var doomed = [for (id in geometry) id => true];
    var dropping = [for (id in rows) id => true];
    for (c in draft.viewConstraints())
      if (!dropping.exists(c.id))
        for (ref in [c.first, c.second, c.third])
          if (ref != null && doomed.exists(ref)) return 'Constraint ${c.id} still uses $ref';
    for (e in draft.viewEntities())
      if (!doomed.exists(e.id))
        for (ref in e.pointIds())
          if (doomed.exists(ref)) return 'Curve ${e.id} still uses $ref';
    return null;
  }

  /** Keep a helper when it has acquired other users, including another pattern. */
  public static function releaseHelpers(draft:ConstrainedSketch, p:SketchPattern):Void {
    var helpers = p.helpers;
    if (helpers.length == 0) return;
    if (helpers.length == 1) {
      if (dependency(draft, helpers, []) == null) draft.removePoint(helpers[0]);
      return;
    }
    var vector = draft.viewEntities().find(e -> e.id == helpers[0]) ?? throw "missing step vector";
    var dimensions = helpers.slice(1);
    if (dependency(draft, [vector.id].concat(vector.pointIds()), dimensions) != null) return;
    for (id in dimensions) draft.removeConstraint(id);
    draft.removeEntity(vector.id);
    for (id in vector.pointIds()) draft.removePoint(id);
  }

  public static function deletePattern(editor:SketchEditor, group:String):SketchActionResult
    return finish(editor, group, false);

  public static function dissolve(editor:SketchEditor, group:String):SketchActionResult
    return finish(editor, group, true);

  static function finish(editor:SketchEditor, group:String, keepCopies:Bool):SketchActionResult {
    var draft = editor.peek();
    var pattern = draft.patterns().find(item -> item.id == group);
    if (pattern == null) return SketchActionResult.failure("Unknown pattern " + group);
    final p:SketchPattern = pattern;
    var links = [for (id in p.links) id => true];
    var copies = p.members.slice(p.width());
    var points = [for (c in draft.viewConstraints()) if (links.exists(c.id) && c.kind != "equal") c.first];
    if (!keepCopies) {
      var issue = dependency(draft, copies.concat(points), p.links);
      if (issue != null) return SketchActionResult.failure(issue);
    }
    var solution = editor.solution();
    if (keepCopies && (solution == null || editor.partialSolution() != null))
      return SketchActionResult.failure("Solve the sketch before dissolving the pattern");
    return editor.apply(keepCopies ? "Dissolve pattern" : "Delete pattern", function(d:ConstrainedSketch):Void {
      d.removePattern(group);
      for (id in p.links) d.removeConstraint(id);
      if (keepCopies) {
        // Authored seeds may still describe a previous pitch, radius or pivot.
        var pose:SolvedSketch = solution ?? throw "missing pattern solution";
        for (id in points) d.replacePoint(new SketchPoint(id, pose.x(id), pose.y(id)));
        var generated = [for (id in copies) id => true];
        for (e in draft.viewEntities())
          if (generated.exists(e.id) && SketchEntityCopy.needsEqualRadius(e))
            d.replaceEntity(e.withRadius(pose.radius(e.id)));
      } else {
        for (id in copies) d.removeEntity(id);
        for (id in points) d.removePoint(id);
      }
      releaseHelpers(d, p);
    }, true);
  }
}
