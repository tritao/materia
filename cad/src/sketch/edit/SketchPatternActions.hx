package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchPattern;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolvedSketch;
import std.collections.ReadonlyArray;

/** Selection and lifetime of a pattern, shared by document and desktop editors. */
class SketchPatternActions {
  /** Related members are highlighted without widening the input to other sketch tools. */
  public static function related(editor:SketchEditor):Array<SketchPattern> {
    final selection = editor.selection;
    if (selection.isEmpty()) return [];
    final sketch = editor.peek();
    final patterns = sketch.patterns();
    if (patterns.length == 0) return [];
    final hits = Map<String, Bool>();
    for (id in selection.entities().concat(selection.constraints())) hits.set(id, true);
    for (c in sketch.viewConstraints()) {
      if ((c.kind == "rotated" || c.kind == "translated")
        && (selection.hasPoint(c.first) || (c.second != null && selection.hasPoint(c.second)))) {
        hits.set(c.id, true);
      }
    }
    final result:Array<SketchPattern> = [];
    for (p in patterns) {
      for (key in p.members.concat(p.links.concat(p.helpers))) {
        if (hits.exists(key)) {
          result.push(p);
          break;
        }
      }
    }
    return result;
  }

  public static function select(editor:SketchEditor, group:String):SketchActionResult {
    final draft = editor.peek();
    final p = draft.patterns().find(item -> item.id == group);
    if (p == null) return SketchActionResult.failure("Unknown pattern " + group);
    final entities = [for (id in p.members) id => true];
    final covered = Map<String, Bool>();
    editor.selection.clear();
    for (e in draft.viewEntities()) {
      if (entities.exists(e.id)) {
        editor.selection.addEntity(e.id);
        for (id in e.pointIds()) covered.set(id, true);
      }
    }
    // A pattern can also contain standalone points.
    final links = [for (id in p.links) id => true];
    for (c in draft.viewConstraints()) {
      if (links.exists(c.id) && c.kind != "equal") {
        if (!covered.exists(c.first)) editor.selection.addPoint(c.first);
        final other = c.second;
        if (other != null && !covered.exists(other)) editor.selection.addPoint(other);
      }
    }
    return SketchActionResult.success();
  }

  /** Source instances are numbered from one. A reduction keeps the first keep instances. */
  public static function blockers(draft:ConstrainedSketch, p:SketchPattern, keep:Int = 1):Array<PatternDependency> {
    if (keep >= p.count) return [];
    final targets = Map<String, Int>();
    final members = p.members;
    final links = p.links;
    final width = p.width();
    final stride = p.stride();
    final dropping = Map<String, Bool>();
    final rows = [for (row in draft.viewConstraints()) row.id => row];
    for (instance in keep...p.count) {
      for (j in 0...width) targets.set(members[instance * width + j], instance + 1);
      for (j in 0...stride) {
        final id = links[(instance - 1) * stride + j];
        dropping.set(id, true);
        final row = rows.get(id) ?? throw "missing pattern link";
        if (row.kind != "equal") targets.set(row.first, instance + 1);
      }
    }
    return dependencies(draft, targets, dropping);
  }

  static function dependencies(draft:ConstrainedSketch, targets:Map<String, Int>,
      dropping:Map<String, Bool>):Array<PatternDependency> {
    final result:Array<PatternDependency> = [];
    function record(id:String, kind:String, constraint:Bool, ref:Null<String>):Void {
      if (ref == null) return;
      final instance = targets.get(ref);
      if (instance != null) result.push(PatternDependency(id, kind, constraint, instance, ref));
    }
    for (c in draft.viewConstraints()) {
      if (!dropping.exists(c.id)) {
        for (ref in [c.first, c.second, c.third]) record(c.id, c.kind, true, ref);
      }
    }
    for (e in draft.viewEntities()) {
      if (!targets.exists(e.id)) {
        for (ref in e.pointIds()) record(e.id, e.kind, false, ref);
      }
    }
    return result;
  }

  static function inUse(draft:ConstrainedSketch, geometry:ReadonlyArray<String>, rows:Array<String>):Bool
    return dependencies(draft, [for (id in geometry) id => 1], [for (id in rows) id => true]).length > 0;

  /** Keep a helper when it has acquired other users, including another pattern. */
  public static function releaseHelpers(draft:ConstrainedSketch, p:SketchPattern):Void {
    final helpers = p.helpers;
    if (helpers.length == 0) return;
    if (helpers.length == 1) {
      if (!inUse(draft, helpers, [])) draft.removePoint(helpers[0]);
      return;
    }
    final vector = draft.viewEntities().find(e -> e.id == helpers[0]) ?? throw "missing step vector";
    final dimensions = helpers.slice(1);
    if (inUse(draft, vector.pointIds().concat([vector.id]), dimensions)) return;
    for (id in dimensions) draft.removeConstraint(id);
    draft.removeEntity(vector.id);
    for (id in vector.pointIds()) draft.removePoint(id);
  }

  public static function deletePattern(editor:SketchEditor, group:String):SketchActionResult
    return finish(editor, group, false);

  public static function dissolve(editor:SketchEditor, group:String):SketchActionResult
    return finish(editor, group, true);

  static function finish(editor:SketchEditor, group:String, keepCopies:Bool):SketchActionResult {
    final draft = editor.peek();
    final pattern = draft.patterns().find(item -> item.id == group);
    if (pattern == null) return SketchActionResult.failure("Unknown pattern " + group);
    final p:SketchPattern = pattern;
    final links = [for (id in p.links) id => true];
    final copies = p.members.slice(p.width());
    final points = [for (c in draft.viewConstraints()) if (links.exists(c.id) && c.kind != "equal") c.first];
    if (!keepCopies) {
      final issues = blockers(draft, p);
      if (issues.length > 0) return SketchActionResult.failure(issues[0].describe());
    }
    final solution = editor.solution();
    if (keepCopies && (solution == null || editor.partialSolution() != null))
      return SketchActionResult.failure("Solve the sketch before dissolving the pattern");
    return editor.apply(keepCopies ? "Dissolve pattern" : "Delete pattern", function(d:ConstrainedSketch):Void {
      d.removePattern(group);
      for (id in p.links) d.removeConstraint(id);
      if (keepCopies) {
        // Authored seeds may still describe a previous pitch, radius or pivot.
        final pose:SolvedSketch = solution ?? throw "missing pattern solution";
        for (id in points) d.replacePoint(SketchPoint(id, pose.x(id), pose.y(id)));
        final generated = [for (id in copies) id => true];
        for (e in draft.viewEntities()) {
          if (generated.exists(e.id) && SketchEntityCopy.needsEqualRadius(e))
            d.replaceEntity(e.withRadius(pose.radius(e.id)));
        }
      } else {
        for (id in copies) d.removeEntity(id);
        for (id in points) d.removePoint(id);
      }
      releaseHelpers(d, p);
    }, true);
  }
}
